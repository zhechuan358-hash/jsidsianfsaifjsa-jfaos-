import SwiftUI

struct DropWell<Content: View>: View {
    var active: Bool
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        content().frame(maxWidth:.infinity)
            .padding(20)
            .background(Color.cloudAccent.opacity(active ? 0.10:0.025),in:RoundedRectangle(cornerRadius:PanelGeometry.cardRadius,style:.continuous))
            .overlay {
                RoundedRectangle(cornerRadius:PanelGeometry.cardRadius,style:.continuous)
                    .strokeBorder(Color.cloudAccent.opacity(active ? 0.65:0.24),style:StrokeStyle(lineWidth:1,dash:active ? []:[4,5]))
                    .allowsHitTesting(false)
            }
            .animation(reduce ? nil:.spring(response:0.34,dampingFraction:0.72),value:active)
    }
}

struct DropArtwork: View {
    var images = false
    var active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        HStack(spacing:20) {
            tile(images ? "photo":"doc.text",rotation:-9)
            Image(systemName:active ? "arrow.down":"arrow.right").font(PanelIcon.action).foregroundStyle(Color.cloudAccent)
                .contentTransition(.symbolEffect(.replace))
            tile(images ? "photo.stack":"doc.badge.gearshape",rotation:7)
        }.scaleEffect(active && !reduce ? 1.06:1)
    }
    private func tile(_ symbol:String,rotation:Double)->some View {
        Image(systemName:symbol).font(PanelIcon.empty).foregroundStyle(Color.cloudAccent)
            .frame(width:48,height:56)
            .background(Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(Color.primary.opacity(0.09),lineWidth:0.6))
            .rotationEffect(.degrees(active ? 0:rotation))
    }
}

enum DropRouting {
    static func destination(_ current:PanelSection,file:Bool,image:Bool=false)->PanelSection {
        if current == .aesthetics || current == .conversion {return current}
        if image {return .aesthetics}
        return file ? .shelf:.favorites
    }
}
