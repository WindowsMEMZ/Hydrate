//
//  PlaybackQueue.swift
//  Hydrate
//
//  Created by Closure on 10/8/26.
//

struct PlaybackQueue<Item: Equatable> {
    private var items: [Item] = []
    private var order: [Int] = []
    private var position = 0
    private var isShuffled = false
    
    var currentItem: Item? {
        guard order.indices.contains(position) else { return nil }
        return items[order[position]]
    }
    var upcomingItems: [Item] {
        order.dropFirst(position + 1).map { items[$0] }
    }
    
    mutating func reset(with items: [Item], shuffled: Bool) {
        self.items = items
        order = Array(items.indices)
        position = 0
        isShuffled = shuffled
        setShuffleEnabled(shuffled)
    }
    
    mutating func setShuffleEnabled(_ isEnabled: Bool) {
        isShuffled = isEnabled
        let upcoming = order.dropFirst(position + 1)
        order = Array(order.prefix(position + 1))
            + (isEnabled ? upcoming.shuffled() : upcoming.sorted())
    }
    
    @discardableResult
    mutating func advance(repeating: Bool) -> Bool {
        guard !order.isEmpty else { return false }
        if position + 1 < order.count {
            position += 1
            return true
        }
        guard repeating else { return false }
        
        let previous = order[position]
        order = Array(items.indices)
        if isShuffled {
            order.shuffle()
            if order.count > 1, order.first == previous {
                order.swapAt(0, 1)
            }
        }
        position = 0
        return true
    }
    
    @discardableResult
    mutating func retreat() -> Bool {
        guard position > 0 else { return false }
        position -= 1
        return true
    }
    
    @discardableResult
    mutating func selectUpcoming(at offset: Int) -> Bool {
        let index = position + 1 + offset
        guard offset >= 0, order.indices.contains(index) else { return false }
        position = index
        return true
    }
}
