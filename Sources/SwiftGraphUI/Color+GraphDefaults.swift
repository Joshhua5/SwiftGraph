import SwiftUI

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

extension Color {
    #if canImport(AppKit) && !targetEnvironment(macCatalyst)

    /// Default fill color for leaf nodes.
    public static let graphNodeFill = Color(nsColor: .controlBackgroundColor)

    /// Default background color for edge label badges.
    public static let graphLabelBackground = Color(nsColor: .windowBackgroundColor)

    /// Default background color for the graph canvas and group title tabs.
    public static let graphCanvasBackground = Color(nsColor: .textBackgroundColor)

    /// Default border color for graph view frames.
    static let graphBorder = Color(nsColor: .separatorColor)
    #elseif canImport(UIKit)

    /// Default fill color for leaf nodes.
    public static let graphNodeFill = Color(uiColor: .secondarySystemBackground)

    /// Default background color for edge label badges.
    public static let graphLabelBackground = Color(uiColor: .systemBackground)

    /// Default background color for the graph canvas and group title tabs.
    public static let graphCanvasBackground = Color(uiColor: .systemBackground)

    /// Default border color for graph view frames.
    static let graphBorder = Color(uiColor: .separator)
    #else

    /// Default fill color for leaf nodes.
    public static let graphNodeFill = Color.secondary.opacity(0.12)

    /// Default background color for edge label badges.
    public static let graphLabelBackground = Color.primary.opacity(0.05)

    /// Default background color for the graph canvas and group title tabs.
    public static let graphCanvasBackground = Color.clear

    /// Default border color for graph view frames.
    static let graphBorder = Color.secondary.opacity(0.3)
    #endif
}

// MARK: - Per-Element Style Overrides
