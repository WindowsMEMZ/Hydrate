//
//  Toast.swift
//  NotifKit
//
//  Created by Mark Chan on 2025/1/5.
//

// Adapted from NotifKit's AlertKit and NKTipper (memz233, 11/9/24).

import UIKit
import SwiftUI

enum Toast {
    case done
    case error
    
    @diagnose(DeprecatedDeclaration, as: ignored)
    func show(_ message: String) {
        DispatchQueue.main.async {
            if let window = UIApplication.shared.windows.first(where: { $0.isKeyWindow }) {
                AlertAppleMusic17View(title: message, icon: self).present(on: window)
            }
            
            var announcement = AttributedString(message)
            announcement.accessibilitySpeechAnnouncementPriority = .high
            AccessibilityNotification.Announcement(announcement).post()
        }
    }
}

private final class AlertAppleMusic17View: UIView {
    private let titleLabel = UILabel()
    private let iconView: UIView & AlertIconAnimatable
    private let haptic: UINotificationFeedbackGenerator.FeedbackType
    private let backgroundView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
    private let presentDismissDuration: TimeInterval = 0.2
    private let presentDismissScale: CGFloat = 0.8
    
    init(title: String, icon: Toast) {
        switch icon {
        case .done:
            iconView = AlertIconDoneView(lineThick: 3)
            haptic = .success
        case .error:
            iconView = AlertIconErrorView(lineThick: 3)
            haptic = .error
        }
        super.init(frame: .zero)
        
        titleLabel.font = UIFont.preferredFont(forTextStyle: .body, weight: .semibold, addPoints: -2)
        titleLabel.numberOfLines = 0
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.alignment = .left
        titleLabel.attributedText = NSAttributedString(string: title, attributes: [.paragraphStyle: style])
        
        preservesSuperviewLayoutMargins = false
        insetsLayoutMarginsFromSafeArea = false
        backgroundColor = .clear
        backgroundView.isUserInteractionEnabled = false
        addSubview(backgroundView)
        addSubview(titleLabel)
        addSubview(iconView)
        layoutMargins = .init(top: 17, left: 15, bottom: 17, right: 18)
        layer.masksToBounds = true
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func present(on view: UIView) {
        let contentColor = view.traitCollection.userInterfaceStyle == .dark
            ? UIColor(red: 127 / 255, green: 127 / 255, blue: 129 / 255, alpha: 1)
            : UIColor(red: 88 / 255, green: 87 / 255, blue: 88 / 255, alpha: 1)
        titleLabel.textColor = contentColor
        iconView.tintColor = contentColor
        view.addSubview(self)
        
        alpha = 0
        sizeToFit()
        center.x = view.frame.midX
        frame.origin.y = view.frame.height - view.safeAreaInsets.bottom - frame.height - 64
        transform = transform.scaledBy(x: presentDismissScale, y: presentDismissScale)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(dismiss)))
        
        UINotificationFeedbackGenerator().notificationOccurred(haptic)
        UIView.animate(withDuration: presentDismissDuration) {
            self.alpha = 1
            self.transform = .identity
        } completion: { [weak self] _ in
            guard let self else { return }
            iconView.animate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                self.dismiss()
            }
        }
    }
    
    @objc private func dismiss() {
        UIView.animate(withDuration: presentDismissDuration) {
            self.alpha = 0
            self.transform = self.transform.scaledBy(x: self.presentDismissScale, y: self.presentDismissScale)
        } completion: { [weak self] _ in
            self?.removeFromSuperview()
        }
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        backgroundView.frame = bounds
        layout(maxWidth: frame.width)
    }
    
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        layout(maxWidth: nil)
        let contentWidth = titleLabel.frame.maxX + layoutMargins.right
        let maxWidth = superview.map { min($0.frame.width * 0.8, 270) } ?? 270
        let width = min(contentWidth, maxWidth)
        layout(maxWidth: width)
        return .init(width: width, height: titleLabel.frame.maxY + layoutMargins.bottom)
    }
    
    private func layout(maxWidth: CGFloat?) {
        iconView.frame = .init(x: layoutMargins.left, y: 0, width: 20, height: 20)
        let xPosition = iconView.frame.maxX + 12
        if let maxWidth {
            titleLabel.frame = .init(
                x: xPosition,
                y: layoutMargins.top,
                width: maxWidth - xPosition - layoutMargins.right,
                height: titleLabel.frame.height
            )
            titleLabel.sizeToFit()
        } else {
            titleLabel.sizeToFit()
            titleLabel.frame.origin = .init(x: xPosition, y: layoutMargins.top)
        }
        iconView.center.y = frame.height / 2
    }
}

