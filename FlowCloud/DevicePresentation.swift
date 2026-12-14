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
    static let height: CGFloat = 196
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

struct DeviceMotion {
    let age: Double
    let connected: Bool
    private func ease(_ start: Double, _ duration: Double) -> Double {
        let t = min(1, max(0, (age - start) / duration))
        return t * t * (3 - 2 * t)
    }
    var arrival: Double {
        let t = min(1, max(0, age / 0.65))
        return t == 1 ? 1 : 1 - exp(-7 * t) * cos(9 * t)
    }
    var lid: Double { connected ? ease(0.2, 0.65) : 1 - ease(0.35, 0.7) }
    var buds: Double { connected ? ease(0.55, 0.75) : 1 - ease(0.15, 0.65) }
    var status: Double { ease(0.95, 0.35) }
}

private struct Earbud: View {
    var left: Bool
    private var shell: LinearGradient {
        LinearGradient(colors: [.white, Color(white: 0.88), Color(white: 0.66)], startPoint: left ? .topLeading : .topTrailing, endPoint: left ? .bottomTrailing : .bottomLeading)
    }
    var body: some View {
        ZStack {
            Capsule().fill(shell).frame(width: 8, height: 35).offset(x: left ? 4 : -4, y: 13)
            Ellipse().fill(shell).frame(width: 23, height: 19)
            Capsule().fill(.black.opacity(0.8)).frame(width: 4, height: 8).offset(x: left ? -7 : 7, y: 1)
            Capsule().fill(.white.opacity(0.8)).frame(width: 2, height: 23).offset(x: left ? 3 : -5, y: 15)
            Circle().fill(Color(white: 0.42)).frame(width: 2, height: 2).offset(x: left ? 5 : -5, y: 28)
        }.frame(width: 30, height: 56).shadow(color: .black.opacity(0.3), radius: 3, y: 2)
    }
}

struct DeviceConnectionView: View {
    let event: DeviceEvent
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var earbuds: Bool { event.device.symbol == "airpodspro" }
    private func caseView(_ motion: DeviceMotion) -> some View {
        ZStack {
            Ellipse().fill(.white.opacity(0.1)).frame(width: 106, height: 12).blur(radius: 8).offset(y: 51)
            Capsule().fill(Color(white: 0.35)).frame(width: 90, height: 8).offset(y: 5)
            RoundedRectangle(cornerRadius: 17).fill(LinearGradient(colors: [.white, Color(white: 0.75)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(0.65), lineWidth: 0.5))
                .frame(width: 98, height: 28)
                .rotation3DEffect(.degrees(-118 * motion.lid), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.5)
                .offset(y: -7)
            ForEach(0..<2) { side in
                Earbud(left: side == 0)
                    .rotationEffect(.degrees((side == 0 ? -1 : 1) * (5 + 9 * sin(motion.buds * .pi))))
                    .offset(x: (side == 0 ? -1 : 1) * (19 + 8 * motion.buds), y: 16 - 62 * motion.buds)
                    .opacity(motion.buds)
            }
            RoundedRectangle(cornerRadius: 20).fill(LinearGradient(colors: [.white, Color(white: 0.92), Color(white: 0.7)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(alignment: .top) { Capsule().fill(.black.opacity(0.13)).frame(height: 1).padding(.horizontal, 8).padding(.top, 3) }
                .overlay { Circle().fill(event.connected ? Color.white : .gray).frame(width: 3, height: 3).offset(y: -3).opacity(motion.status) }
                .frame(width: 98, height: 52).offset(y: 29)
        }.scaleEffect(0.72 + 0.28 * motion.arrival).offset(y: 14 * (1 - motion.arrival))
    }
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduce)) { timeline in
            let motion = DeviceMotion(age: reduce ? 2 : timeline.date.timeIntervalSince(event.started), connected: event.connected)
            VStack(spacing: 8) {
                Group {
                    if earbuds { caseView(motion) }
                    else {
                        Image(systemName: event.device.symbol).font(.system(size: 54, weight: .light)).foregroundStyle(.primary)
                            .rotation3DEffect(.degrees(60 * (1 - motion.arrival)), axis: (x: 0, y: 1, z: 0))
                            .scaleEffect(0.7 + 0.3 * motion.arrival).offset(y: 10 * (1 - motion.arrival))
                    }
                }.frame(height: 104).allowsHitTesting(false)
                VStack(spacing: 4) {
                    Text(event.device.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 5) {
                        Circle().fill(event.connected ? Color.primary : .gray).frame(width: 4, height: 4)
                        Text(event.preview ? "动效预览" : (event.connected ? "已连接" : "已断开"))
                    }.font(.system(size: 11)).foregroundStyle(Color.primary.opacity(0.55))
                }.opacity(motion.status).offset(y: 5 * (1 - motion.status))
            }.padding(.horizontal, 20).padding(.top, 26).padding(.bottom, 17)
                .frame(maxWidth: .infinity).frame(height: DevicePresentation.height)
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel(event.device.name + (event.preview ? "，动效预览" : (event.connected ? "，已连接" : "，已断开")))
    }
}
