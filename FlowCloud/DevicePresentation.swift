import SwiftUI

struct DeviceEvent: Identifiable {
    let id = UUID()
    let device: ConnectedDevice
    let connected: Bool
    var started: Date
    var preview = false
}

final class DevicePresentation: ObservableObject {
    @Published private(set) var current: DeviceEvent?
    private var pending: [DeviceEvent] = []
    static let height: CGFloat = 96
    func enqueue(_ device: ConnectedDevice, connected: Bool, preview: Bool = false) {
        pending.removeAll { $0.device.id == device.id }
        pending.append(DeviceEvent(device: device, connected: connected, started: Date(), preview: preview))
        if pending.count > 6 { pending.removeFirst() }
    }
    func update(now: Date = Date(), available: Bool) {
        if let current, now.timeIntervalSince(current.started) >= 3 { self.current = nil }
        guard available, current == nil, !pending.isEmpty else { return }
        var event = pending.removeFirst()
        event.started = now
        current = event
    }
}

struct DeviceConnectionFrame {
    var glyph:CGFloat=0
    var title:CGFloat=0
    var detail:CGFloat=0
    var ring:CGFloat=0
    var seal:CGFloat=0
    static let settled=Self(glyph:1,title:1,detail:1,ring:1,seal:1)
}

// Native keyframes preserve the current value and velocity when interrupted.
struct DeviceConnectionKeyframes:Keyframes {
    let visible:Bool
    let start:DeviceConnectionFrame
    @KeyframesBuilder<DeviceConnectionFrame>
    var body:some Keyframes<DeviceConnectionFrame> {
        KeyframeTrack(\.glyph) {
            if visible {
                SpringKeyframe(1,duration:0.42,spring:Spring(duration:0.42,bounce:0.06))
                CubicKeyframe(1,duration:0.08)
            }
            else {CubicKeyframe(0,duration:0.22)}
        }
        KeyframeTrack(\.title) {
            if visible && start.title<0.01 {
                LinearKeyframe(start.title,duration:0.06)
                CubicKeyframe(1,duration:0.32)
            } else if visible {
                CubicKeyframe(1,duration:0.32)
            } else {CubicKeyframe(0,duration:0.18)}
        }
        KeyframeTrack(\.detail) {
            if visible && start.detail<0.01 {
                LinearKeyframe(start.detail,duration:0.12)
                CubicKeyframe(1,duration:0.32)
            } else if visible {
                CubicKeyframe(1,duration:0.32)
            } else {CubicKeyframe(0,duration:0.16)}
        }
        KeyframeTrack(\.ring) {
            if visible && start.ring<0.01 {
                LinearKeyframe(start.ring,duration:0.10)
                CubicKeyframe(1,duration:0.42)
            } else if visible {
                CubicKeyframe(1,duration:0.42)
            } else {CubicKeyframe(0,duration:0.20)}
        }
        KeyframeTrack(\.seal) {
            if visible && start.seal<0.01 {
                LinearKeyframe(start.seal,duration:0.28)
                SpringKeyframe(1,duration:0.28,spring:Spring(duration:0.28,bounce:0.04))
                CubicKeyframe(1,duration:0.06)
            } else if visible {
                SpringKeyframe(1,duration:0.28,spring:Spring(duration:0.28,bounce:0.04))
                CubicKeyframe(1,duration:0.06)
            } else {CubicKeyframe(0,duration:0.14)}
        }
    }
}

