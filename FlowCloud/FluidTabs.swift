import SwiftUI

struct FluidTabs: View {
    @Binding var selection: PanelSection
    var compact=false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var dragOffset:CGFloat?
    private let items: [(PanelSection, String, String)] = [(.notifications,"通知","bell"),(.shelf,"暂存","tray"),(.favorites,"收藏","bookmark"),(.aesthetics,"审美","photo"),(.conversion,"转换","arrow.triangle.2.circlepath")]
    private var index:Int {items.firstIndex(where:{$0.0==selection}) ?? 0}
    private var spring:Animation {.spring(response:0.38,dampingFraction:0.84)}
    var body: some View {
        GeometryReader {geometry in
            let inset:CGFloat=4
            let slot=(geometry.size.width-2*inset)/CGFloat(items.count)
            let height:CGFloat=compact ? 32:36
            let indicator=RoundedRectangle(cornerRadius:height/2,style:.continuous)
            let track=RoundedRectangle(cornerRadius:compact ? PanelGeometry.cardRadius:22,style:.continuous)
            ZStack(alignment:.leading) {
                indicator.fill(Color.primary.opacity(0.07))
                    .glassEffect(.regular.interactive(),in:indicator)
                    .frame(width:slot,height:height)
                    .scaleEffect(x:reduce || dragOffset==nil ? 1:1.08,y:reduce || dragOffset==nil ? 1:0.92)
                    .offset(x:inset+(dragOffset ?? CGFloat(index)*slot)).allowsHitTesting(false)
                HStack(spacing:0) {
                    ForEach(items.indices,id:\.self) {index in
                        Button {selection=items[index].0} label: {
                            HStack(spacing:4) {
                                if compact || geometry.size.width>=360 {Image(systemName:items[index].2).font(PanelIcon.action)}
                                if !compact {Text(items[index].1)}
                            }.font(.system(size:12,weight:selection==items[index].0 ? .semibold:.medium))
                                .foregroundStyle(Color.primary.opacity(selection==items[index].0 ? 1:0.5))
                                .frame(width:slot,height:height+2*inset).contentShape(Rectangle())
                        }.buttonStyle(QuietButton()).help(items[index].1).accessibilityLabel(items[index].1)
                            .accessibilityAddTraits(selection==items[index].0 ? .isSelected:[])
                    }
                }.padding(.horizontal,inset)
            }
            .frame(width:geometry.size.width,height:compact ? 40:44)
            .background(Color.primary.opacity(0.035),in:track).glassEffect(.clear,in:track)
            .simultaneousGesture(DragGesture(minimumDistance:4).onChanged {value in
                dragOffset=min(slot*CGFloat(items.count-1),max(0,CGFloat(index)*slot+value.translation.width))
            }.onEnded {_ in
                let target=Int(((dragOffset ?? CGFloat(index)*slot)/slot).rounded())
                selection=items[target].0
                withAnimation(reduce ? nil:spring){dragOffset=nil}
            })
            .animation(reduce ? nil:spring,value:selection)
        }.frame(height:compact ? 40:44)
    }
}
