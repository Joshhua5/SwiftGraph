import CoreGraphics
import Foundation
import SwiftGraph
import SwiftGraphUI

/// A named graph plus the SwiftGraph pipeline used to lay it out.
struct GraphExample: Identifiable, Sendable {
    var id: String
    var title: String
    var category: String
    var summary: String

    /// Guidance shown from the sidebar's info button; `nil` hides the button.
    var info: ExampleInfo? = nil
    var makeGraph: @Sendable () throws -> LayoutGraph
    var configure: @Sendable (LayoutBuilder, LayoutBackend) -> Void

    /// Builds the graph and runs the layout pipeline away from the main actor, reporting its progress in order.
    @concurrent func render(
        backend: LayoutBackend = .cpu,
        onProgress: (@MainActor @Sendable (LayoutProgress) -> Void)? = nil
    ) async throws -> GraphSnapshot {
        try await GraphSnapshot.render(
            backend: backend,
            makeGraph: makeGraph,
            configure: configure,
            onProgress: onProgress
        )
    }

    /// Blocks until `render()` finishes. For previews only: the static preview snapshot is captured
    /// before `.task` work completes. Safe because `render()` is `@concurrent` and passes `onProgress: nil`.
    func renderSynchronously(
        backend: LayoutBackend = .cpu,
        timeout: TimeInterval = 3.5
    ) -> Result<GraphSnapshot, any Error> {
        final class Box: @unchecked Sendable {
            private let lock = NSLock()
            private var value: Result<GraphSnapshot, any Error>?

            func set(_ newValue: Result<GraphSnapshot, any Error>) {
                lock.lock()
                value = newValue
                lock.unlock()
            }

            func get() -> Result<GraphSnapshot, any Error>? {
                lock.lock()
                defer { lock.unlock() }
                return value
            }
        }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        let task = Task.detached {
            do { box.set(.success(try await render(backend: backend, onProgress: nil))) } catch {
                box.set(.failure(error))
            }
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            task.cancel()
            return .failure(CancellationError())
        }
        return box.get() ?? .failure(CancellationError())
    }

    /// Renders multiple examples concurrently for contact-sheet previews.
    static func renderAllSynchronously(
        _ examples: [GraphExample],
        backend: LayoutBackend = .cpu,
        timeout: TimeInterval = 4.0
    ) -> [String: Result<GraphSnapshot, any Error>] {
        final class Box: @unchecked Sendable {
            private let lock = NSLock()
            private var values: [String: Result<GraphSnapshot, any Error>] = [:]

            func set(_ id: String, _ result: Result<GraphSnapshot, any Error>) {
                lock.lock()
                values[id] = result
                lock.unlock()
            }

            func snapshot() -> [String: Result<GraphSnapshot, any Error>] {
                lock.lock()
                defer { lock.unlock() }
                return values
            }
        }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        let task = Task.detached {
            await withTaskGroup(of: (String, Result<GraphSnapshot, any Error>).self) { group in
                for example in examples {
                    group.addTask {
                        do { return (example.id, .success(try await example.render(backend: backend, onProgress: nil))) }
                        catch {
                            return (example.id, .failure(error))
                        }
                    }
                }
                for await (id, result) in group { box.set(id, result) }
            }
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            task.cancel()
        }
        return box.snapshot()
    }
}
