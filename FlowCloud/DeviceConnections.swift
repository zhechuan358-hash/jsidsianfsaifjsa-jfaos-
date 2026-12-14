import SwiftUI
import IOBluetooth

struct ConnectedDevice: Identifiable, Equatable {
    let id: String
    let name: String
    let symbol: String
    static func symbol(name: String, major: UInt32, minor: UInt32) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods") { return "airpodspro" }
        if lower.contains("mouse") || lower.contains("鼠标") || lower.hasPrefix("logi m") || lower.contains("mx master") || lower.contains("mx anywhere") { return "computermouse.fill" }
        if lower.contains("keyboard") || lower.contains("键盘") || lower.contains("mx keys") { return "keyboard.fill" }
        if lower.contains("headphone") || lower.contains("耳机") || lower.contains("headset") { return "headphones" }
        if major == 2 || lower.contains("iphone") { return "iphone" }
        if major == 4 { return [1, 2, 6].contains(minor) ? "headphones" : "hifispeaker.fill" }
        if major == 5 {
            if minor & 0x20 != 0 { return "computermouse.fill" }
            if minor & 0x10 != 0 { return "keyboard.fill" }
            return "gamecontroller.fill"
        }
        if major == 1 { return "laptopcomputer" }
        return "antenna.radiowaves.left.and.right"
    }
}

struct DeviceChanges {
    private var previous: [String: ConnectedDevice]?
    mutating func receive(_ devices: [ConnectedDevice]) -> [(ConnectedDevice, Bool)] {
        let next = Dictionary(devices.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        defer { previous = next }
        // Initial inventory is a baseline, not a burst of new connections.
        guard let previous else { return [] }
        let added = next.values.filter { previous[$0.id] == nil }.map { ($0, true) }
        let removed = previous.values.filter { next[$0.id] == nil }.map { ($0, false) }
        return (added + removed).sorted { $0.0.id < $1.0.id }
    }
}

final class DeviceWatcher: ObservableObject {
    @Published private(set) var connected: [ConnectedDevice] = []
    var onChange: ((ConnectedDevice, Bool) -> Void)?
    private var changes = DeviceChanges()
    private var reading = false
    private let queue = DispatchQueue(label: "local.flowcloud.devices", qos: .utility)
    func refresh() {
        guard !reading else { return }
        reading = true
        queue.async {
            // Only inspect known devices. Do not discover, pair or connect devices.
            let inventory = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice])?.filter { $0.isConnected() }.map { device in
                ConnectedDevice(id: device.addressString, name: device.name ?? "蓝牙设备",
                                symbol: ConnectedDevice.symbol(name: device.name ?? "", major: UInt32(device.deviceClassMajor), minor: UInt32(device.deviceClassMinor)))
            }
            DispatchQueue.main.async {
                self.reading = false
                guard let inventory else { return }
                let events = self.changes.receive(inventory)
                let sorted = inventory.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                if self.connected != sorted { self.connected = sorted }
                for (device, connected) in events { self.onChange?(device, connected) }
            }
        }
    }
}

struct DeviceBadge: View {
    let device: ConnectedDevice
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var arrived = false
    var body: some View {
        Button {
            if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") { NSWorkspace.shared.open(url) }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: device.symbol).font(.system(size: 17)).foregroundStyle(Color.cloudAccent).frame(width:28)
                    .symbolEffect(.bounce, value: arrived && !reduce)
                Text(device.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Spacer(minLength:8)
                Circle().fill(Color.cloudAccent).frame(width:4,height:4)
                Text("已连接").font(.system(size: 11)).foregroundStyle(Color.primary.opacity(0.5))
            }.padding(.horizontal, 10).frame(height: 42).frame(maxWidth:.infinity,alignment:.leading)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain)
            .scaleEffect(reduce || arrived ? 1 : 0.82, anchor: .bottom)
            .offset(y: reduce || arrived ? 0 : 10)
            .onAppear { withAnimation(reduce ? nil : .spring(response: 0.48, dampingFraction: 0.62)) { arrived = true } }
            .help("打开蓝牙设置")
    }
}
