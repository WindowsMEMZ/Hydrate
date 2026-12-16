//
//  LyricTimeline.swift
//  LyricsUI
//
//  Created by Closure on 12/13/26.
//

internal import Foundation

internal struct LyricTimeline {
    internal let rows: [Row]
    
    internal init(lyrics: [ClosedRange<Double>: String], translations: [ClosedRange<Double>: String]) {
        let ranges = lyrics.keys.sorted {
            ($0.lowerBound, $0.upperBound) < ($1.lowerBound, $1.upperBound)
        }
        var end = -Double.infinity
        rows = ranges.compactMap { range in
            let text = lyrics[range, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
            let translation = translations[range]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty || !translation.isEmpty else { return nil }
            let start = range.lowerBound
            let gap = end.isFinite && start.isFinite && start - end > 5 ? Gap(start: end, end: start) : nil
            end = max(end, range.upperBound)
            return Row(
                start: start,
                text: text.isEmpty ? translation : text,
                translation: text.isEmpty || translation.isEmpty ? nil : translation,
                precedingGap: gap
            )
        }
    }
    
    internal func position(at time: Double) -> Position? {
        guard !rows.isEmpty, time.isFinite else { return nil }
        var lower = 0
        var upper = rows.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if rows[middle].start <= time {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        if lower < rows.count, let gap = rows[lower].precedingGap, time >= gap.start {
            return .init(index: lower, gap: gap)
        }
        return .init(index: max(0, lower - 1), gap: nil)
    }
    
    internal struct Position: Equatable {
        internal let index: Int
        internal let gap: Gap?
        
        internal func distance(to line: Int) -> Int {
            abs(line - index) + (gap != nil && line >= index ? 1 : 0)
        }
    }
    
    internal struct Row {
        internal let start: Double
        internal let text: String
        internal let translation: String?
        internal let precedingGap: Gap?
    }
    
    internal struct Gap: Equatable {
        internal let start: Double
        internal let end: Double
        
        internal var duration: Double { end - start }
        
        internal func opacity(at time: Double) -> Double {
            let fadeIn = time - start - 0.8
            let fadeOut = (end - time - 0.02) / 0.18
            return max(0, min(fadeIn, fadeOut, 1))
        }
    }
}

internal struct LyricPlaybackClock {
    internal var selectedTime: Double?
    
    internal mutating func resolve(playerTime: Double, pendingTime: Double?) -> Double {
        if let pendingTime {
            selectedTime = pendingTime
            return pendingTime
        }
        guard let selectedTime, playerTime.isFinite else { return playerTime }
        // Audio sample rounding can put the first post-seek reading just before the cue.
        if playerTime < selectedTime, selectedTime - playerTime <= 1.0 / 30 {
            return selectedTime
        }
        if playerTime < selectedTime || playerTime > selectedTime + 1.0 / 30 {
            self.selectedTime = nil
        }
        return playerTime
    }
}

internal protocol LyricMotion {
    var endTime: Double { get }
    var rowMotionEndTime: Double { get }
    func position(at time: Double) -> Double
    func offset(for index: Int, at time: Double) -> Double
}

internal struct LyricScrub: LyricMotion {
    private static let duration = 0.25
    
    private var target: Double
    private let gapHeight: Double
    private let initialOffsets: [Int: Double]
    private let startTime: Double
    
    internal init(start: Double, at time: Double, gapHeight: Double, initialOffsets: [Int: Double] = [:]) {
        target = start
        self.gapHeight = gapHeight
        self.initialOffsets = initialOffsets
        startTime = time
        rowMotionEndTime = initialOffsets.isEmpty ? time : time + Self.duration
    }
    
    private var steps: [Step] = []
    internal private(set) var rowMotionEndTime: Double
    
    internal var endTime: Double {
        (steps.last?.time ?? startTime) + Self.duration
    }
    
    // Each cue contributes a quarter-second of uniform travel, even if another
    // cue is crossed before the previous movement finishes.
    internal mutating func move(to target: Double, at time: Double, fromGap: Int?, toGap: Int?) {
        if fromGap != toGap { rowMotionEndTime = time + Self.duration }
        steps.removeAll { $0.time + Self.duration <= time }
        steps.append(.init(time: time, distance: target - self.target, fromGap: fromGap, toGap: toGap))
        self.target = target
    }
    
    internal func position(at time: Double) -> Double {
        steps.reduce(target) { $0 - $1.distance * $1.remaining(at: time) }
    }
    
    internal func offset(for index: Int, at time: Double) -> Double {
        guard time < rowMotionEndTime else { return 0 }
        var offset = (initialOffsets[index] ?? 0) * max(0, 1 - (time - startTime) / Self.duration)
        for step in steps where step.fromGap != step.toGap {
            let before = index < (step.fromGap ?? 0)
            let after = index < (step.toGap ?? 0)
            if before != after {
                offset += (after ? gapHeight : -gapHeight) * step.remaining(at: time)
            }
        }
        return offset
    }
    
    private struct Step {
        fileprivate let time: Double
        fileprivate let distance: Double
        fileprivate let fromGap: Int?
        fileprivate let toGap: Int?
        
        fileprivate func remaining(at now: Double) -> Double {
            min(1, max(0, 1 - (now - time) / LyricScrub.duration))
        }
    }
}

internal struct LyricScroll: LyricMotion {
    private static let settlingTime = 0.72
    private static let maximumDelay = 0.4
    
    internal let start: Double
    internal let target: Double
    internal let startTime: Double
    internal var leadingIndex = 0
    internal var anchorIndex = 0
    internal var opensGap = false
    internal var initialOffsets: [Int: Double] = [:]
    
    internal var endTime: Double {
        startTime + Self.settlingTime + (start == target && !opensGap ? 0 : Self.maximumDelay)
    }
    
    internal var rowMotionEndTime: Double { endTime }
    
    internal func position(at time: Double) -> Double {
        target + (start - target) * remaining(at: time, index: anchorIndex)
    }
    
    internal func offset(for index: Int, at time: Double) -> Double {
        let distance = start - target - (initialOffsets[index] ?? 0)
        return position(at: time) - target - distance * remaining(at: time, index: index)
    }
    
    private func remaining(at time: Double, index: Int) -> Double {
        var distance = target > start || opensGap ? index - leadingIndex : leadingIndex - index
        if opensGap && index >= anchorIndex { distance += 1 }
        let delay = start == target && !opensGap ? 0 : min(Double(max(distance, 0)) * 0.05, Self.maximumDelay)
        let elapsed = time - startTime - delay
        guard elapsed > 0 else { return 1 }
        guard elapsed < Self.settlingTime else { return 0 }
        let phase = elapsed * 12.15
        return (1 + phase) * exp(-phase)
    }
}

internal struct LyricControlsScroll {
    private static let hideDistance = 48.0
    private static let revealSpeed = 700.0
    
    private var previousOffset: Double
    private var forwardOrigin: Double
    
    internal init(offset: Double) {
        previousOffset = offset
        forwardOrigin = max(0, offset)
    }
    
    private var requestedVisibility: Bool?
    
    internal mutating func update(offset: Double, velocity: Double) -> Bool? {
        defer { previousOffset = offset }
        forwardOrigin = min(forwardOrigin, max(0, offset))
        let visible: Bool
        if offset <= 0.5 {
            visible = true
        } else if offset < previousOffset, velocity <= -Self.revealSpeed {
            visible = true
        } else if offset > previousOffset, offset - forwardOrigin >= Self.hideDistance {
            visible = false
        } else {
            return nil
        }
        guard requestedVisibility != visible else { return nil }
        requestedVisibility = visible
        return visible
    }
}
