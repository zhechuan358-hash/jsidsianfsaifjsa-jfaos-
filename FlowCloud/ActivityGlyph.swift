import SwiftUI

// A small continuous orbit marks real work; it never implies a percentage.
struct ActivityGlyph: View {
    var size: CGFloat = 22
    var active = true
    var tint:Color = .primary
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduce || !active)) { timeline in
            Canvas { context, canvas in
                let phase = reduce || !active ? 0 : timeline.date.timeIntervalSinceReferenceDate * 2.6
                let center = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
                for index in 0..<3 {
                    let angle = phase + Double(index) * .pi * 2 / 3
                    let radius = size * (0.27 + 0.04 * sin(phase * 2))
                    let side = size * (0.18 + 0.025 * cos(angle))
                    let rect = CGRect(x: center.x + cos(angle) * radius - side / 2,
                                      y: center.y + sin(angle) * radius - side / 2,
                                      width: side, height: side)
                    context.fill(Path(roundedRect: rect, cornerRadius: side * 0.35), with: .color(active ? tint.opacity(0.55 + Double(index) * 0.2) : .gray))
                }
                context.fill(Path(ellipseIn: CGRect(x: center.x - size * 0.075, y: center.y - size * 0.075, width: size * 0.15, height: size * 0.15)), with: .color(active ? tint : .gray))
            }
        }.frame(width: size, height: size).allowsHitTesting(false).accessibilityHidden(true)
    }
}
