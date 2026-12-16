//
//  LyricsView.swift
//  LyricsUI
//
//  Created by Closure on 12/13/26.
//

public import SwiftUI
public import AVFoundation

public struct LyricsView: View {
    fileprivate let lyrics: [ClosedRange<Double>: String]
    fileprivate let translations: [ClosedRange<Double>: String]
    fileprivate let player: AVPlayer
    fileprivate let scrubbingTime: Double?
    fileprivate let pendingSeekTime: @MainActor () -> Double?
    fileprivate let onSeek: (Double) -> Void
    fileprivate let onControlsVisibilityChange: (Bool) -> Void
    
    public init(
        lyrics: [ClosedRange<Double>: String],
        translations: [ClosedRange<Double>: String] = [:],
        player: AVPlayer,
        scrubbingTime: Double?,
        pendingSeekTime: @escaping @MainActor () -> Double? = { nil },
        onSeek: @escaping (Double) -> Void,
        onControlsVisibilityChange: @escaping (Bool) -> Void
    ) {
        self.lyrics = lyrics
        self.translations = translations
        self.player = player
        self.scrubbingTime = scrubbingTime
        self.pendingSeekTime = pendingSeekTime
        self.onSeek = onSeek
        self.onControlsVisibilityChange = onControlsVisibilityChange
    }
    
    public var body: some View {
        LyricsCanvas(configuration: self)
            .blendMode(.plusLighter)
    }
}

private struct LyricsCanvas: UIViewControllerRepresentable {
    fileprivate let configuration: LyricsView
    
    fileprivate func makeUIViewController(context: Context) -> LyricsController {
        LyricsController()
    }
    
    fileprivate func updateUIViewController(_ controller: LyricsController, context: Context) {
        controller.update(configuration)
    }
    
    fileprivate static func dismantleUIViewController(_ controller: LyricsController, coordinator: ()) {
        controller.stop()
    }
}

private final class LyricsController: UIViewController, UIScrollViewDelegate {
    private static let gapHeight: CGFloat = 66
    private static let anchor: CGFloat = 73.5 - LyricCell.verticalInset
    
    private var configuration: LyricsView?
    private var observer: Any?
    private var timeline = LyricTimeline(lyrics: [:], translations: [:])
    private var position: LyricTimeline.Position?
    private var progress: LyricGapView?
    private var currentTime = 0.0
    private var clock = LyricPlaybackClock()
    private var layoutGapIndex: Int?
    private var renderedBounds: CGRect?
    private var renderedTime: Double?
    private var visibleRange = 0..<0
    private var isBrowsing = false {
        didSet {
            guard isBrowsing != oldValue else { return }
            updateFade()
        }
    }
    private let fade = CAGradientLayer()
    private var controlsScroll = LyricControlsScroll(offset: 0)
    private var motion: (any LyricMotion)?
    private var displayLink: CADisplayLink?
    private var layoutWidth: CGFloat = 0
    private let scrollView = LyricScrollView()
    private var layouts: [(frame: CGRect, typography: LyricCell.Typography)] = []
    private var cells: [Int: LyricCell] = [:]
    private var pool: [LyricCell] = []
    private var frameTime = 0.0
    private let measuringLabel = UILabel()
    
    private var isScrubbing: Bool { configuration?.scrubbingTime != nil }
    
    private var progressItem: AVPlayerItem? {
        guard let configuration, !isScrubbing, configuration.pendingSeekTime() == nil,
              configuration.player.rate > 0 else { return nil }
        return configuration.player.currentItem
    }
    
    fileprivate override func loadView() {
        view = UIView()
        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(scrollView)
        updateFade()
        view.layer.mask = fade
        scrollView.delegate = self
        scrollView.indicatorStyle = .white
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.alwaysBounceVertical = true
        scrollView.delaysContentTouches = false
        measuringLabel.numberOfLines = 0
    }
    
