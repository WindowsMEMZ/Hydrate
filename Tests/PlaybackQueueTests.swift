import XCTest

final class PlaybackQueueTests: XCTestCase {
    @objc func testSequentialPlaybackStopsAtEnd() {
        var queue = PlaybackQueue<Int>()
        queue.reset(with: [2, 3, 4], shuffled: false)
        XCTAssertEqual(queue.currentItem, 2)
        XCTAssertEqual(queue.upcomingItems, [3, 4])
        XCTAssertTrue(queue.advance(repeating: false))
        XCTAssertEqual(queue.currentItem, 3)
        XCTAssertTrue(queue.advance(repeating: false))
        XCTAssertFalse(queue.advance(repeating: false))
        XCTAssertEqual(queue.currentItem, 4)
        XCTAssertTrue(queue.upcomingItems.isEmpty)
    }
    
    @objc func testListRepeatRestartsEntireQueue() {
        var queue = PlaybackQueue<Int>()
        queue.reset(with: [2, 3, 4], shuffled: false)
        XCTAssertTrue(queue.selectUpcoming(at: 1))
        XCTAssertTrue(queue.advance(repeating: true))
        XCTAssertEqual(queue.currentItem, 2)
        XCTAssertEqual(queue.upcomingItems, [3, 4])
    }
    
    @objc func testShufflePreservesCurrentAndEveryUpcomingItem() {
        for _ in 0..<100 {
            var queue = PlaybackQueue<Int>()
            queue.reset(with: Array(0..<10), shuffled: true)
            XCTAssertEqual(queue.currentItem, 0)
            XCTAssertEqual(queue.upcomingItems.sorted(), Array(1..<10))
            XCTAssertTrue(queue.advance(repeating: false))
            let current = queue.currentItem
            let remaining = queue.upcomingItems.sorted()
            queue.setShuffleEnabled(false)
            XCTAssertEqual(queue.currentItem, current)
            XCTAssertEqual(queue.upcomingItems, remaining)
        }
    }
    
    @objc func testShuffledCyclesDoNotRepeatBoundaryTrack() {
        var queue = PlaybackQueue<Int>()
        queue.reset(with: [0, 1, 2, 3], shuffled: true)
        for _ in 0..<100 {
            var played = [queue.currentItem!]
            for _ in 0..<3 {
                XCTAssertTrue(queue.advance(repeating: true))
                played.append(queue.currentItem!)
            }
            XCTAssertEqual(played.sorted(), [0, 1, 2, 3])
            let last = queue.currentItem
            XCTAssertTrue(queue.advance(repeating: true))
            XCTAssertNotEqual(queue.currentItem, last)
        }
    }
    
    @objc func testSelectionAndPreviousFollowPlaybackOrder() {
        var queue = PlaybackQueue<Int>()
        queue.reset(with: [0, 1, 2, 3], shuffled: false)
        XCTAssertFalse(queue.selectUpcoming(at: -1))
        XCTAssertFalse(queue.selectUpcoming(at: 3))
        XCTAssertTrue(queue.selectUpcoming(at: 1))
        XCTAssertEqual(queue.currentItem, 2)
        XCTAssertEqual(queue.upcomingItems, [3])
        XCTAssertTrue(queue.retreat())
        XCTAssertEqual(queue.currentItem, 1)
        XCTAssertTrue(queue.retreat())
        XCTAssertFalse(queue.retreat())
    }
    
    @objc func testEmptyAndSingleItemQueues() {
        var queue = PlaybackQueue<Int>()
        queue.reset(with: [], shuffled: true)
        XCTAssertNil(queue.currentItem)
        XCTAssertTrue(queue.upcomingItems.isEmpty)
        XCTAssertFalse(queue.advance(repeating: true))
        XCTAssertFalse(queue.retreat())
        XCTAssertFalse(queue.selectUpcoming(at: 0))
        queue.setShuffleEnabled(false)
        queue.reset(with: [7], shuffled: true)
        XCTAssertFalse(queue.advance(repeating: false))
        XCTAssertTrue(queue.advance(repeating: true))
        XCTAssertEqual(queue.currentItem, 7)
        XCTAssertTrue(queue.upcomingItems.isEmpty)
    }
    
    @objc func testStartingAnotherQueueDiscardsPreviousHistory() {
        var queue = PlaybackQueue<Int>()
        queue.reset(with: [0, 1, 2], shuffled: false)
        queue.advance(repeating: false)
        queue.reset(with: [9, 10], shuffled: false)
        XCTAssertEqual(queue.currentItem, 9)
        XCTAssertEqual(queue.upcomingItems, [10])
        XCTAssertFalse(queue.retreat())
    }
}

@main
private struct PlaybackQueueTestRunner {
    static func main() {
        let suite = PlaybackQueueTests.defaultTestSuite
        suite.run()
        guard let result = suite.testRun, result.executionCount == 7, result.totalFailureCount == 0 else {
            fatalError("Playback queue tests failed")
        }
    }
}
