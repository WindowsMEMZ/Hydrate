//
//  LyricTimelineTests.swift
//  Hydrate
//
//  Created by Closure on 12/13/26.
//

import XCTest

final class LyricTimelineTests: XCTestCase {
    @objc func testScrubbingMovesAllRowsTogetherAtConstantSpeed() {
        var motion = LyricScrub(start: 100, at: 0, gapHeight: 66)
        motion.move(to: 205, at: 0, fromGap: nil, toGap: nil)
        XCTAssertEqual(motion.rowMotionEndTime, 0)
        for frame in 0...30 {
            let time = Double(frame) / 120
            XCTAssertEqual(motion.position(at: time), 100 + Double(frame) * 3.5, accuracy: 0.001)
            for index in 0...8 {
                XCTAssertEqual(motion.offset(for: index, at: time), 0)
            }
        }
        XCTAssertEqual(motion.endTime, 0.25)
    }
    
    @objc func testScrubFinishesRowLayoutWhileScrollingContinues() {
        var motion = LyricScrub(start: 100, at: 1, gapHeight: 66, initialOffsets: [1: 12])
        motion.move(to: 150, at: 1, fromGap: nil, toGap: nil)
        XCTAssertEqual(motion.rowMotionEndTime, 1.25)
        XCTAssertEqual(motion.offset(for: 1, at: 1.125), 6)
        motion.move(to: 200, at: 1.125, fromGap: nil, toGap: 2)
        motion.move(to: 260, at: 1.25, fromGap: 2, toGap: nil)
        motion.move(to: 300, at: 1.375, fromGap: nil, toGap: nil)
        XCTAssertEqual(motion.rowMotionEndTime, 1.5)
        XCTAssertEqual(motion.offset(for: 1, at: 1.375), -33)
        XCTAssertEqual(motion.offset(for: 1, at: 1.5), 0)
        XCTAssertLessThan(motion.position(at: 1.5), 300)
        XCTAssertEqual(motion.position(at: 1.625), 300)
    }
    
    @objc func testRapidScrubbingOverlapsAndReversesWithoutRestarting() {
        var motion = LyricScrub(start: 0, at: 0, gapHeight: 66)
        motion.move(to: 100, at: 0, fromGap: nil, toGap: nil)
        motion.move(to: 250, at: 0.1, fromGap: nil, toGap: nil)
        XCTAssertEqual(motion.position(at: 0.1), 40, accuracy: 0.001)
        XCTAssertEqual(motion.position(at: 0.2), 140, accuracy: 0.001)
        motion.move(to: 0, at: 0.2, fromGap: nil, toGap: nil)
        XCTAssertEqual(motion.position(at: 0.2), 140, accuracy: 0.001)
        XCTAssertEqual(motion.position(at: 0.25), 140, accuracy: 0.001)
        XCTAssertEqual(motion.position(at: 0.35), 100, accuracy: 0.001)
        XCTAssertEqual(motion.position(at: motion.endTime), 0, accuracy: 0.001)
    }
    
    @objc func testScrubbingIntoAndOutOfGapPreservesSpacing() {
        var motion = LyricScrub(start: 0, at: 0, gapHeight: 66, initialOffsets: [2: 12])
        motion.move(to: 39, at: 0, fromGap: nil, toGap: 2)
        XCTAssertEqual(motion.offset(for: 1, at: 0), 66)
        XCTAssertEqual(motion.offset(for: 2, at: 0), 12)
        XCTAssertEqual(motion.offset(for: 1, at: 0.125), 33)
        XCTAssertEqual(motion.offset(for: 2, at: 0.125), 6)
        motion.move(to: 105, at: 0.125, fromGap: 2, toGap: nil)
        XCTAssertEqual(motion.offset(for: 1, at: 0.125), -33)
        XCTAssertEqual(motion.offset(for: 2, at: 0.125), 6)
        XCTAssertEqual(motion.offset(for: 1, at: motion.endTime), 0)
        XCTAssertEqual(motion.position(at: motion.endTime), 105)
    }
    
    @objc func testForwardDistanceAndReverseSpeed() {
        var scroll = LyricControlsScroll(offset: 100)
        XCTAssertNil(scroll.update(offset: 147, velocity: 1500))
        XCTAssertEqual(scroll.update(offset: 148, velocity: 80), false)
        XCTAssertNil(scroll.update(offset: 250, velocity: 120))
        XCTAssertNil(scroll.update(offset: 120, velocity: -180))
        XCTAssertEqual(scroll.update(offset: 110, velocity: -950), true)
        XCTAssertNil(scroll.update(offset: 60, velocity: -50))
        XCTAssertNil(scroll.update(offset: 107, velocity: 120))
        XCTAssertEqual(scroll.update(offset: 108, velocity: 120), false)
    }
    
