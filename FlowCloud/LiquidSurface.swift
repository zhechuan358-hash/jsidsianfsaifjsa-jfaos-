import SwiftUI

struct JoinedSurface: Shape {
    var neckWidth: CGFloat
    var animatableData: CGFloat { get { neckWidth } set { neckWidth = newValue } }
    func path(in rect: CGRect) -> Path {
        let w=rect.width, h=rect.height, neck=min(w,max(0,neckWidth)), left=(w-neck)/2, right=(w+neck)/2
        let shoulder=min(30,h*0.32), radius=min(25,h*0.3)
        var p=Path()
        p.move(to:CGPoint(x:left,y:0))
        p.addLine(to:CGPoint(x:right,y:0))
        p.addCurve(to:CGPoint(x:w,y:shoulder),control1:CGPoint(x:right,y:shoulder*0.8),control2:CGPoint(x:w,y:shoulder*0.12))
        p.addLine(to:CGPoint(x:w,y:h-radius))
        p.addQuadCurve(to:CGPoint(x:w-radius,y:h),control:CGPoint(x:w,y:h))
        p.addLine(to:CGPoint(x:radius,y:h))
        p.addQuadCurve(to:CGPoint(x:0,y:h-radius),control:CGPoint(x:0,y:h))
        p.addLine(to:CGPoint(x:0,y:shoulder))
        p.addCurve(to:CGPoint(x:left,y:0),control1:CGPoint(x:0,y:shoulder*0.12),control2:CGPoint(x:left,y:shoulder*0.8))
        p.closeSubpath()
        return p
    }
}

struct LiquidSurface: ViewModifier {
    var neckWidth: CGFloat
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let shape=RoundedRectangle(cornerRadius:25,style:.continuous)
        content
            .background(shape.fill(scheme == .dark ? Color.black : Color(white: 0.97)))
            .clipShape(shape)
            .shadow(color: .black.opacity(0.24), radius: 14, y: 6)
    }
}
