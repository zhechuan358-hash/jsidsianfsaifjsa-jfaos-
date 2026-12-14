import SwiftUI

extension Color {
    static let cloudAccent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.white
            : NSColor(white:0.16,alpha:1)
    })
}

struct TextAction: ViewModifier {
    var pressed: Bool
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    func body(content: Content) -> some View {
        content
            .brightness(hovering ? 0.08 : 0)
            .opacity(pressed ? 0.62 : (hovering ? 1 : 0.86))
            .scaleEffect(pressed && !reduce ? 0.96 : 1)
            .onHover { hovering = $0 }
            .animation(reduce ? nil : .spring(response: 0.28, dampingFraction: 0.62), value: pressed)
            .animation(.easeOut(duration: 0.14), value: hovering)
    }
}
