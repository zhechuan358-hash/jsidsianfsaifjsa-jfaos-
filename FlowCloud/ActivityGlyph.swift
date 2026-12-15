import SwiftUI

enum TaskIconLayout {
    static func center(_ index:Int,count:Int)->CGFloat {22 + CGFloat(index)*11 - CGFloat(min(3,count)-1)*5.5}
    static func index(point:CGPoint,bar:CGFloat,count:Int)->Int? {
        guard count>0,point.x>=6,point.x<50,abs(point.y-bar/2)<=12 else {return nil}
        let local=point.x-6
        // The frontmost icon owns the overlap that it visibly covers.
        return (0..<min(3,count)).reversed().first {abs(local-center($0,count:count))<=11}
    }
}

struct TaskIconStack:View {
    let tasks:[AutomaticTask]
    let applications:[String]
    private func icon(_ id:String,count:Int,active:Bool)->some View {
        let base=SourceIcon(source:Source(.application(id)),size:22)
            .clipShape(RoundedRectangle(cornerRadius:5,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:5,style:.continuous).stroke(.black,lineWidth:1.5))
        return base.overlay(alignment:.bottomTrailing) {
            if count>1 {Text("\(count)").font(.system(size:7,weight:.semibold)).foregroundStyle(.white).frame(minWidth:10,minHeight:10).background(.black,in:Circle()).offset(x:3,y:2)}
        }.opacity(active ? 1:0.6)
    }
    var body:some View {
        ZStack {
            ForEach(Array(applications.prefix(3).enumerated()),id:\.element) {index,id in
                let items=tasks.filter{$0.bundleIdentifier==id}
                let active=items.contains{$0.status == .active}
                let name=items.first?.client ?? id
                icon(id,count:items.count,active:active)
                    .offset(x:TaskIconLayout.center(index,count:applications.count)-22)
                    .zIndex(Double(index))
                    .help(name+" · \(items.count) 项 · "+(active ? "进行中":"待处理"))
                    .accessibilityLabel(name+"，\(items.count) 项任务，"+(active ? "进行中":"待处理"))
            }
        }.frame(width:44,height:28)
    }
}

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

// The moving highlight shows ongoing work, not estimated completion.
struct ActivityTrack: View {
    var steps=[AutomaticTaskStatus]()
    var active=true
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body:some View {
        TimelineView(.animation(minimumInterval:1.0/24,paused:reduce || !active)) {timeline in
            Canvas {context,size in
                let count=max(1,steps.count),gap:CGFloat=4
                let width=max(0,(size.width-gap*CGFloat(count-1))/CGFloat(count))
                let phase=timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:1.4)/1.4
                for index in 0..<count {
                    let rect=CGRect(x:CGFloat(index)*(width+gap),y:0,width:width,height:size.height)
                    let shape=Path(roundedRect:rect,cornerRadius:size.height/2)
                    let completed = !steps.isEmpty && steps[index] == .completed
                    let running=active && (steps.isEmpty || steps[index] == .active)
                    context.fill(shape,with:.color(Color.cloudAccent.opacity(completed ? 1:running ? 0.28:0.10)))
                    if running && !reduce {
                        var highlight=context
                        highlight.clip(to:shape)
                        let length=max(12,width*0.4),x=rect.minX+CGFloat(phase)*(width+length)-length
                        let light=CGRect(x:x,y:0,width:length,height:size.height)
                        highlight.fill(Path(roundedRect:light,cornerRadius:size.height/2),with:.linearGradient(
                            Gradient(colors:[Color.cloudAccent.opacity(0),Color.cloudAccent,Color.cloudAccent.opacity(0)]),
                            startPoint:CGPoint(x:x,y:0),endPoint:CGPoint(x:x+length,y:0)))
                    }
                }
            }
        }.frame(height:6).allowsHitTesting(false)
            .accessibilityLabel(steps.isEmpty ? "进行中，客户端未提供进度":"已完成 \(steps.filter{$0 == .completed}.count) 步，共 \(steps.count) 步")
    }
}

struct ActivityOrbit:View {
    var size:CGFloat=18
    var active=true
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body:some View {
        TimelineView(.animation(minimumInterval:1.0/24,paused:reduce || !active)) {timeline in
            Circle().stroke(.white.opacity(0.2),lineWidth:1)
                .overlay {
                    Circle().trim(from:0,to:active ? 0.3:1)
                        .stroke(.white.opacity(active ? 0.95:0.4),style:StrokeStyle(lineWidth:1.2,lineCap:.round))
                        .rotationEffect(.degrees(reduce || !active ? -90:timeline.date.timeIntervalSinceReferenceDate*150))
                }
        }.frame(width:size,height:size).allowsHitTesting(false).accessibilityHidden(true)
    }
}

// Receipt stays at the same anchor, including while the panel is expanded.
struct EventPulse:View {
    let started:Date
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body:some View {
        TimelineView(.animation(minimumInterval:1.0/24,paused:reduce)) {timeline in
            Canvas {context,size in
                let age=max(0,timeline.date.timeIntervalSince(started))
                guard age<3 else {return}
                let phase=reduce ? 0.4:age.truncatingRemainder(dividingBy:1)/1
                let radius=8+phase*8
                let rect=CGRect(x:size.width/2-radius,y:size.height/2-radius,width:radius*2,height:radius*2)
                context.stroke(Path(ellipseIn:rect),with:.color(.white.opacity((1-phase)*0.8)),lineWidth:1.5)
            }
        }.frame(width:34,height:34).allowsHitTesting(false).accessibilityHidden(true)
    }
}
