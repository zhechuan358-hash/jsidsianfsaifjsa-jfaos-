import SwiftUI

struct ScrollMetrics: Equatable {
    var viewport: CGFloat = 0
    var content: CGFloat = 0
    var offset: CGFloat = 0
    var range: CGFloat { max(0, content - viewport) }
    var scrollable: Bool { viewport > 0 && range > 1 }
    var thumbHeight: CGFloat { min(viewport, max(18, viewport * viewport / max(1, content))) }
    var travel: CGFloat { max(0, viewport - thumbHeight) }
    var thumbOffset: CGFloat { range > 0 ? min(range, max(0, offset)) / range * travel : 0 }
    func offset(start: CGFloat, translation: CGFloat) -> CGFloat {
        guard travel > 0 else { return 0 }
        return min(range, max(0, start + translation / travel * range))
    }
}

private struct ThinScrollBar: ViewModifier {
    @State private var metrics = ScrollMetrics()
    @State private var position = ScrollPosition(edge: .top)
    @State private var dragStart: CGFloat?
    @State private var hovering = false
    @State private var overContent = false
    @State private var scrolling = false
    func body(content: Content) -> some View {
        content
            .scrollIndicators(.never)
            .scrollPosition($position)
            .onHover { overContent = $0 }
            .onScrollPhaseChange { _, phase in scrolling = phase != .idle }
            .onScrollGeometryChange(for: ScrollMetrics.self) { geometry in
                ScrollMetrics(viewport: geometry.containerSize.height,
                              content: geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom,
                              offset: geometry.contentOffset.y + geometry.contentInsets.top)
            } action: { _, value in metrics = value }
            .overlay(alignment: .topTrailing) {
                if metrics.scrollable {
                    Capsule().fill(Color.primary.opacity(hovering || dragStart != nil ? 0.55 : 0.26))
                        .frame(width: 3, height: metrics.thumbHeight)
                        .frame(width: 12)
                        .contentShape(Rectangle())
                        .opacity(overContent || hovering || scrolling || dragStart != nil ? 1 : 0)
                        .offset(x: 12, y: metrics.thumbOffset)
                        .onHover { hovering = $0 }
                        .gesture(DragGesture(minimumDistance: 1).onChanged { value in
                            if dragStart == nil { dragStart = metrics.offset }
                            position.scrollTo(y: metrics.offset(start: dragStart ?? metrics.offset, translation: value.translation.height))
                        }.onEnded { _ in dragStart = nil })
                        .animation(.easeOut(duration: 0.18), value: overContent || hovering || scrolling || dragStart != nil)
                        .accessibilityHidden(true)
                }
            }
            .onChange(of: metrics.scrollable) {
                if !metrics.scrollable { dragStart = nil; hovering = false; scrolling = false }
            }
    }
}

extension View {
    func thinScrollBar() -> some View { modifier(ThinScrollBar()) }
}

// Keep compact content at its own height; long task/device/message lists scroll together.
struct CompactScrollView<Content: View>: View {
    var maximumHeight: CGFloat = 330
    @ViewBuilder var content: () -> Content
    @State private var contentHeight: CGFloat = 82
    var body: some View {
        ScrollView {
            content().frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }.frame(height: min(maximumHeight, max(1, contentHeight)))
            .scrollBounceBehavior(.basedOnSize)
            .thinScrollBar()
    }
}
