import CoreGraphics
import Foundation
import SwiftGraphUI
import Testing

@testable import GraphLayoutGallery
@testable import SwiftGraph

@Suite struct CodeReviewRegressionTests {
    private struct CustomLabelPayload: GraphLabelData {
        var label: String
    }

    @Test func layoutProgressSinkDeallocatesAfterThrownRun() async {
        struct Boom: Error {}
        weak var weakSink: LayoutProgressSink?
        await #expect(throws: Boom.self) {
            let sink = LayoutProgressSink(handler: { _ in }, minimumInterval: .zero)
            weakSink = sink
            try await withLayoutProgress(sink) {
                try LayoutStageScope.run("Failing") {
                    LayoutStageScope.tick(1, of: 4)
                    throw Boom()
                }
            }
        }
        #expect(weakSink == nil)
    }

    @Test func applyAsyncReportsStagesInsideWithLayoutProgressAndClampsInfiniteWeight() async throws {
        let graph = LayoutGraph()
        let a = LayoutNode(id: "A", width: 40, height: 20)
        let b = LayoutNode(id: "B", width: 40, height: 20)
        graph.addNode(a)
        graph.addNode(b)
        graph.addEdge(LayoutEdge(source: a, target: b))

        let recorder = ProgressRecorder()
        try await withLayoutProgress(recorder.sink()) {
            try await LayoutBuilder.create(graph)
                .useCircular()
                .stage("First", weight: .infinity)
                .useHierarchical()
                .stage("Second", weight: 2)
                .applyAsync()
        }
        #expect(recorder.stageNames.contains("First"))
        #expect(recorder.stageNames.contains("Second"))
        #expect(recorder.reports.allSatisfy { $0.fraction.isFinite })
        #expect(recorder.endsComplete)
    }

    @Test func rectIntersectsLineRejectsNaNAndNegativeDimensions() {
        let normal = Rect(x: 0, y: 0, width: 100, height: 100)
        #expect(!normal.intersectsLine(Point(x: .nan, y: 10), Point(x: 50, y: 50)))
        #expect(!normal.intersectsLine(Point(x: 10, y: 10), Point(x: 50, y: .nan)))
        let inverted = Rect(x: 10, y: 10, width: -20, height: 20)
        #expect(!inverted.intersectsLine(Point(x: -50, y: 0), Point(x: 50, y: 50)))
    }

    @Test func clearAreaTerminatesAtLargeFloat32Coordinates() throws {
        let graph = LayoutGraph()
        let a = LayoutNode(id: "A", width: 50.00390625, height: 30)
        a.bounds = Rect(x: 100_000, y: 100_000, width: 50.00390625, height: 30)
        let b = LayoutNode(id: "B", width: 50, height: 30)
        b.bounds = Rect(x: 99_800.0078125, y: 100_000, width: 50, height: 30)
        graph.addNode(a)
        graph.addNode(b)

        let algorithm = ClearAreaLayoutAlgorithm(Rect(x: 99_990, y: 99_990, width: 80, height: 60))
        try algorithm.applyLayout(graph)
        #expect(graph.nodes.allSatisfy { $0.x.isFinite && $0.y.isFinite })
        #expect(!a.bounds.intersects(algorithm.clearArea))
    }

    @Test func fittedCirclePlacementTerminatesOnNonFiniteInputs() {
        let rects = [Rect(x: 0, y: 0, width: 100, height: 50), Rect(x: 0, y: 0, width: 100, height: 50)]
        let result = fittedCirclePlacement(rects, minimum: .infinity)
        #expect(result.angles.count == 2)
    }

    @Test func componentLayoutKeepsGroupedHierarchyIntact() async throws {
        func makeGroupedDisconnected() throws -> LayoutGraph {
            let graph = LayoutGraph()
            let g1 = try graph.addGroup(id: "G1")
            let a = LayoutNode(id: "A", width: 60, height: 30)
            let b = LayoutNode(id: "B", width: 60, height: 30)
            try graph.addNode(a, to: g1)
            try graph.addNode(b, to: g1)
            graph.addEdge(LayoutEdge(source: a, target: b))

            let g2 = try graph.addGroup(id: "G2")
            let c = LayoutNode(id: "C", width: 60, height: 30)
            try graph.addNode(c, to: g2)
            return graph
        }

        let syncGraph = try makeGroupedDisconnected()
        try ComponentLayout(RecursiveGroupLayout(HierarchicalLayoutAlgorithm())).applyLayout(syncGraph)
        let syncG1 = try #require(syncGraph.nodes.first { $0.id == "G1" })
        let syncA = try #require(syncGraph.nodes.first { $0.id == "A" })
        #expect(syncG1.bounds.contains(syncA.center))

        let asyncGraph = try makeGroupedDisconnected()
        try await ComponentLayoutOperation(
            RecursiveGroupLayoutOperation(HierarchicalLayoutOperation(backend: .cpu)),
            backend: .cpu
        )
        .applyLayoutAsync(asyncGraph)
        let asyncG1 = try #require(asyncGraph.nodes.first { $0.id == "G1" })
        let asyncA = try #require(asyncGraph.nodes.first { $0.id == "A" })
        #expect(asyncG1.bounds.contains(asyncA.center))
    }

    @Test func directedAsyncPreservesPortCandidates() async throws {
        func makeGraph() -> LayoutGraph {
            let graph = LayoutGraph()
            let a = LayoutNode(id: "A", width: 80, height: 40)
            let b = LayoutNode(id: "B", width: 80, height: 40)
            graph.addNode(a)
            graph.addNode(b)
            let edge = LayoutEdge(source: a, target: b)
            edge.sourcePortCandidates = [.top]
            edge.targetPortCandidates = [.bottom]
            graph.addEdge(edge)
            return graph
        }

        let sourceGraph = makeGraph()
        let snapshot = try DirectedExecutionSnapshot(sourceGraph)
        let restored = snapshot.makeGraph()
        #expect(restored.edges[0].sourcePortCandidates == [.top])
        #expect(restored.edges[0].targetPortCandidates == [.bottom])

        let syncGraph = makeGraph()
        let asyncGraph = makeGraph()
        try DirectedLayoutOperation().apply(syncGraph)
        try await DirectedLayoutAsyncOperation(backend: .cpu).applyLayoutAsync(asyncGraph)
        #expect(asyncGraph.nodes.map(\.bounds) == syncGraph.nodes.map(\.bounds))
        #expect(asyncGraph.edges.map(\.path) == syncGraph.edges.map(\.path))
    }

    @Test func corridorUsageHandlesTouchingWallsAcrossBucketBoundary() {
        let graph = LayoutGraph()
        let left = LayoutNode(id: "L", width: 100.0005, height: 100)
        left.bounds = Rect(x: 0, y: 0, width: 100.0005, height: 100)
        let right = LayoutNode(id: "R", width: 100, height: 100)
        right.bounds = Rect(x: 99.9995, y: 0, width: 100, height: 100)
        graph.addNode(left)
        graph.addNode(right)
        let walls = CorridorWalls(graph.nodes, reach: 50)
        let usage = CorridorUsage(walls: walls, spacing: 10, clearance: 8)
        let cost = usage.cost(Point(x: 100, y: 10), Point(x: 100, y: 90))
        #expect(cost.isFinite)
    }

    @Test func portDistributorKeepsEndpointsInsideNarrowNodes() {
        let graph = LayoutGraph()
        let narrow = LayoutNode(id: "N", width: 2, height: 2)
        narrow.bounds = Rect(x: 100, y: 100, width: 2, height: 2)
        let target = LayoutNode(id: "T", width: 40, height: 40)
        target.bounds = Rect(x: 200, y: 90, width: 40, height: 40)
        graph.addNode(narrow)
        graph.addNode(target)
        let edge = LayoutEdge(source: narrow, target: target)
        edge.path = [Point(x: 102, y: 101), Point(x: 200, y: 101)]
        graph.addEdge(edge)

        PortDistributor().finishRoutes(graph)
        let start = edge.path[0]
        #expect(start.y >= narrow.bounds.top && start.y <= narrow.bounds.bottom)
    }

    @Test func clusterLayoutUpdatesInterClusterEdgePaths() async throws {
        let graph = LayoutGraph()
        let nodes = (0..<6).map { LayoutNode(id: "n\($0)", width: 40, height: 20) }
        for (i, n) in nodes.enumerated() {
            n.bounds = Rect(x: Float(i) * 1000, y: Float(i) * 1000, width: 40, height: 20)
            graph.addNode(n)
        }
        // Two triangles connected by a bridge edge.
        let pairs = [(0, 1), (1, 2), (2, 0), (3, 4), (4, 5), (5, 3), (2, 3)]
        for (u, v) in pairs {
            let e = LayoutEdge(source: nodes[u], target: nodes[v])
            e.path = [Point(x: -9999, y: -9999), Point(x: -8888, y: -8888)]
            graph.addEdge(e)
        }

        let op = ClusterLayoutOperation(CircularLayoutAlgorithm(), backend: .cpu)
        try await op.applyLayoutAsync(graph)
        let bridge = graph.edges.last!
        #expect(bridge.path.first == bridge.source.center)
        #expect(bridge.path.last == bridge.target.center)
    }

    @Test func graphSnapshotHandlesCyclicParentsAndGraphLabelData() {
        let graph = LayoutGraph()
        let a = LayoutNode(id: "A", width: 60, height: 30)
        let b = LayoutNode(id: "B", width: 60, height: 30)
        graph.addNode(a)
        graph.addNode(b)
        // Intentionally introduce a parent cycle.
        a.parent = b
        b.parent = a
        let edge = LayoutEdge(source: a, target: b, data: CustomLabelPayload(label: "custom-text"))
        edge.path = [Point(x: 0, y: 0), Point(x: 100, y: 0)]
        graph.addEdge(edge)

        let snapshot = GraphSnapshot(graph: graph)
        #expect(snapshot.nodes.count == 2)
        #expect(snapshot.edges[0].label == "custom-text")

        // Break cycle so nodes can deallocate cleanly.
        a.parent = nil
        b.parent = nil
    }

    @Test func graphViewportRejectsZeroAndNegativeZoomFactors() {
        var viewport = GraphViewport(zoom: 1.5, pan: .zero, minZoom: 0.5, maxZoom: 2.0)
        viewport.zoomOut(factor: 0)
        #expect(viewport.zoom == 1.5)
        viewport.zoomIn(factor: -2)
        #expect(viewport.zoom == 1.5)
        viewport.zoomIn(factor: .nan)
        #expect(viewport.zoom == 1.5)
    }

    // MARK: Concurrency and recursion (C1, C2, C4, C8)

    private static func makePair() -> LayoutGraph {
        let graph = LayoutGraph()
        let a = LayoutNode(id: "A", width: 40, height: 20)
        let b = LayoutNode(id: "B", width: 40, height: 20)
        graph.addNode(a)
        graph.addNode(b)
        graph.addEdge(LayoutEdge(source: a, target: b))
        return graph
    }

    private static func tinyExample(_ id: String) -> GraphExample {
        GraphExample(
            id: id,
            title: id,
            category: "Tests",
            summary: "",
            makeGraph: { makePair() },
            configure: { builder, _ in builder.useCircular() }
        )
    }

    /// C1: the preview renderers block the main thread while the layout runs. The layout must not need the
    /// main actor, or it waits for the blocked thread until the timeout and the preview gets no snapshot.
    @MainActor @Test func synchronousPreviewRenderDoesNotDeadlockOnMainActor() throws {
        let single = Self.tinyExample("single").renderSynchronously(timeout: 3)
        let snapshot = try single.get()
        #expect(snapshot.nodes.count == 2)

        let examples = [Self.tinyExample("first"), Self.tinyExample("second")]
        let all = GraphExample.renderAllSynchronously(examples, timeout: 3)
        #expect(Set(all.keys) == ["first", "second"])
        for result in all.values { #expect(throws: Never.self) { try result.get() } }
    }

    /// C1: a progress handler must not make the layout wait for the main actor either.
    @MainActor @Test func snapshotRenderWithProgressHandlerCompletesWhileMainActorIsBlocked() {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            _ = try? await GraphSnapshot.render(
                makeGraph: { Self.makePair() },
                configure: { builder, _ in builder.useCircular() },
                onProgress: { _ in }
            )
            done.signal()
        }
        #expect(done.wait(timeout: .now() + 3) == .success)
    }

    /// C2: a cancelled render must throw rather than return a snapshot of a graph whose layout was abandoned.
    @Test func cancelledSnapshotRenderThrowsCancellationError() async {
        let task = Task {
            try await GraphSnapshot.render(
                makeGraph: {
                    // Hold the render until the test has cancelled it, so the outcome does not race.
                    let deadline = Date().addingTimeInterval(5)
                    while !Task.isCancelled, Date() < deadline { usleep(1_000) }
                    return Self.makePair()
                },
                configure: { builder, _ in builder.useCircular().useHierarchical() }
            )
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    /// C4: `layoutProgress()` runs the pipeline in a detached task, which would drop the caller's profiler.
    @Test func layoutProgressForwardsStageProfilerToDetachedLayout() async throws {
        let graph = Self.makePair()
        let builder = LayoutBuilder.create(graph)
            .useCircular()
            .stage("Profiled circular")
        let (_, stages) = try await withLayoutStageProfiling {
            for try await _ in builder.layoutProgress() {}
        }
        #expect(stages.contains { $0.path.first == "Profiled circular" })
    }

    /// C8: cycle classification walked the graph recursively, so a long chain overflowed the stack.
    @Test func directedPrepareHandlesLongChainWithoutRecursion() throws {
        let count = 50_000
        let graph = LayoutGraph()
        let nodes = (0..<count).map { LayoutNode(id: String(format: "n%06d", $0), width: 10, height: 10) }
        for node in nodes { graph.addNode(node) }
        for i in 1..<count { graph.addEdge(LayoutEdge(source: nodes[i - 1], target: nodes[i])) }
        // Close the chain into a cycle so the walk must find and classify a feedback edge at full depth.
        graph.addEdge(LayoutEdge(source: nodes[count - 1], target: nodes[0]))

        let plan = try DirectedLayoutOperation().prepare(graph)
        #expect(plan != nil)
    }
}