private extension UIFont {
    static func preferredFont(forTextStyle style: TextStyle, weight: Weight, addPoints: CGFloat = 0) -> UIFont {
        let descriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: style)
        let font = UIFont.systemFont(ofSize: descriptor.pointSize + addPoints, weight: weight)
        let metrics = UIFontMetrics(forTextStyle: style)
        return metrics.scaledFont(for: font)
    }
}

@MainActor
private protocol AlertIconAnimatable {
    func animate()
}

private final class AlertIconDoneView: UIView, AlertIconAnimatable {
    
    private let lineThick: CGFloat
    
    init(lineThick: CGFloat) {
        self.lineThick = lineThick
        super.init(frame: .zero)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func animate() {
        let length = frame.width
        let animatablePath = UIBezierPath()
        animatablePath.move(to: CGPoint(x: length * 0.196, y: length * 0.527))
        animatablePath.addLine(to: CGPoint(x: length * 0.47, y: length * 0.777))
        animatablePath.addLine(to: CGPoint(x: length * 0.99, y: length * 0.25))
        
        let animatableLayer = CAShapeLayer()
        animatableLayer.path = animatablePath.cgPath
        animatableLayer.fillColor = UIColor.clear.cgColor
        animatableLayer.strokeColor = tintColor?.cgColor
        animatableLayer.lineWidth = lineThick
        animatableLayer.lineCap = .round
        animatableLayer.lineJoin = .round
        animatableLayer.strokeEnd = 0
        layer.addSublayer(animatableLayer)
        
        let animation = CABasicAnimation(keyPath: "strokeEnd")
        animation.duration = 0.3
        animation.fromValue = 0
        animation.toValue = 1
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animatableLayer.strokeEnd = 1
        animatableLayer.add(animation, forKey: "animation")
    }
}

private final class AlertIconErrorView: UIView, AlertIconAnimatable {
    
    private let lineThick: CGFloat
    
    init(lineThick: CGFloat) {
        self.lineThick = lineThick
        super.init(frame: .zero)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func animate() {
        animateTopToBottomLine()
        animateBottomToTopLine()
    }
    
    private func animateTopToBottomLine() {
        let length = frame.width
        
        let topToBottomLine = UIBezierPath()
        topToBottomLine.move(to: CGPoint(x: length * 0, y: length * 0))
        topToBottomLine.addLine(to: CGPoint(x: length * 1, y: length * 1))
        
        let animatableLayer = CAShapeLayer()
        animatableLayer.path = topToBottomLine.cgPath
        animatableLayer.fillColor = UIColor.clear.cgColor
        animatableLayer.strokeColor = tintColor?.cgColor
        animatableLayer.lineWidth = lineThick
        animatableLayer.lineCap = .round
        animatableLayer.lineJoin = .round
        animatableLayer.strokeEnd = 0
        self.layer.addSublayer(animatableLayer)
        
        let animation = CABasicAnimation(keyPath: "strokeEnd")
        animation.duration = 0.22
        animation.fromValue = 0
        animation.toValue = 1
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        
        animatableLayer.strokeEnd = 1
        animatableLayer.add(animation, forKey: "animation")
    }
    
    private func animateBottomToTopLine() {
        let length = frame.width
        
        let bottomToTopLine = UIBezierPath()
        bottomToTopLine.move(to: CGPoint(x: length * 0, y: length * 1))
        bottomToTopLine.addLine(to: CGPoint(x: length * 1, y: length * 0))
        
        let animatableLayer = CAShapeLayer()
        animatableLayer.path = bottomToTopLine.cgPath
        animatableLayer.fillColor = UIColor.clear.cgColor
        animatableLayer.strokeColor = tintColor?.cgColor
        animatableLayer.lineWidth = lineThick
        animatableLayer.lineCap = .round
        animatableLayer.lineJoin = .round
        animatableLayer.strokeEnd = 0
        self.layer.addSublayer(animatableLayer)
        
        let animation = CABasicAnimation(keyPath: "strokeEnd")
        animation.duration = 0.22
        animation.fromValue = 0
        animation.toValue = 1
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        
        animatableLayer.strokeEnd = 1
        animatableLayer.add(animation, forKey: "animation")
    }
}
