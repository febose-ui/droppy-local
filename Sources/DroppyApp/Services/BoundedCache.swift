import Foundation

/// Insertion-order bounded cache used by small process-lifetime lookup tables.
/// The oldest distinct key is evicted once `maximumEntries` is exceeded; a hit
/// does not refresh position because these caches are correctness-neutral and
/// predictable memory bounds matter more than hit-rate micro-optimisation.
struct BoundedCache<Key: Hashable, Value> {
    let maximumEntries: Int
    private var values: [Key: Value] = [:]
    private var order: [Key] = []

    init(maximumEntries: Int) {
        precondition(maximumEntries > 0)
        self.maximumEntries = maximumEntries
    }

    var count: Int { values.count }
    var keys: [Key] { order.filter { values[$0] != nil } }

    subscript(key: Key) -> Value? { values[key] }

    mutating func insert(_ value: Value, forKey key: Key) {
        if values[key] == nil { order.append(key) }
        values[key] = value
        while values.count > maximumEntries, let victim = order.first {
            order.removeFirst()
            if values.removeValue(forKey: victim) != nil { break }
        }
    }

    mutating func removeAll() {
        values.removeAll(keepingCapacity: false)
        order.removeAll(keepingCapacity: false)
    }
}

extension BoundedCache: Sendable where Key: Sendable, Value: Sendable {}
