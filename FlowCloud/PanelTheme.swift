import SwiftUI

enum PanelGeometry {
    static let outerRadius:CGFloat=32
    static let inset:CGFloat=12
    static let cardRadius=outerRadius-inset
    static let imageRadius=cardRadius-inset
}

enum RowTypography {
    static let title=Font.system(size:13,weight:.semibold)
    static let status=Font.system(size:11,weight:.medium)
    static let caption=Font.system(size:11)
    static let detail=Font.system(size:10)
    static let metric=Font.system(size:11,weight:.medium)
}

enum PanelTone {
    static let body=Color.primary.opacity(0.72)
    static let detail=Color.primary.opacity(0.55)
}

enum PanelIcon {
    static let action=Font.system(size:14,weight:.regular)
    static let chevron=Font.system(size:10,weight:.regular)
    static let empty=Font.system(size:24,weight:.regular)
}

struct RemovalGlyph:View {
    var width:CGFloat=24
    var height:CGFloat=28
    @State private var hovering=false
    var body:some View {
        Image(systemName:"trash").font(PanelIcon.action).foregroundStyle(hovering ? Color.red:Color.secondary)
            .frame(width:width,height:height).contentShape(Rectangle()).onHover {hovering=$0}
    }
}

struct PanelCardSurface:ViewModifier {
    var selected=false
    var pressed=false
    var radius=PanelGeometry.cardRadius
    @State private var hovering=false
    @Environment(\.accessibilityReduceMotion) private var reduce
    func body(content:Content)->some View {
        let shape=RoundedRectangle(cornerRadius:radius,style:.continuous)
        content.background(Color.primary.opacity(pressed ? 0.12:selected ? 0.09:hovering ? 0.075:0.045),in:shape)
            .overlay {shape.strokeBorder(Color.primary.opacity(pressed ? 0.24:selected ? 0.18:hovering ? 0.12:0.055),lineWidth:0.75).allowsHitTesting(false)}
            .onHover {hovering=$0}
            .animation(reduce ? nil:.easeOut(duration:0.12),value:hovering)
            .animation(reduce ? nil:.easeOut(duration:0.1),value:pressed)
    }
}

struct PanelCardButtonStyle:ButtonStyle {
    var selected=false
    var radius=PanelGeometry.cardRadius
    func makeBody(configuration:Configuration)->some View {
        configuration.label.modifier(PanelCardSurface(selected:selected,pressed:configuration.isPressed,radius:radius))
            .opacity(configuration.isPressed ? 0.82:1)
    }
}

struct PanelEmptyState:View {
    let title:String
    var symbol:String?
    var height:CGFloat=92
    var body:some View {
        VStack(spacing:8) {
            if let symbol {Image(systemName:symbol).font(PanelIcon.empty).foregroundStyle(PanelTone.detail)}
            Text(title).font(.system(size:12,weight:.medium)).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity).frame(height:height)
    }
}

extension Color {
    static let cloudAccent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.white
            : NSColor(white:0.16,alpha:1)
    })
}

struct RemovalButton:View {
    var title="移除"
    let help:String
    let action:()->Void
    @State private var hovering=false
    var body:some View {
        Button(action:action) {
            Label(title,systemImage:"trash").font(RowTypography.caption)
                .foregroundStyle(hovering ? Color.red:Color.secondary)
                .frame(minWidth:44,minHeight:28).contentShape(Rectangle())
        }.buttonStyle(QuietButton()).onHover {hovering=$0}.help(help).accessibilityLabel(help)
    }
}

struct TextAction: ViewModifier {
    var pressed: Bool
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduce
    func body(content: Content) -> some View {
        content
            .brightness(hovering ? (scheme == .dark ? 0.08:-0.06):0)
            .opacity(pressed ? 0.55:1)
            .onHover { hovering = $0 }
            .animation(reduce ? nil:.easeOut(duration:0.1), value: pressed)
            .animation(.easeOut(duration: 0.14), value: hovering)
    }
}
