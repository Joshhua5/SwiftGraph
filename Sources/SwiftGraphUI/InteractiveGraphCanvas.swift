import SwiftUI

/// Wraps `GraphCanvas` with drag-to-pan and pinch-to-zoom gestures.
public struct InteractiveGraphCanvas: View {
    public let snapshot: GraphSnapshot
    public var showLabels: Bool?

    private var externalViewport: Binding<GraphViewport>?

    @State private var ownedViewport = GraphViewport()
    @GestureState private var dragDelta: CGSize = .zero
    @GestureState private var pinchScale: CGFloat = 1

    private var viewportBinding: Binding<GraphViewport> {
        externalViewport ?? $ownedViewport
    }

    public init(
        snapshot: GraphSnapshot,
        viewport: Binding<GraphViewport>? = nil,
        showLabels: Bool? = nil
    ) {
        self.snapshot = snapshot
        self.externalViewport = viewport
        self.showLabels = showLabels
    }

    public var body: some View {
        let base = viewportBinding.wrappedValue
        let liveViewport = GraphViewport(
            zoom: max(base.minZoom, min(base.maxZoom, base.zoom * pinchScale)),
            pan: CGSize(
                width: base.pan.width + dragDelta.width,
                height: base.pan.height + dragDelta.height
            ),
            minZoom: base.minZoom,
            maxZoom: base.maxZoom
        )
        GraphCanvas(
            snapshot: snapshot,
            viewport: liveViewport,
            showLabels: showLabels
        )
        .contentShape(Rectangle())
        .gesture(
            DragGesture()
                .updating($dragDelta) { value, state, _ in
                    state = value.translation
                }
                .onEnded { value in
                    viewportBinding.wrappedValue.pan = CGSize(
                        width: viewportBinding.wrappedValue.pan.width + value.translation.width,
                        height: viewportBinding.wrappedValue.pan.height + value.translation.height
                    )
                }
        )
        .simultaneousGesture(
            MagnificationGesture()
                .updating($pinchScale) { value, state, _ in
                    state = value
                }
                .onEnded { value in
                    let current = viewportBinding.wrappedValue
                    viewportBinding.wrappedValue.zoom = max(
                        current.minZoom,
                        min(current.maxZoom, current.zoom * value)
                    )
                }
        )
    }
}