struct DeviceConnectionContents:View {
    let event:DeviceEvent
    let motion:DeviceConnectionFrame
    private var accent:Color {event.connected ? Color.green:Color.secondary}
    private var stateLabel:String {
        if event.preview {return event.connected ? "连接动效预览":"断开动效预览"}
        return event.connected ? "已连接":"已断开"
    }
    private var showsBattery:Bool {event.connected && !event.preview && !event.device.battery.parts.isEmpty}
    var body:some View {
        HStack(spacing:12) {
            Image(systemName:event.device.symbol)
                .symbolRenderingMode(.hierarchical)
                .font(.system(size:34,weight:.regular))
                .foregroundStyle(event.connected ? Color.primary:Color.secondary)
                .frame(width:52,height:52)
                .background {Circle().fill(Color.primary.opacity(0.045)).blur(radius:6).scaleEffect(motion.glyph)}
                .scaleEffect(0.90+0.10*motion.glyph)
                .offset(y:5*(1-motion.glyph))
                .opacity(min(1,max(0,motion.glyph)))
            VStack(alignment:.leading,spacing:4) {
                Text(event.device.name).font(.system(size:14,weight:.semibold)).lineLimit(1)
                    .opacity(motion.title).offset(y:5*(1-motion.title))
                VStack(alignment:.leading,spacing:4) {
                    Text(stateLabel).font(.system(size:11,weight:.medium)).foregroundStyle(.secondary).lineLimit(1)
                    if showsBattery {Text(event.device.batteryLabel).font(.system(size:10)).foregroundStyle(.secondary).lineLimit(1)}
                }.opacity(motion.detail).offset(y:4*(1-motion.detail))
            }.frame(maxWidth:.infinity,minHeight:52,alignment:.leading)
            ZStack {
                Circle().fill(accent.opacity(0.10*motion.seal))
                Circle().trim(from:0,to:min(1,max(0,motion.ring)))
                    .stroke(accent.opacity(0.72),style:StrokeStyle(lineWidth:1.3,lineCap:.round))
                    .rotationEffect(.degrees(-90))
                Image(systemName:event.connected ? "checkmark":"minus")
                    .font(.system(size:12,weight:.semibold)).foregroundStyle(accent)
                    .scaleEffect(0.78+0.22*motion.seal).opacity(min(1,max(0,motion.seal)))
            }.frame(width:28,height:28).opacity(min(1,max(0,motion.ring*3)))
        }.padding(.horizontal,20).frame(maxWidth:.infinity).frame(height:DevicePresentation.height)
            .accessibilityElement(children:.ignore)
            .accessibilityLabel(([event.device.name,stateLabel]+(showsBattery ? [event.device.batteryLabel]:[])).joined(separator:"，"))
    }
}

struct DeviceConnectionView:View {
    let event:DeviceEvent
    var visible=true
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var appeared=false
    var body:some View {
        if reduce {
            DeviceConnectionContents(event:event,motion:.settled).opacity(visible ? 1:0)
        } else {
            KeyframeAnimator(initialValue:DeviceConnectionFrame(),trigger:appeared && visible) {frame in
                DeviceConnectionContents(event:event,motion:frame)
            } keyframes: {frame in
                DeviceConnectionKeyframes(visible:appeared && visible,start:frame)
            }.onAppear {appeared=true}
        }
    }
}

private struct DevicePopupButtonStyle:ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var hovering=false
    func makeBody(configuration:Configuration)->some View {
        configuration.label
            .brightness(hovering ? 0.04:0)
            .opacity(configuration.isPressed ? 0.78:1)
            .scaleEffect(configuration.isPressed && !reduce ? 0.985:1)
            .animation(reduce ? nil:.spring(response:0.26,dampingFraction:0.9),value:configuration.isPressed)
            .animation(.easeOut(duration:0.16),value:hovering)
            .onHover {hovering=$0}
    }
}

struct DeviceConnectionPopup:View {
    let event:DeviceEvent?
    let visible:Bool
    var obscured=false
    let open:(DeviceEvent)->Void
    @State private var retained:DeviceEvent?
    var body:some View {
        ZStack {
            if let item=event ?? retained {
                Button {open(item)} label:{DeviceConnectionView(event:item,visible:visible).id(item.id)}
                    .buttonStyle(DevicePopupButtonStyle()).accessibilityHint("打开蓝牙设置")
            }
        }.opacity(obscured ? 0:1).animation(nil,value:obscured)
            .allowsHitTesting(visible).accessibilityHidden(!visible)
            // Keep one outgoing event alive until its contents and shell have closed.
            .onChange(of:event?.id,initial:true){_,_ in if let event {retained=event}}
    }
}
