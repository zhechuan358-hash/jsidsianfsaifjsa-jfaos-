import SwiftUI

struct LiquidSurface: ViewModifier {
    private let shape = RoundedRectangle(cornerRadius: 25, style: .continuous)
    func body(content: Content) -> some View {
        content
            .background(shape.fill(.black))
            .clipShape(shape)
            .shadow(color: .black.opacity(0.24), radius: 14, y: 6)
    }
}
