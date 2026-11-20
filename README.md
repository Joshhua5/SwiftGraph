# SwiftGraph

A native Swift package implementing the layout, routing, analysis, and composition capabilities of `Waring.Core.Graph`. It has no external package dependencies or UI framework dependency. Requires Swift 6.4; the package declares macOS 13 and iOS 16 minimums.

## Quick start

Add the package in Xcode, or add a local dependency to your package manifest:

```swift
.package(path: "../SwiftGraph")
```

Add `SwiftGraph` to your target's dependencies, then:

```swift
import SwiftGraph

let graph = LayoutGraph()
let source = LayoutNode(id: "source", width: 120, height: 50)
let target = LayoutNode(id: "target", width: 120, height: 50)
graph.addNode(source)
graph.addNode(target)
graph.addEdge(LayoutEdge(source: source, target: target))

try await LayoutBuilder.create(graph)
    .useHierarchical {
        $0.nodeSeparation = 80
        $0.layerSeparation = 120
    }
    .finishRoutes(style: .polyline)
    .applyAsync()

// Read source.bounds, target.bounds and graph.edges[0].path for rendering.
```

For a preset:

```swift
try await LayoutBuilder.create(graph)
    .applyPattern(.enterpriseArchitecture)
    .clipEdgeEndpoints()
    .applyAsync()
```

For direct synchronous use:

```swift
let algorithm = HierarchicalLayoutAlgorithm()
try algorithm.applyLayout(graph)
```

Every `LayoutAlgorithm` also offers `try await algorithm.applyLayoutAsync(graph)`. Existing CPU algorithms use a synchronous default; the builder awaits the protocol's async requirement, and async-only algorithms conform to `AsyncLayoutAlgorithm`. Run expensive synchronous CPU layouts on the caller's chosen background executor. The optional Metal operations below move computation to a reusable executor and suspend while the GPU runs. Mutable graphs, algorithms and builders are intentionally **not Sendable**; confine each graph and its pipeline to one task or actor. The builder executes steps sequentially, checks cancellation between steps, and supports both `transform` and `transformAsync`. A cancelled pipeline is not transactional; completed steps remain applied.

## Metal backend

Built-in layouts, routing, geometry utilities and analysis have async overloads for explicit `.cpu`, `.metal`, and opt-in `.automatic` execution. All 17 presets forward the backend. Existing builder methods without a backend argument retain their CPU behavior. See the [coverage tracker](docs/METAL-PARITY-TRACKER.md) for validation status and the [API guide](docs/METAL-EXECUTION.md) for the operation map.

```swift
let executor = LayoutExecutor() // Reuse across layouts; .shared is also available.

try await LayoutBuilder.create(graph)
    .useOrganic(backend: .metal, executor: executor) {
        $0.iterations = 100
        $0.initialTemperature = 80
    }
    .routeWithBundling(backend: .metal, executor: executor) {
        $0.iterations = 30
        $0.segments = 10
    }
    .finishRoutes(style: .polyline, backend: .metal, executor: executor)
    .applyAsync()
```

Metal execution uses completion handlers, cached pipelines and pooled buffers. Graph objects remain on their owning task/actor; only Sendable geometry snapshots cross to the executor. Cancellation and edits made during a suspended operation discard its result. Fixed and unselected organic nodes preserve their exact coordinates, and bundling preserves endpoint coordinates and self-loop paths.

`.metal` reports missing hardware or unsuitable Float precision. `.automatic` uses configurable size/iteration heuristics and can fall back to CPU; unexpected GPU errors still propagate. Inspect `LayoutBuilder.lastExecutionMetrics` or an operation’s `lastMetrics` for the selected backend, CPU/Metal stages and timings. `LayoutExecutor.statistics()` reports resource reuse. Metal arithmetic uses Float or split Float components with exact CPU refinement where required; numerical results can differ slightly from CPU results.

See [Metal usage, guarantees and limits](docs/METAL.md). The older `AcceleratedOrganicLayoutAlgorithm` remains a synchronous benchmark API; use the integrated operations above in applications.

## Graph model