    private func updateFade() {
        if isScrubbing {
            fade.locations = [0, 0.1, 0.52, 1]
        } else {
            fade.locations = isBrowsing ? [0, 0.1, 0.73, 1] : [0, 0.1, 0.75, 0.98]
        }
        fade.colors = [
            UIColor.clear.cgColor,
            UIColor.black.cgColor,
            UIColor.black.cgColor,
            UIColor.black.withAlphaComponent(isScrubbing ? 0.22 : 0).cgColor
        ]
    }
    
    fileprivate override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if fade.frame != view.bounds {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fade.frame = view.bounds
            CATransaction.commit()
        }
        let bottom = max(450, scrollView.bounds.height - Self.anchor)
        if scrollView.contentInset.bottom != bottom {
            scrollView.contentInset.bottom = bottom
        }
        if layoutWidth != scrollView.bounds.width {
            reloadLayout()
        } else {
            displayRows()
        }
    }
    
    fileprivate func update(_ input: LyricsView) {
        loadViewIfNeeded()
        let playerChanged = configuration?.player !== input.player
        let linesChanged = configuration?.lyrics != input.lyrics
        let beganScrubbing = !isScrubbing && input.scrubbingTime != nil
        let endedScrubbing = isScrubbing && input.scrubbingTime == nil
        let reload = linesChanged || configuration?.translations != input.translations
        if playerChanged {
            stop()
        }
        configuration = input
        if beganScrubbing || endedScrubbing { updateFade() }
        if playerChanged {
            observer = input.player.addPeriodicTimeObserver(
                forInterval: .init(value: 1, timescale: 30),
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.isScrubbing, let input = self.configuration else { return }
                    self.follow(self.playbackTime(for: input))
                }
            }
        }
        if playerChanged || linesChanged || beganScrubbing {
            clock.selectedTime = nil
            isBrowsing = false
            scrollView.stopScrollingAndZooming()
        }
        if reload {
            timeline = .init(lyrics: input.lyrics, translations: input.translations)
            currentTime = input.scrubbingTime ?? playbackTime(for: input)
            if !currentTime.isFinite { currentTime = 0 }
            position = timeline.position(at: currentTime)
            reloadLayout()
        } else if let time = input.scrubbingTime {
            follow(time, forceAlignment: beganScrubbing, scrubbing: true)
        } else if playerChanged {
            follow(playbackTime(for: input), forceAlignment: true)
        } else if endedScrubbing {
            // Restore the blur without interrupting the last bit of travel.
            if let time = input.pendingSeekTime() {
                clock.selectedTime = time
                follow(time, scrubbing: true)
            }
            updateFocus(animated: true)
        }
    }
    
    private func playbackTime(for input: LyricsView) -> Double {
        // A queued observer timestamp can predate a seek that has already completed.
        clock.resolve(playerTime: input.player.currentTime().seconds, pendingTime: input.pendingSeekTime())
    }
    
    fileprivate func stop() {
        progress?.hide()
        if let observer {
            configuration?.player.removeTimeObserver(observer)
            self.observer = nil
        }
        cancelMotion()
    }
    
    private func reloadLayout() {
        cancelMotion()
        for cell in cells.values {
            cell.isHidden = true
            pool.append(cell)
        }
        cells.removeAll()
        visibleRange = 0..<0
        renderedBounds = nil
        layoutWidth = scrollView.bounds.width
        guard layoutWidth > 2 * LyricCell.horizontalInset else {
            layouts.removeAll()
            return
        }
        let width = layoutWidth - 2 * LyricCell.horizontalInset
        let constraint = CGSize(width: width, height: .greatestFiniteMagnitude)
        let singleLineHeight = ceil(LyricCell.font.lineHeight)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = LyricCell.lineSpacing
        var y = Self.anchor
        layouts = timeline.rows.map { row in
            let typography = LyricCell.Typography(text: row.text, width: width)
            var textConstraint = constraint
            textConstraint.width -= typography.trailingInset
            measuringLabel.attributedText = NSAttributedString(
                string: row.text,
                attributes: [
                    .font: LyricCell.font,
                    .paragraphStyle: paragraph,
                    .tracking: typography.tracking
                ]
            )
            let textHeight = measuringLabel.sizeThatFits(textConstraint).height
            // Preserve fractional line heights so rounding does not accumulate across wrapped rows.
            var height = textHeight <= singleLineHeight ? 64.5 : textHeight + 2 * LyricCell.verticalInset
            if let translation = row.translation, !translation.isEmpty {
                measuringLabel.attributedText = NSAttributedString(
                    string: translation,
                    attributes: [.font: LyricCell.translationFont]
                )
                height += measuringLabel.sizeThatFits(constraint).height + 4
            }
            defer { y += height }
            return (.init(x: 0, y: y, width: layoutWidth, height: height), typography)
        }
        scrollView.contentSize = .init(width: layoutWidth, height: y)
        updateProgress(for: position)
        if !isBrowsing {
            align(animated: false)
        }
        displayRows()
    }
    
    private func updateProgress(for position: LyricTimeline.Position?) {
        layoutGapIndex = position?.gap != nil ? position?.index : nil
        renderedBounds = nil
        let topInset: CGFloat = layoutGapIndex != nil ? Self.gapHeight : 0
        if scrollView.contentInset.top != topInset {
            scrollView.contentInset.top = topInset
        }
        guard let position, let gap = position.gap, layouts.indices.contains(position.index) else {
            progress?.hide()
            return
        }
        let indicator = progress ?? LyricGapView()
        indicator.frame = .init(
            x: 0,
            y: layouts[position.index].frame.minY - Self.gapHeight,
            width: layoutWidth,
            height: Self.gapHeight
        )
        if progress == nil {
            scrollView.addSubview(indicator)
            progress = indicator
        }
        indicator.update(gap, at: currentTime, item: progressItem)
        indicator.isHidden = false
        updateProgressVisibility()
    }
    
    private func updateProgressVisibility() {
        guard let progress, let gap = position?.gap, let index = layoutGapIndex else { return }
        var opacity = gap.opacity(at: currentTime)
        if motion is LyricScrub {
            // A backward scrub can enter the middle of a gap while its rows are still touching.
            let space = frame(at: index).minY - frame(at: index - 1).maxY
            opacity *= min(1, max(0, 2 * space / Self.gapHeight - 1))
        }
        if progress.alpha != opacity { progress.alpha = opacity }
    }
    
    // Open the gap above the next line without reserving space in the lyric list.
    private func restingFrame(at index: Int) -> CGRect {
        guard let layoutGapIndex, index < layoutGapIndex else { return layouts[index].frame }
        return layouts[index].frame.offsetBy(dx: 0, dy: -Self.gapHeight)
    }
    
    private func frame(at index: Int) -> CGRect {
        restingFrame(at: index).offsetBy(dx: 0, dy: motion?.offset(for: index, at: frameTime) ?? 0)
    }
    
    private func displayRows() {
        // During uniform scrubbing only the scroll offset changes. Keep the final
        // layout pass when the last stagger or gap finishes.
        let time = motion.flatMap { frameTime < $0.rowMotionEndTime ? frameTime : nil }
        guard renderedBounds != scrollView.bounds || renderedTime != time else { return }
        let updateFrames = renderedBounds == nil || renderedTime != time
        renderedBounds = scrollView.bounds
        renderedTime = time
        if layoutGapIndex != nil { updateProgressVisibility() }
        let viewport = scrollView.bounds.insetBy(dx: 0, dy: -100)
        var lower = 0
        var upper = layouts.count
        while lower < upper {
            let mid = (lower + upper) / 2
            if frame(at: mid).maxY < viewport.minY {
                lower = mid + 1
            } else {
                upper = mid
            }
        }
        var end = lower
        while end < layouts.count, frame(at: end).minY < viewport.maxY {
            end += 1
        }
        let visible = lower..<end
        guard updateFrames || visible != visibleRange else { return }
        for index in visibleRange where !visible.contains(index) {
            guard let cell = cells.removeValue(forKey: index) else { continue }
            cell.isHidden = true
            pool.append(cell)
        }
        visibleRange = visible
        for index in visible {
            if let cell = cells[index] {
                if updateFrames {
                    let y = frame(at: index).midY
                    // The cell has a centered anchor and no transform. Moving its backing layer
                    // keeps hit testing in sync without recalculating the host's safe area.
                    if cell.layer.position.y != y { cell.layer.position.y = y }
                }
            } else {
                let cell = pool.popLast() ?? makeCell()
                cell.frame = frame(at: index)
                let row = timeline.rows[index]
                cell.configure(row: row, index: index, typography: layouts[index].typography)
                cell.updateFocus(position: position, browsing: isBrowsing, scrubbing: isScrubbing, animated: false)
                cell.isHidden = false
                cells[index] = cell
            }
        }
    }
    
    private func makeCell() -> LyricCell {
        let cell = LyricCell(parent: self)
        cell.addTarget(self, action: #selector(selectLine), for: .primaryActionTriggered)
        scrollView.addSubview(cell)
        return cell
    }
    
    private func follow(
        _ time: Double,
        forceAlignment: Bool = false,
        selected: Bool = false,
        scrubbing: Bool = false
    ) {
        guard let next = timeline.position(at: time) else { return }
        currentTime = time
        guard position != next || forceAlignment else {
            if let gap = next.gap, layoutGapIndex == next.index, let progress, !progress.isHidden {
                progress.update(gap, at: time, item: progressItem)
                updateProgressVisibility()
            }
            return
        }
        position = next
        if isBrowsing, !scrollView.isTracking, !scrollView.isDragging, !scrollView.isDecelerating,
           let cell = cells[next.index], scrollView.bounds.intersects(cell.frame) {
            isBrowsing = false
        }
        if !isBrowsing {
            let previousGap = layoutGapIndex
            if layoutGapIndex != nil || next.gap != nil { updateProgress(for: next) }
            if scrubbing && !UIAccessibility.isReduceMotionEnabled {
                scrub(fromGap: previousGap)
            } else {
                align(animated: true, selected: selected)
            }
        } else if let index = layoutGapIndex, index != next.index || next.gap == nil {
            // Close the expired gap without moving the rows at the center of the viewport.
            let keepEarlierRows = layouts.indices.contains(index) && scrollView.bounds.midY < layouts[index].frame.minY
            let offset = scrollView.contentOffset.y
            updateProgress(for: nil)
            if keepEarlierRows { scrollView.contentOffset.y = offset + Self.gapHeight }
            displayRows()
        }
        updateFocus(animated: true)
    }
    
    private func scrub(fromGap previousGap: Int?) {
        guard let position, layouts.indices.contains(position.index) else { return }
        let time = max(frameTime, CACurrentMediaTime())
        var scrub = motion as? LyricScrub ?? LyricScrub(
            start: scrollView.contentOffset.y,
            at: time,
            gapHeight: Self.gapHeight,
            initialOffsets: motion == nil ? [:] : cells.mapValues { motion?.offset(for: $0.tag, at: frameTime) ?? 0 }
        )
        scrub.move(to: targetOffset(for: position), at: time, fromGap: previousGap, toGap: layoutGapIndex)
        motion = scrub
        frameTime = time
        updateProgressVisibility()
        startDisplayLink()
    }
    
    private func targetOffset(for position: LyricTimeline.Position) -> CGFloat {
        max(0, layouts[position.index].frame.minY - Self.anchor - (position.gap == nil ? 0 : Self.gapHeight))
    }
    
    private func align(animated: Bool, selected: Bool = false) {
        guard let position, layouts.indices.contains(position.index) else { return }
        let currentIndex = position.index
        let opensGap = position.gap != nil
        let target = targetOffset(for: position)
        let start = scrollView.contentOffset.y
        guard animated, !UIAccessibility.isReduceMotionEnabled,
              abs(target - start) < scrollView.bounds.height * 1.5, opensGap || abs(target - start) > 0.5 else {
            cancelMotion()
            scrollView.contentOffset.y = target
            displayRows()
            return
        }
        let visible = cells.compactMap { index, cell in
            scrollView.bounds.contains(cell.center) ? index : nil
        }
        let leadingIndex = target > start || opensGap ? visible.min() : min(visible.max() ?? currentIndex, currentIndex + 1)
        beginMotion(
            from: start,
            to: target,
            leadingIndex: leadingIndex ?? currentIndex,
            anchorIndex: currentIndex,
            opensGap: opensGap,
            startTime: CACurrentMediaTime() + (selected ? 0.02 : 0)
        )
    }
    
    private func beginMotion(
        from start: CGFloat,
        to target: CGFloat,
        leadingIndex: Int,
        anchorIndex: Int,
        opensGap: Bool,
        startTime: Double
    ) {
        let initialOffsets = cells.mapValues { Double($0.frame.minY - restingFrame(at: $0.tag).minY) }
        frameTime = startTime
        motion = LyricScroll(
            start: start,
            target: target,
            startTime: frameTime,
            leadingIndex: leadingIndex,
            anchorIndex: anchorIndex,
            opensGap: opensGap,
            initialOffsets: initialOffsets
        )
        startDisplayLink()
    }
    
    private func startDisplayLink() {
        if displayLink == nil {
            let link = CADisplayLink(target: self, selector: #selector(step))
            let maximum = Float(view.window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
            link.preferredFrameRateRange = .init(minimum: min(60, maximum), maximum: maximum, preferred: maximum)
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
    }
    
    @objc private func step(_ link: CADisplayLink) {
        guard let motion else { return }
        frameTime = max(frameTime, link.targetTimestamp)
        // The scroll view tracks the anchor. Only the displacement relative
        // to that anchor belongs in each control's frame.
        if !isBrowsing {
            scrollView.contentOffset.y = motion.position(at: frameTime)
        }
        if frameTime >= motion.endTime {
            cancelMotion()
        }
        displayRows()
    }
    
    private func cancelMotion() {
        displayLink?.invalidate()
        displayLink = nil
        motion = nil
    }
    
    private func updateFocus(animated: Bool) {
        for cell in cells.values {
            cell.updateFocus(position: position, browsing: isBrowsing, scrubbing: isScrubbing, animated: animated)
        }
    }
    
    @objc private func selectLine(_ cell: LyricCell) {
        guard isBrowsing, cells[cell.tag] === cell else { return }
        cell.animateSelection()
        let time = timeline.rows[cell.tag].start
        isBrowsing = false
        clock.selectedTime = time
        scrollView.stopScrollingAndZooming()
        follow(time, forceAlignment: true, selected: true)
        configuration?.onSeek(time)
    }
    
    fileprivate func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        if motion != nil {
            cancelMotion()
            displayRows()
        }
        isBrowsing = true
        controlsScroll = .init(offset: scrollView.contentOffset.y + scrollView.adjustedContentInset.top)
        updateFocus(animated: true)
    }
    
    fileprivate func scrollViewDidScroll(_ scrollView: UIScrollView) {
        displayRows()
        guard isBrowsing, scrollView.isDragging || scrollView.isDecelerating else { return }
        let offset = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        // Finger velocity is opposite to content offset. Ignore the bounce after release.
        let velocity = scrollView.isDragging ? -scrollView.panGestureRecognizer.velocity(in: scrollView).y : 0
        if let visible = controlsScroll.update(offset: offset, velocity: velocity) {
            configuration?.onControlsVisibilityChange(visible)
        }
    }
    
    fileprivate func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        configuration?.onControlsVisibilityChange(true)
    }
}

private final class LyricScrollView: UIScrollView {
    fileprivate override func touchesShouldCancel(in view: UIView) -> Bool {
        view is LyricCell || super.touchesShouldCancel(in: view)
    }
}
