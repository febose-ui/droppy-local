import Foundation
import os

/// Type-erased sendability for a value whose crossing is safe for a reason
/// the compiler cannot see: every use site must state that reason (usually
/// "touched only on the main actor after the hop") and keep the value out of
/// concurrent mutation. Prefer real `Sendable` types wherever the type system
/// can express the invariant.
struct UncheckedSendableBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

/// A tiny verified-Sendable counter for measurement probes. The integer is
/// mutable only inside the OS lock, so the class itself has no shared mutable state.
final class LockedCounter: Sendable {
    private let count = OSAllocatedUnfairLock(initialState: 0)
    func inc() { count.withLock { $0 += 1 } }
    func value() -> Int { count.withLock { $0 } }
}