- `Point`, `Size`, and `Rect` are `Hashable`, `Codable`, `Sendable` values using `Float` coordinates (with `Double` convenience overloads).
- `LayoutNode`, `LayoutEdge`, and `LayoutGraph` have reference semantics. Node equality and hashing use object identity, independent of the string ID.
- `x` and `y` are the **top-left** corner. Setting `center` preserves the node's size.
- `data: Any?` belongs to the caller. Algorithms never replace it. Analysis results and flags use `metadata: [String: Any]` and `GraphMetadataKeys`.
- `addNode` attaches a parentless node to the invisible root. Use `addGroup(id:parent:frame:)`, `addNode(_:to:)`, and `moveNode(_:to:)` to maintain group ownership and registration together. Manual `parent`/`children` construction remains supported; register both groups and leaves in `graph.nodes`.
- `addNodeDetached` gives temporary subgraphs membership without changing the original hierarchy. Parents are weak references to avoid ownership cycles.
- Use finite coordinates, nonnegative dimensions and unique node references. String IDs should be unique when using ID-based selection, lane or cell assignments.

### Framed groups and nested layouts

Use recursive composition to give each group an independent layout. Frames grow
around their children, internal routes, and measured edge labels. Parent layouts
use the complete frame dimensions and connections between their descendants.

```swift
let graph = LayoutGraph()
let service = try graph.addGroup(id: "Service", frame: GroupFrameOptions(
    headerSize: Size(width: 180, height: 24))) // Measured by your renderer.
let workers = try graph.addGroup(id: "Workers", parent: service, frame: GroupFrameOptions(
    padding: LayoutInsets(top: 16, left: 24, bottom: 24, right: 24),
    headerSize: Size(width: 120, height: 24),
    minimumSize: Size(width: 200, height: 120)))
let first = LayoutNode(id: "first", width: 80, height: 36)
let second = LayoutNode(id: "second", width: 80, height: 36)
try graph.addNode(first, to: workers)
try graph.addNode(second, to: workers)
graph.addEdge(LayoutEdge(source: first, target: second))

try await LayoutBuilder.create(graph)
    .wrapWithRecursiveGroups(HierarchicalLayoutAlgorithm()) { groups in
        groups.groupLayoutSelector = { group in
            if group === workers { return CircularLayoutAlgorithm() }
            return HierarchicalLayoutAlgorithm()
        }
    }
    .clipEdgeEndpoints()
    .applyAsync()

// Draw service.bounds and workers.bounds behind the nodes.
// Draw titles in groupHeaderBounds; groupContentBounds is the usable content area.
```

`GroupFrameOptions` defaults to 20 units of padding on every side, no header,
and zero minimum dimensions. Headers occupy a strip above content; their measured
width can widen the frame. Minimum size includes padding and the header. Empty
groups use the same sizing rules. Groups without explicit options use the
wrapper's `groupPadding`. All output rectangles use world coordinates.

`groupLayoutSelector` runs on the caller's group objects, including the invisible
root, before execution. The core layout is the default when no selector is set.
Child frames appear to layout cores as ordinary sized node proxies. Cores must
preserve topology and may enlarge frames, but shrinking a frame below its measured
size throws an input error. Overlapping sibling frames are separated before their
contents move as rigid units. Ordinary layout calls do not recurse automatically.

Cross-group connections use obstacle-avoiding polylines. They can cross their
containing frames, but avoid unrelated frames and reserved title rectangles.
Usable internal layout paths are retained. The wrappers expose `unroutableEdges`
using original edge identities; failed routes remain visible as direct lines.
Polyline routing does not interpret port constraints. Self-loops supplied by a
core or earlier pipeline step are included when fitting frames.

By default, `optimizeIncomingEdges` refines placement using incoming cross-group
connections and their actual target positions. It tries lateral shifts of frames
and nodes within available content space, preserving frame sizes and sibling
spacing. A move must shorten incoming routes without increasing the total length
of affected routes, escaping a frame, or obstructing another route or title.
Fixed nodes and their containing subtrees are not moved by this refinement.
Set `optimizeIncomingEdges = false` to retain the core placement after frame fitting.
This is a bounded heuristic, not a global minimum-length guarantee.

For async or Metal cores, use `RecursiveGroupLayoutOperation`, or the async/backend
overloads of `wrapWithRecursiveGroups` and `wrapWithFullComposition`; they have the
same configuration closure. Recursive composition commits only when every child
succeeds. Cancellation, invalid output, or frame/hierarchy edits during a suspended
operation discard the result. Hierarchy processing and frame measurement stay on
CPU, as does incoming-edge refinement; selected child layouts and initial routing
retain their backend and metrics.

Rendering and text measurement belong to the caller. This API provides growing
frames, without fixed-size clipping or collapsed groups. If later pipeline steps
move nodes, change labels, or add routes, run recursive layout again to refresh
containment. See the `frames-mixed-layouts`, `frames-large-headers`, and
`frames-obstacle-detour` cases in the visual gallery.

## Included algorithms

