//
//  LyricCell.swift
//  LyricsUI
//
//  Created by Closure on 12/13/26.
//

internal import UIKit
public import SwiftUI
internal import AVFoundation

internal final class LyricCell: UIControl {
    private static let pressedScale: CGFloat = 0.951
    private static let pressAnchor: CGFloat = 0.43
    internal static let horizontalInset: CGFloat = 32
    internal static let verticalInset: CGFloat = 12.5
    internal static let lineSpacing: CGFloat = 0.5
    internal static let font = UIFont.systemFont(ofSize: 33, weight: .bold)
    internal static let translationFont = UIFont.systemFont(ofSize: 20, weight: .semibold)
    
    private let style = Style()
    private let host: UIHostingController<Line>
    
    internal init(parent: UIViewController) {
        host = UIHostingController(rootView: Line(style: style))
        super.init(frame: .zero)
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        parent.addChild(host)
        isAccessibilityElement = true
        isUserInteractionEnabled = false
        accessibilityTraits = .staticText
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(activate)))
        // Keep the control and its hit area at full size while the artwork compresses.
        artwork.layer.anchorPoint = .init(x: Self.pressAnchor, y: 0.5)
        artwork.isUserInteractionEnabled = false
        addSubview(artwork)
        highlight.layer.cornerRadius = 16
        highlight.layer.cornerCurve = .continuous
        highlight.backgroundColor = .white.withAlphaComponent(0.08)
        highlight.alpha = 0
        artwork.addSubview(highlight)
        artwork.addSubview(host.view)
        host.didMove(toParent: parent)
    }
    
    @available(*, unavailable)
    internal required init?(coder: NSCoder) {
        fatalError()
    }
    
    private let artwork = UIView()
    private let highlight = UIView()
    
    internal override var isHighlighted: Bool {
        didSet {
            guard oldValue != isHighlighted else { return }
            if isHighlighted {
                resetFeedback()
                highlight.alpha = 1
                guard !UIAccessibility.isReduceMotionEnabled else { return }
                UIView.animate(
                    withDuration: 0.13,
                    delay: 0,
                    options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut]
                ) {
                    self.artwork.transform = .init(scaleX: Self.pressedScale, y: Self.pressedScale)
                }
            } else if highlight.layer.animation(forKey: "selection") == nil {
                UIView.animate(
                    withDuration: 0.2,
                    delay: 0,
                    options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]
                ) {
                    self.artwork.transform = .identity
                    self.highlight.alpha = 0
                }
            }
        }
    }
    
    internal func animateSelection() {
        let scale = artwork.layer.presentation()?.transform.m11 ?? 1
        resetFeedback()
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]
        fade.keyTimes = [0, 0.36, 1]
        fade.duration = 0.33
        highlight.layer.add(fade, forKey: "selection")
        
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        // Finish the compression even when the finger lifts within one frame.
        let animation = CAKeyframeAnimation(keyPath: "transform.scale")
        animation.values = [scale, Self.pressedScale, 0.957, 0.976, 0.992, 1]
        animation.keyTimes = [0, 0.2, 0.34, 0.5, 0.7, 1]
        animation.calculationMode = .cubic
        animation.duration = 0.5
        artwork.layer.add(animation, forKey: "selection")
    }
    
    private func resetFeedback() {
        artwork.layer.removeAllAnimations()
        artwork.transform = .identity
        highlight.layer.removeAllAnimations()
        highlight.alpha = 0
    }
    
    @objc private func activate() {
        sendActions(for: .primaryActionTriggered)
    }
    
    internal override func accessibilityActivate() -> Bool {
        guard isUserInteractionEnabled else { return false }
        activate()
        return true
    }
    
    internal override func layoutSubviews() {
        super.layoutSubviews()
        artwork.bounds = bounds
        artwork.center = .init(x: bounds.width * Self.pressAnchor, y: bounds.midY)
        highlight.frame = bounds.insetBy(dx: 17, dy: -3)
        let leading = effectiveUserInterfaceLayoutDirection == .rightToLeft
            ? bounds.width - Self.horizontalInset : Self.horizontalInset
        // Resizing the backing layer directly leaves SwiftUI using the previous row's layout.
        host.view.bounds = bounds
        host.view.layer.anchorPoint = .init(x: leading / max(bounds.width, 1), y: 0.5)
        host.view.center = .init(x: leading, y: bounds.midY)
    }
    
    internal func configure(row: LyricTimeline.Row, index: Int, typography: Typography) {
        tag = index
        resetFeedback()
        style.typography = typography
        style.text = row.text
        style.translation = row.translation
        accessibilityLabel = [row.text, row.translation].compactMap { $0 }.joined(separator: "\n")
    }
    
    internal func updateFocus(position: LyricTimeline.Position?, browsing: Bool, scrubbing: Bool, animated: Bool) {
        let distance = position?.distance(to: tag) ?? 0
        if isUserInteractionEnabled != browsing {
            isUserInteractionEnabled = browsing
            accessibilityTraits = browsing ? .button : .staticText
        }
        let focus = Focus(distance: distance, isPast: tag < (position?.index ?? 0), clear: browsing || scrubbing)
        let scale: CGFloat = distance == 0 || UIAccessibility.isReduceMotionEnabled ? 1 : 0.98
        // Scrubbing changes focus repeatedly. Keep text layout and blur intact
        // while Core Animation interpolates scale and opacity independently.
        let layer = host.view.layer
        if !animated {
            layer.removeAnimation(forKey: "focusScale")
            layer.removeAnimation(forKey: "focusOpacity")
        }
        if layer.transform.m11 != scale {
            if animated {
                let animation = CABasicAnimation(keyPath: "transform.scale")
                animation.fromValue = (layer.presentation() ?? layer).transform.m11
                animation.toValue = scale
                animation.duration = 0.24
                animation.timingFunction = .init(name: .easeOut)
                layer.add(animation, forKey: "focusScale")
            }
            layer.transform = CATransform3DMakeScale(scale, scale, 1)
        }
        if layer.opacity != focus.opacity {
            if animated {
                let animation = CABasicAnimation(keyPath: "opacity")
                animation.fromValue = (layer.presentation() ?? layer).opacity
                animation.toValue = focus.opacity
                animation.duration = 0.105
                animation.timingFunction = .init(name: .easeInEaseOut)
                layer.add(animation, forKey: "focusOpacity")
            }
            layer.opacity = focus.opacity
        }
        if style.blur != focus.blur {
            withAnimation(animated ? .easeInOut(duration: 0.105) : nil) {
                style.blur = focus.blur
            }
        }
    }
    
    internal struct Typography: Equatable {
        internal let tracking: CGFloat
        internal let trailingInset: CGFloat
        
        internal init(text: String, width: CGFloat) {
            var hasASCII = false
            var hasHan = false
            var hasOtherLetters = false
            for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
                if scalar.isASCII {
                    hasASCII = true
                } else if scalar.properties.isIdeographic {
                    hasHan = true
                } else {
                    hasOtherLetters = true
                }
            }
            tracking = hasASCII && (hasHan || hasOtherLetters) ? 0.15 : 0
            
            // Keep space-separated Han phrases in a narrower column without shrinking the tap target.
            if hasHan, !hasASCII, !hasOtherLetters, text.contains(" ") {
                trailingInset = min(48, width / 7)
            } else {
                trailingInset = 0
            }
        }
    }
    
    private struct Focus {
        fileprivate let opacity: Float
        fileprivate let blur: CGFloat
        
        fileprivate init(distance: Int, isPast: Bool, clear: Bool) {
            if distance == 0 {
                opacity = 1
                blur = 0
            } else if clear {
                opacity = 0.41
                blur = 0
            } else {
                opacity = distance == 1 ? 0.19 : 0.17
                blur = isPast ? 3.3 : min(2.15 + CGFloat(distance - 1) * 0.8, 4)
            }
        }
    }
    
    @Observable
    @MainActor
    fileprivate final class Style {
        fileprivate var text = ""
        fileprivate var typography = Typography(text: "", width: 0)
        fileprivate var translation: String?
        fileprivate var blur: CGFloat = 0
    }
    
    private struct Line: View {
        fileprivate let style: Style
        
        fileprivate var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: style.text)
                    .font(Font(LyricCell.font))
                    .tracking(style.typography.tracking)
                    .lineSpacing(LyricCell.lineSpacing)
                    .padding(.trailing, style.typography.trailingInset)
                if let translation = style.translation, !translation.isEmpty {
                    Text(verbatim: translation)
                        .font(Font(LyricCell.translationFont))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, LyricCell.horizontalInset)
            .foregroundStyle(.white)
            .blur(radius: style.blur)
        }
    }
}

