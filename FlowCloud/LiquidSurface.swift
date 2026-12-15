import SwiftUI

struct LiquidSurface: ViewModifier {
    var neckWidth: CGFloat
    var cornerRadius:CGFloat=PanelGeometry.outerRadius
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let shape=RoundedRectangle(cornerRadius:cornerRadius,style:.continuous)
        content
            .background {
                shape.fill(scheme == .dark ? Color.black.opacity(0.97):Color.white.opacity(0.96))
                    .glassEffect(.clear,in:shape)
                    .overlay(shape.strokeBorder(Color.white.opacity(scheme == .dark ? 0.06:0.5),lineWidth:0.5))
            }
            .clipShape(shape)
            .contentShape(shape)
            .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
    }
}