| Family | Types |
| --- | --- |
| Hierarchical | `HierarchicalLayoutAlgorithm`, `SeriesParallelLayoutAlgorithm` |
| Organic and refinement | `OrganicLayoutAlgorithm`, `BarycenterLayoutAlgorithm`, `RemoveOverlapsLayoutAlgorithm` |
| Tree and radial | `TreeLayoutAlgorithm`, `RadialTreeLayoutAlgorithm`, `BalloonLayoutAlgorithm`, `RadialLayoutAlgorithm`, `RadialStarLayoutAlgorithm`, `OrgChartLayoutAlgorithm` |
| Grid and packing | `OrthogonalLayoutAlgorithm`, `PartitionGridLayoutAlgorithm`, `TabularLayoutAlgorithm`, `KandinskyLayoutAlgorithm`, `CircularLayoutAlgorithm`, `CompactDiskLayoutAlgorithm`, `VerticalStackLayoutAlgorithm` |
| Specialized | `SwimlaneLayoutAlgorithm`, `TreeMapLayoutAlgorithm`, `AlignmentLayoutAlgorithm`, `FillAreaLayoutAlgorithm`, `ClearAreaLayoutAlgorithm`, `GivenCoordinatesLayoutAlgorithm` |
| Composition | `ComponentLayout`, `MultiPageLayoutAlgorithm`, `RecursiveGroupLayout`, `SubgraphLayoutAlgorithm` |
| Analysis | `PageRankAlgorithm`, `LabelPropagationClusteringAlgorithm` (deprecated `LouvainClusteringAlgorithm` alias) |
| Labels | `LabelPlacementAlgorithm`, `LabelLayoutAlgorithm` |

All 17 `LayoutPatternType` presets are available. Builder extensions also include grain swimlanes, importance-based and cluster-based layouts, routing suffixes and explicit composition helpers.

Every preset fits nested groups around measured children and routes their edges
before fitting the containing frame. Network-topology hubs are selected per
container; their circle grows when child frames need more space. Independent
forest roots pack into rows while retaining each tree's internal structure.

Radial, radial-tree, and radial-star layouts account for measured node sizes when
spacing rings and repair routes through unrelated nodes. Configured radial spacing
is a minimum; large nodes can require a larger drawing.

`SubgraphLayoutAlgorithm.avoidUnselectedNodes` defaults to `true`. When necessary,
it translates the selected arrangement, owned paths, and labels as one unit to
clear untouched nodes by ten units. Untouched nodes and unrelated paths remain
exactly fixed. Clearance takes priority over `preserveCentroid`; disable
`avoidUnselectedNodes` to retain the previous centroid-only placement behavior.

### Pinned nodes and analysis

```swift
source.metadata[GraphMetadataKeys.fixed] = true

target.metadata[GraphMetadataKeys.layoutSubset] = true
let organic = OrganicLayoutAlgorithm()
organic.scope = .subset
try organic.applyLayout(graph)

try PageRankAlgorithm().applyLayout(graph)
let score = target.metadata[GraphMetadataKeys.pageRank] as? Double
```

`OrganicLayoutAlgorithm` defaults to a deterministic quality search with size-aware separation and component packing. Use `OrganicLayoutAlgorithm(quality: .legacy)` (or `OrganicLayoutConfiguration(quality: .legacy)`) for the former force behavior and defaults. Quality mode prioritizes readability over latency; `initialization = .current` restricts candidate starts to supplied positions. See [organic quality controls and diagnostics](docs/ORGANIC.md). It preserves fixed nodes exactly and moves only selected nodes in subset scope. `BarycenterLayoutAlgorithm` also honors fixed nodes; other positioning algorithms can reposition them. Organic layout uses exact pair forces for fewer than 64 nodes and Barnes–Hut repulsion otherwise. Its positions and clustering results are deterministic for a fixed graph order.

## Routing

`PolylineEdgeRouter`, `ChannelEdgeRouter`, `BspEdgeRouter`, `OrthogonalGroupedEdgeRouter`, `BusEdgeRouter`, `OctilinearEdgeRouter`, `ParallelEdgeRouter`, `EdgeBundlingRouter`, `CurveFittingEdgeRouter`, and `SelfLoopRouter` implement `EdgeRouter`.

```swift
let edge = graph.edges[0]
edge.sourcePort = .right
edge.targetPortCandidates = [.top, .left]
let router = ChannelEdgeRouter()
router.routeEdges(graph)
let failures = router.unroutableEdges
```

The routing algorithms follow their distinct Waring contracts:

