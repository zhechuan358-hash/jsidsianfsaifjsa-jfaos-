import SwiftUI

struct FluidTabs: View {
    @Binding var selection: PanelSection
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var dragOffset: CGFloat?
    @State private var hover = false
    private let slot: CGFloat = 70
    private let items: [(PanelSection, String, String)] = [(.notifications,"通知","bell"),(.shelf,"暂存","tray"),(.favorites,"收藏","bookmark"),(.conversion,"转换","arrow.triangle.2.circlepath")]
    private var index: Int { items.firstIndex(where: { $0.0 == selection }) ?? 0 }
    private var spring: Animation { .spring(response: 0.42, dampingFraction: 0.62) }
    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.07))
                .glassEffect(.regular.interactive(), in: .capsule)
                .overlay(Capsule().strokeBorder(.white.opacity(hover ? 0.28 : 0.14), lineWidth: 0.6))
                .frame(width: slot, height: 36)
                .scaleEffect(x: reduce || dragOffset == nil ? 1 : 1.08, y: reduce || dragOffset == nil ? 1 : 0.92)
                .offset(x: 4 + (dragOffset ?? CGFloat(index) * slot))
                .allowsHitTesting(false)
            HStack(spacing: 0) {
                ForEach(items.indices, id: \.self) { index in
                    Button {
                        withAnimation(reduce ? nil : spring) { selection = items[index].0 }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: items[index].2).foregroundStyle(selection == items[index].0 ? Color.mint : .white.opacity(0.55))
                            Text(items[index].1)
                        }.font(.system(size: 13, weight: selection == items[index].0 ? .semibold : .medium))
                            .foregroundStyle(selection == items[index].0 ? .white : .white.opacity(0.55))
                            .frame(width: slot, height: 36).contentShape(Capsule())
                    }.buttonStyle(QuietButton()).accessibilityAddTraits(selection == items[index].0 ? .isSelected : [])
                }
            }.padding(4)
        }.frame(width: slot * CGFloat(items.count) + 8, height: 44)
            .background(.white.opacity(0.035), in: Capsule())
            .glassEffect(.clear, in: .capsule)
            .onHover { hover = $0 }
            .simultaneousGesture(DragGesture(minimumDistance: 4).onChanged { value in
                dragOffset = min(slot * CGFloat(items.count - 1), max(0, CGFloat(index) * slot + value.translation.width))
            }.onEnded { _ in
                let target = Int(((dragOffset ?? CGFloat(index) * slot) / slot).rounded())
                withAnimation(reduce ? nil : spring) { selection = items[target].0; dragOffset = nil }
            })
            .animation(reduce ? nil : spring, value: selection)
    }
}