    @objc func testSlowReturnToTopAndBounce() {
        var scroll = LyricControlsScroll(offset: 230)
        XCTAssertNil(scroll.update(offset: 12, velocity: -90))
        XCTAssertEqual(scroll.update(offset: 0, velocity: 0), true)
        XCTAssertNil(scroll.update(offset: -70, velocity: 0))
        XCTAssertNil(scroll.update(offset: 0, velocity: 0))
        XCTAssertNil(scroll.update(offset: 35, velocity: 30))
        XCTAssertEqual(scroll.update(offset: 48, velocity: 30), false)
    }
    
    @objc func testUnorderedLinesAndReverseSeeking() {
        let timeline = LyricTimeline(lyrics: [10...12: "B", 4...5: "A"], translations: [4...5: "Translation"])
        XCTAssertEqual(timeline.rows.count, 2)
        XCTAssertEqual(timeline.position(at: 0)?.index, 0)
        XCTAssertEqual(timeline.position(at: 10)?.index, 1)
        XCTAssertEqual(timeline.position(at: 50)?.index, 1)
        XCTAssertEqual(timeline.position(at: 9.99)?.index, 0)
        XCTAssertEqual(timeline.rows[0].text, "A")
        XCTAssertEqual(timeline.rows[0].translation, "Translation")
        XCTAssertNil(timeline.position(at: 8)?.gap)
    }
    
    @objc func testEmptyCuesDoNotOccupyRowsOrShortenGaps() {
        let timeline = LyricTimeline(
            lyrics: [0...1: "", 1...3: "A", 3...10: " \n\t", 10...12: "B"],
            translations: [1...3: "  ", 3...10: "\n"]
        )
        XCTAssertEqual(timeline.rows.map(\.text), ["A", "B"])
        XCTAssertNil(timeline.rows.first?.translation)
        XCTAssertEqual(timeline.position(at: 3)?.gap, .init(start: 3, end: 10))
        XCTAssertEqual(timeline.position(at: 10)?.index, 1)
    }
    
    @objc func testTranslationOnlyCueKeepsItsTextWithoutAnEmptyLine() {
        let timeline = LyricTimeline(
            lyrics: [0...2: " ", 2...4: "\nA\nB\n"],
            translations: [0...2: "Translation", 2...4: "C\nD"]
        )
        XCTAssertEqual(timeline.rows.map(\.text), ["Translation", "A\nB"])
        XCTAssertEqual(timeline.rows.map(\.translation), [nil, "C\nD"])
    }
    
    @objc func testGapBoundaries() {
        let timeline = LyricTimeline(lyrics: [0...2: "A", 9...11: "B"], translations: [:])
        XCTAssertEqual(timeline.rows.count, 2)
        XCTAssertNil(timeline.position(at: 1.99)?.gap)
        XCTAssertEqual(timeline.position(at: 2)?.gap?.duration, 7)
        XCTAssertEqual(timeline.position(at: 8.99)?.distance(to: 0), 1)
        XCTAssertEqual(timeline.position(at: 8.99)?.distance(to: 1), 1)
        XCTAssertNil(timeline.position(at: 9)?.gap)
        XCTAssertEqual(timeline.position(at: 9)?.distance(to: 1), 0)
    }
    
    @objc func testGapOpacityFollowsPlaybackInBothDirections() {
        let gap = LyricTimeline.Gap(start: 2, end: 9)
        XCTAssertEqual(gap.opacity(at: 2.7), 0)
        XCTAssertEqual(gap.opacity(at: 3.3), 0.5, accuracy: 0.001)
        XCTAssertEqual(gap.opacity(at: 8), 1)
        XCTAssertEqual(gap.opacity(at: 8.89), 0.5, accuracy: 0.001)
        XCTAssertEqual(gap.opacity(at: 9), 0)
        XCTAssertEqual(gap.opacity(at: 4), 1)
    }
    
    @objc func testGapOpeningMovesPreviousLineFirst() {
        let motion = LyricScroll(
            start: 0, target: 38, startTime: 0,
            leadingIndex: 0, anchorIndex: 1, opensGap: true, initialOffsets: [0: 66]
        )
        XCTAssertEqual(motion.offset(for: 0, at: 0), 66)
        XCTAssertLessThan(motion.offset(for: 0, at: 0.09), 66)
        XCTAssertEqual(motion.position(at: 0.09), 0)
        XCTAssertEqual(motion.position(at: motion.endTime), 38)
        XCTAssertEqual(motion.offset(for: 0, at: motion.endTime), 0)
    }
    
    @objc func testOverlappingRangesAndDuplicateStarts() {
        let timeline = LyricTimeline(lyrics: [0...10: "A", 1...2: "B", 1...3: "C", 13...14: "D"], translations: [:])
        XCTAssertEqual(timeline.rows.count, 4)
        XCTAssertEqual(timeline.position(at: 1)?.index, 2)
        XCTAssertEqual(timeline.position(at: 10)?.index, 2)
        XCTAssertEqual(timeline.position(at: 13)?.index, 3)
    }
    