- **Channel:** `gridSize` sets the actual lattice pitch. Non-group nodes block cells; source/target cells remain accessible. Direction-aware A* charges bend and cell congestion costs, reset per call. Explicit ports sit one unit outside the selected side; candidates are selected greedily by distance. Endpoint doglegs join the lattice.
- **Grouped:** channels come from both endpoint ancestor chains. Node placement is left unchanged by default; with `movesNodesToWidenCorridors` (router property or `RoutingConfiguration` field) set, shared corridors can nudge leaf nodes when the destination is free, then reroute incident edges. Canonical shared segments receive lane offsets in both traversal directions, followed by boundary trimming. Group nodes stay fixed.
- **BSP:** routes follow bounded partition segments split at their intersections. Nested wrapper cuts extend to the appropriate parent partition, without extending through sibling bodies. By default the outer frame sits `margin` (20) outside the outermost nodes, routes attach through orthogonal side ports (side middles and positions aligned with the other node), A* charges `bendPenalty` (40) per turn, and `EdgeSeparator` spreads shared channels (`edgeSpacing`, 10). Routes longer than four times endpoint distance compare a finer channel candidate, preserving explicit ports and requiring at least a 25% length improvement. Failed routing falls back to a visible polyline or orthogonal L/Z and is reported in `unroutableEdges`.
- **Polyline:** a straight line when it is clear, otherwise the shortest path over padded obstacle corners, clear of every node body; finished with `EdgeSeparator`.

Channel and BSP routers interpret port constraints and candidates. Failed searches retain visible fallback paths and report their failures; final clearance still needs checking.

`PolylineEdgeRouter` search is deterministic. Padding guides detours; nearby endpoints
can limit the extra clearance beyond node bodies. Unusually long paths compare narrower
padding levels and alternatives without crossing costs, accepting a substantially shorter
clear path. Its final `EdgeSeparator` pass uses `edgeSpacing` (default 10; 0 disables it).

`EdgeSeparator` spreads edges that share a collinear stretch, such as duplicates,
reciprocal pairs and shared corridors, into parallel lanes. Lanes keep a consistent side along
consecutive shared stretches, orthogonal routes stay orthogonal, and an edge whose
separated path would cut a node keeps its route. `LayoutBuilder.separateEdges()` adds
it to any pipeline. Presets use it before curve fitting and self-loops; bundling
presets intentionally keep merged tracks. The mode retains the polyline router's endpoint/group exclusions and does not
interpret ports. Clipping remains explicit.

After any router, call `finishRoutes(style:)` rather than chaining the finishing stages by hand. It runs them in one fixed order (self-loops, repair of routes that cross nodes, endpoint clipping, port distribution, then curve fitting for `.curved`) and is what every preset uses. General routers preserve self-loops; finishing routes them with `SelfLoopRouter`, which draws compact orthogonal corner loops (`loopSize`, default 16) on the corner that is clear of other nodes, crosses the fewest routes and is furthest from attached edges; extra loops on a node take other corners, then nest outward. `EdgeEndpointClipper.clipToNodeBounds` trims endpoints along the actual boundary-crossing segments, making it safe to run repeatedly. Most positioning algorithms emit center-to-center paths; clipping is an explicit rendering preparation step.

Bus, octilinear, parallel, bundling and smoothing routers provide visual styles, not obstacle-clearance guarantees. Smoothing and bundling can change a previously obstacle-free route. The hierarchical algorithm already emits bend points for long edges; avoid replacing those paths unless another routing style is intended.

### Labels

Set `edge.labelBounds` to measured dimensions before `LabelLayoutAlgorithm.applyLabelLayout`. For simple text measurement, use `LabelPlacementAlgorithm`: it accepts a `String`, a dictionary with `Label`/`label`, a payload implementing `GraphLabelData`, or a custom `labelProvider` closure. It uses an approximate width of 8 units per character plus 10 units padding.
Both label operations repair node and label collisions with deterministic candidates
along route segments. Label optimization retains its best state and preserves
measured sizes. Crowded drawings can still have unresolved collisions; the visual
evaluator reports them explicitly.

## Package layout

Each file holds one primary type and is named after it; extensions that add a capability to a shared type are
named `Type+Purpose.swift` and live with the feature they serve (for example
`Layouts/Directed/LayoutBuilder+Directed.swift`).

