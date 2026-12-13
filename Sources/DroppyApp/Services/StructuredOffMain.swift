import Foundation

/// Runs synchronous or I/O-bound work away from the caller's actor without
/// creating an unstructured task. Unlike `Task.detached`, evaluation is part
/// of the awaiting task: cancellation, completion ordering and lifetime stay
/// structured, and there is no orphan task that can outlive the window/service
/// whose request started it.
enum StructuredOffMain {
    /// The priority argument is accepted at call sites migrated from
    /// `Task.detached`; execution is a nonisolated span in the awaiting task,
    /// so it inherits that task's priority instead of creating a second task.
    static func immediate<Success>(priority: TaskPriority? = nil,
                                   operation: @escaping @Sendable () async -> Success) async -> Success {
        await evaluate(operation)
    }

    static func immediate<Success>(priority: TaskPriority? = nil,
                                   operation: @escaping @Sendable () async throws -> Success) async throws -> Success {
        try await evaluateThrowing(operation)
    }

    nonisolated static func evaluate<Success>(_ operation: @Sendable () async -> Success) async -> Success {
        await operation()
    }

    nonisolated static func evaluateThrowing<Success>(_ operation: @Sendable () async throws -> Success) async throws -> Success {
        try await operation()
    }
}