    @objc func testEmptyAndInvalidTime() {
        XCTAssertNil(LyricTimeline(lyrics: [:], translations: [:]).position(at: 3))
        XCTAssertNil(LyricTimeline(lyrics: [0...1: "A"], translations: [:]).position(at: .nan))
    }
    
    @objc func testPendingSeekIgnoresOldClockAndSupportsRetargeting() {
        var clock = LyricPlaybackClock()
        for second in 0...30 {
            XCTAssertEqual(clock.resolve(playerTime: Double(second), pendingTime: 42), 42)
        }
        XCTAssertEqual(clock.resolve(playerTime: 42, pendingTime: 12), 12)
        XCTAssertEqual(clock.resolve(playerTime: 12.5, pendingTime: nil), 12.5)
        XCTAssertEqual(clock.resolve(playerTime: 0, pendingTime: nil), 0)
    }
    
    @objc func testRoundingAfterSeekDoesNotReactivateGap() {
        let target = 12.01234
        let timeline = LyricTimeline(lyrics: [0...2: "A", target...14: "B"], translations: [:])
        var clock = LyricPlaybackClock(selectedTime: target)
        for time in [target, target - 0.0005, target - 0.01, target + 0.03] {
            let resolved = clock.resolve(playerTime: time, pendingTime: nil)
            XCTAssertNil(timeline.position(at: resolved)?.gap)
            XCTAssertEqual(timeline.position(at: resolved)?.index, 1)
        }
        XCTAssertEqual(clock.resolve(playerTime: 1, pendingTime: nil), 1)
        XCTAssertNil(clock.selectedTime)
    }
    
    @objc func testMotionUsesElapsedTimeAt120Hz() {
        let motion = LyricScroll(start: 0, target: 100, startTime: 0)
        let samples = (0...60).map { motion.position(at: Double($0) / 120) }
        for index in 1..<samples.count {
            XCTAssertGreaterThan(samples[index], samples[index - 1])
        }
        for index in 0...30 {
            XCTAssertEqual(samples[index * 2], motion.position(at: Double(index) / 60))
        }
    }
    
    @objc func testStaggerPreservesRowPositionsAndSettles() {
        let motion = LyricScroll(start: 100, target: 204, startTime: 0, leadingIndex: 1, anchorIndex: 2)
        XCTAssertEqual(motion.position(at: 0.05), 100)
        XCTAssertLessThan(motion.offset(for: 1, at: 0.05), 0)
        XCTAssertEqual(motion.offset(for: 2, at: 0.18), 0, accuracy: 0.001)
        XCTAssertGreaterThan(motion.offset(for: 3, at: 0.18), 0)
        XCTAssertEqual(motion.position(at: 0.18), 149, accuracy: 1)
        for index in 0...100 {
            XCTAssertEqual(motion.offset(for: index, at: motion.endTime), 0, accuracy: 0.001)
        }
    }
    
    @objc func testDragInterruptsCascadeWithoutJumping() {
        let forward = LyricScroll(start: 0, target: 400, startTime: 0, leadingIndex: 1, anchorIndex: 5)
        let offset = forward.position(at: 0.24)
        let rows = (0...10).reduce(into: [Int: Double]()) { offsets, index in
            offsets[index] = forward.offset(for: index, at: 0.24)
        }
        let drag = LyricScroll(start: offset, target: offset, startTime: 0.24, initialOffsets: rows)
        for (index, value) in rows {
            XCTAssertEqual(drag.offset(for: index, at: 0.24), value, accuracy: 0.001)
            XCTAssertEqual(drag.offset(for: index, at: drag.endTime), 0, accuracy: 0.001)
        }
    }
    
    @objc func testInterruptedScrollReversesFromVisibleOffset() {
        let forward = LyricScroll(start: -67, target: 200, startTime: 10)
        XCTAssertEqual(forward.position(at: 9), -67)
        let visible = forward.position(at: 10.15)
        XCTAssertGreaterThan(visible, -67)
        XCTAssertLessThan(visible, 200)
        let reverse = LyricScroll(start: visible, target: -67, startTime: 10.15)
        XCTAssertEqual(reverse.position(at: 10.15), visible, accuracy: 0.001)
        XCTAssertLessThan(reverse.position(at: 10.25), visible)
        XCTAssertEqual(reverse.position(at: 11), -67)
    }
}

@main
private struct LyricTimelineTestRunner {
    static func main() {
        let suite = LyricTimelineTests.defaultTestSuite
        suite.run()
        guard let result = suite.testRun, result.executionCount == 20, result.totalFailureCount == 0 else {
            fatalError("Lyric timeline tests failed")
        }
    }
}