| Folder in `Sources/SwiftGraph` | Contents |
|---|---|
| `Model/` | `LayoutGraph`, `LayoutNode`, `LayoutEdge`, geometry values and the algorithm protocols |
| `Pipeline/` | `LayoutBuilder`, presets and patterns, transactions and progress reporting |
| `Execution/` | `LayoutExecutor`, backends, metrics and geometry snapshots |
| `Layouts/<Family>/` | One folder per layout family (Basic, Tree, Radial, Hierarchical, Directed, Organic, Barycenter, Compound) with its algorithm, configuration, operation and builder extension |
| `Routing/` | Edge routers, separation, port distribution and routing execution |
| `Analysis/` | PageRank, clustering and the analysis-driven layouts |
| `Labels/` | Label placement and collision repair |
| `Spatial/` | Quad trees and BSP/channel grids |
| `Metal/` | GPU solvers (`MetalForceSolver` and its extensions, `RoutingCompute`) |
| `Shaders/` | Metal shader sources, bundled as a resource |

`Tests/SwiftGraphTests` mirrors these folders, and `Tests/Support` holds the shared evaluation, rendering and
catalogue code used by the tests and the command-line tools.

Formatting follows the checked-in `.swift-format` (4 spaces, 120 columns). Run
`xcrun swift-format format -i -r Sources Tests` before committing and `xcrun swift-format lint -r Sources Tests`
to check.

## Tests

Generate a visual gallery of layouts and routing, with PNG/SVG images, geometry
diagnostics, and before/after comparisons:

```sh
swift run graph-layout-visual render --output .build/visual/run-01
open .build/visual/run-01/index.html
```

See [visual evaluation and agent iteration](docs/VISUAL-EVALUATION.md) for case
selection, baselines, comparison commands, and optional Metal cases.

Render the topology supplied in `docs/graph-topology.json` in every supported
`LayoutPatternType` preset (macOS):

```sh
SWIFTGRAPH_RENDER_TOPOLOGY=1 swift test -c release --filter GraphTopologyRenderingTests
```

The test bundles a copy in `Tests/Fixtures/graph-topology.json`, so it also runs
in a clean checkout. It prints the retained output directory under
`.build/visual/topology-<run-id>`. Open its `contact-sheet.png` for an overview or
an individual `<preset>.png` for agent inspection. Each preset also exports a
zoomable SVG, geometry JSON and `<preset>.quality.json`; `report.md` links all artifacts.
The test checks finite geometry, preserved graph membership, containment, node
overlaps, obstacle/header clearance, routes, and decodable PNG output. Quality
files also record world extents and detour outliers.
Visual quality remains available for agent review.
Rendering this dense graph is opt-in so routine test runs stay fast; the loader
and direction tests run normally. Release mode avoids debug routing overhead.
The render test runs at most four presets concurrently, each on a fresh graph.

To render a new file in the same format, set the input and optionally a new or
empty output directory:

```sh
SWIFTGRAPH_TOPOLOGY_INPUT=docs/graph-topology.json \
SWIFTGRAPH_TOPOLOGY_OUTPUT=.build/visual/topology-review \
SWIFTGRAPH_RENDER_TOPOLOGY=1 \
swift test -c release --filter GraphTopologyRenderingTests/rendersTopologyInEverySupportedPreset
```

To inspect saved geometry without recomputing layouts, set
`SWIFTGRAPH_TOPOLOGY_DETAILS` to a JSON array of requests with `input` (snapshot
path), `output` (image stem), `x`, `y`, `width`, `height`, and optional `edgeIDs`.
Run `swift test -c release --filter GraphTopologyRenderingTests/rendersSavedTopologyDetails`.
Selected-edge details retain original node positions and must be identified as filtered views.

The JSON contains `nodes` (objects with an optional `parent` index) and `edges`
(objects with `source`, `target`, and `bidirectional`). Indices are zero-based
positions in `nodes`. Referenced parents become groups; each edge record remains
one layout edge, with two arrowheads when bidirectional. Missing node sizes use
80 × 32 graph units and labels use node indices. The dense fixture disables
crossing jump decoration while retaining every node, edge, and route.

```sh
swift test
swift test --filter GraphPort
swift test --filter RoutingParityTests
```

The port tests exercise geometry, identity and ownership, cycle safety, mixed node sizes, long-edge bends, composition, pins, cancellation, routing, spatial indexes, labels and every preset. Routing parity tests compare 98 fixtures against paths, node bounds and BSP segments generated by the actual C# reference. See [porting notes](docs/PORTING.md) for fidelity boundaries and [routing parity](docs/routing-parity.md) for regeneration instructions. The separately developed `AcceleratedOrganicLayoutAlgorithm` and `graph-layout-benchmark` experiment coexist with the CPU port; see the Metal spike documentation under `docs/`.

## License

SwiftGraph is licensed under the [MIT License](LICENSE).