internal final class LyricGapView: UIView {
    private static let trackHeight: CGFloat = 7
    
    private static func formattedTime(_ seconds: Double) -> String {
        guard let value = Int(exactly: seconds.rounded(.down)) else { return "0:00" }
        if value >= 3600 {
            return String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60)
        }
        return String(format: "%d:%02d", value / 60, value % 60)
    }
    
    internal init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        track.backgroundColor = .white.withAlphaComponent(0.1)
        track.layer.cornerRadius = Self.trackHeight / 2
        track.clipsToBounds = true
        addSubview(track)
        track.layer.addSublayer(clock)
        fill.cornerRadius = track.layer.cornerRadius
        fill.backgroundColor = UIColor.white.withAlphaComponent(0.39).cgColor
        clock.addSublayer(fill)
        for label in [elapsedLabel, durationLabel] {
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
            label.textColor = .white.withAlphaComponent(0.26)
            addSubview(label)
        }
        durationLabel.textAlignment = .right
    }
    
    @available(*, unavailable)
    internal required init?(coder: NSCoder) {
        fatalError()
    }
    
    private let track = UIView()
    private let clock = AVSynchronizedLayer()
    private let fill = CALayer()
    private let elapsedLabel = UILabel()
    private let durationLabel = UILabel()
    private var currentGap: LyricTimeline.Gap?
    private var displayedSecond: Double?
    private var startTime = 0.0
    
    internal override func layoutSubviews() {
        super.layoutSubviews()
        let content = bounds.insetBy(dx: LyricCell.horizontalInset, dy: 0)
        let labelHeight = ceil(elapsedLabel.font.lineHeight)
        let spacing: CGFloat = 11
        let top = bounds.midY - (Self.trackHeight + spacing + labelHeight) / 2
        track.frame = .init(x: content.minX, y: top, width: content.width, height: Self.trackHeight)
        let labelY = track.frame.maxY + spacing
        elapsedLabel.frame = .init(x: content.minX, y: labelY, width: content.width / 2, height: labelHeight)
        durationLabel.frame = elapsedLabel.frame.offsetBy(dx: content.width / 2, dy: 0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clock.frame = track.bounds
        fill.bounds = track.bounds
        CATransaction.commit()
    }
    
    internal func update(_ gap: LyricTimeline.Gap, at time: Double, item: AVPlayerItem?) {
        let elapsed = min(max(time - gap.start, 0), gap.duration)
        let second = elapsed.rounded(.down)
        if currentGap != gap || displayedSecond != second {
            displayedSecond = second
            elapsedLabel.text = Self.formattedTime(second)
            if currentGap != gap { durationLabel.text = Self.formattedTime(gap.duration) }
            accessibilityLabel = "\(elapsedLabel.text ?? "") / \(durationLabel.text ?? "")"
        }
        
        let itemChanged = clock.playerItem !== item
        if currentGap == gap && !itemChanged {
            if item == nil ? time == startTime : time >= startTime { return }
        }
        startTime = time
        currentGap = gap
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if itemChanged {
            fill.removeAnimation(forKey: "progress")
            clock.playerItem = item
        }
        
        // Slide the full-width capsule inside the track to preserve the rounded end at any width.
        let origin = CGPoint(x: 1 - elapsed / gap.duration, y: 0)
        fill.anchorPoint = origin
        guard item != nil else { return }
        
        // Hold the requested fraction during preroll, even if the item's clock initially runs behind.
        let animation = CABasicAnimation(keyPath: "anchorPoint")
        animation.fromValue = NSValue(cgPoint: origin)
        animation.toValue = NSValue(cgPoint: .zero)
        animation.beginTime = max(AVCoreAnimationBeginTimeAtZero, time)
        animation.duration = gap.end - time
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
        let maximum = Float(window?.windowScene?.screen.maximumFramesPerSecond ?? 120)
        animation.preferredFrameRateRange = .init(minimum: min(60, maximum), maximum: maximum, preferred: maximum)
        fill.add(animation, forKey: "progress")
    }
    
    internal func hide() {
        guard !isHidden else { return }
        isHidden = true
        clock.playerItem = nil
        fill.removeAnimation(forKey: "progress")
        currentGap = nil
    }
}
