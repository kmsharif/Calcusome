import CalcCore
import SwiftUI

extension View {
    /// Draws the caret and selection over a single-line `Text` showing the model's expression,
    /// and lets a click or drag move them.
    func expressionCursor(enabled: Bool, showsCaret: Bool, onTouch: @escaping () -> Void) -> some View {
        overlayPreferenceValue(Text.LayoutKey.self) { layouts in
            if enabled, let first = layouts.first {
                GeometryReader { proxy in
                    ExpressionCursor(edges: Self.edges(of: first.layout, originX: proxy[first.origin].x),
                                     showsCaret: showsCaret, onTouch: onTouch)
                }
            }
        }
    }

    /// x positions between glyphs: one more than the number of glyphs.
    private static func edges(of layout: Text.Layout, originX: CGFloat) -> [CGFloat] {
        let glyphs = layout.first?.flatMap { run in run.map(\.typographicBounds.rect) } ?? []
        guard let first = glyphs.first else { return [] }
        return [originX + first.minX] + glyphs.map { originX + $0.maxX }
    }
}

private struct ExpressionCursor: View {
    @Environment(CalculatorModel.self) private var model
    @Environment(\.theme) private var theme
    let edges: [CGFloat]
    let showsCaret: Bool
    let onTouch: () -> Void
    @State private var dragging = false

    var body: some View {
        ZStack(alignment: .leading) {
            Color.clear
            if showsCaret, !edges.isEmpty {
                let selection = model.selection
                if selection.isEmpty {
                    Capsule().fill(theme.equalsColor)
                        .frame(width: 2)
                        .offset(x: x(at: model.cursor) - 1)
                } else {
                    Rectangle().fill(theme.equalsColor.opacity(0.35))
                        .frame(width: max(0, x(at: selection.upperBound) - x(at: selection.lowerBound)))
                        .offset(x: x(at: selection.lowerBound))
                }
            }
        }
        .accessibilityHidden(true)
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    if !dragging {
                        dragging = true
                        onTouch()
                        model.moveCursor(to: offset(at: drag.startLocation.x))
                    }
                    if drag.translation != .zero { model.moveCursor(to: offset(at: drag.location.x), extending: true) }
                }
                .onEnded { _ in dragging = false }
        )
    }

    /// Long input is truncated at the head, so glyphs line up with the end of the expression.
    private var hidden: Int { model.expression.count - (edges.count - 1) }

    private func x(at offset: Int) -> CGFloat { edges[max(0, min(offset - hidden, edges.count - 1))] }

    private func offset(at x: CGFloat) -> Int {
        let nearest = edges.indices.min { abs(edges[$0] - x) < abs(edges[$1] - x) } ?? 0
        return nearest + hidden
    }
}
