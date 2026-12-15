import SwiftUI
import IOBluetooth
import IOKit

struct DeviceBattery:Equatable {
    var parts=[String:Int]()
    var label:String {parts.isEmpty ? "电量未提供":parts.sorted{$0.key<$1.key}.map{($0.key.isEmpty ? "":$0.key+" ")+"\($0.value)%"}.joined(separator:" · ")}
    static func address(_ value:String)->String {value.lowercased().filter{"0123456789abcdef".contains($0)}}
    static func parse(_ object:Any)->[String:DeviceBattery] {
        var result=[String:DeviceBattery]()
        func visit(_ value:Any) {
            if let dict=value as? [String:Any] {
                if let raw=dict["device_address"] as? String,address(raw).count==12 {
                    var battery=DeviceBattery()
                    for (key,label) in [("device_batteryLevelMain",""),("device_batteryLevelLeft","左"),("device_batteryLevelRight","右"),("device_batteryLevelCase","盒")] {
                        if let v=dict[key],let number=Int(String(describing:v).replacingOccurrences(of:"%",with:"").trimmingCharacters(in:.whitespaces)),(0...100).contains(number) {battery.parts[label]=number}
                    }
                    if !battery.parts.isEmpty {result[address(raw)]=battery}
                }
                for child in dict.values {visit(child)}
            } else if let list=value as? [Any] {for child in list {visit(child)}}
        }
        visit(object);return result
    }
    static func systemInventory()->[String:DeviceBattery] {
        var result=[String:DeviceBattery]()
        var iterator:io_iterator_t=0
        if IOServiceGetMatchingServices(kIOMainPortDefault,IOServiceMatching("AppleDeviceManagementHIDEventService"),&iterator)==KERN_SUCCESS {
            defer {IOObjectRelease(iterator)}
            var service=IOIteratorNext(iterator)
            while service != 0 {
                var raw:Unmanaged<CFMutableDictionary>?
                if IORegistryEntryCreateCFProperties(service,&raw,kCFAllocatorDefault,0)==KERN_SUCCESS,let dict=raw?.takeRetainedValue() as? [String:Any],
                   let number=dict["BatteryPercent"] as? Int,(0...100).contains(number) {
                    for key in ["DeviceAddress","BluetoothDeviceAddress","SerialNumber"] {
                        if let id=dict[key] as? String,address(id).count==12 {result[address(id)]=DeviceBattery(parts:["":number]);break}
                    }
                }
                IOObjectRelease(service);service=IOIteratorNext(iterator)
            }
        }
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".json")
        FileManager.default.createFile(atPath:url.path,contents:nil)
        defer {try? FileManager.default.removeItem(at:url)}
        guard let handle=try? FileHandle(forWritingTo:url) else {return result}
        defer {try? handle.close()}
        let process=Process();process.executableURL=URL(fileURLWithPath:"/usr/sbin/system_profiler")
        process.arguments=["SPBluetoothDataType","-json"];process.standardOutput=handle;process.standardError=FileHandle.nullDevice
        guard (try? process.run()) != nil else {return result}
        let deadline=Date().addingTimeInterval(8)
        while process.isRunning && Date()<deadline {Thread.sleep(forTimeInterval:0.05)}
        if process.isRunning {process.terminate()}
        process.waitUntilExit()
        if process.terminationStatus==0,let data=try? Data(contentsOf:url),let json=try? JSONSerialization.jsonObject(with:data) {
            result.merge(parse(json),uniquingKeysWith:{_,new in new})
        }
        return result
    }
}

struct ConnectedDevice: Identifiable, Equatable {
    let id: String
    let name: String
    let symbol: String
    var battery=DeviceBattery()
    var batteryLabel:String {battery.label}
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
    private var batteryCache=[String:DeviceBattery]()
    private var batteryRead=Date.distantPast
    private var batteryReading=false
    private let batteryQueue=DispatchQueue(label:"local.flowcloud.device-battery",qos:.utility)
    private let queue = DispatchQueue(label: "local.flowcloud.devices", qos: .utility)
    func refresh() {
        if !batteryReading && Date().timeIntervalSince(batteryRead)>=30 {
            batteryReading=true
            batteryQueue.async {
                let cache=DeviceBattery.systemInventory()
                DispatchQueue.main.async {
                    self.batteryCache=cache;self.batteryRead=Date();self.batteryReading=false
                    let next=self.connected.map {device -> ConnectedDevice in
                        var value=device;value.battery=cache[DeviceBattery.address(device.id)] ?? DeviceBattery();return value
                    }
                    if self.connected != next {self.connected=next}
                }
            }
        }
        guard !reading else { return }
        reading = true
        let batteries=batteryCache
        queue.async {
            // Only inspect known devices. Do not discover, pair or connect devices.
            let inventory = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice])?.filter { $0.isConnected() }.map { device in
                ConnectedDevice(id: device.addressString, name: device.name ?? "蓝牙设备",
                                symbol: ConnectedDevice.symbol(name: device.name ?? "", major: UInt32(device.deviceClassMajor), minor: UInt32(device.deviceClassMinor)),battery:batteries[DeviceBattery.address(device.addressString)] ?? DeviceBattery())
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
    var body: some View {
        Button {
            if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") { NSWorkspace.shared.open(url) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: device.symbol).font(.system(size:20,weight:.regular)).foregroundStyle(.primary).frame(width:24)
                Text(device.name).font(RowTypography.title).lineLimit(1).truncationMode(.middle)
                Spacer(minLength:8)
                Circle().fill(Color.green).frame(width:4,height:4)
                Text(device.batteryLabel).font(RowTypography.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            }.padding(.horizontal,12).frame(height:42).frame(maxWidth:.infinity,alignment:.leading)
                .contentShape(RoundedRectangle(cornerRadius:PanelGeometry.cardRadius,style:.continuous))
        }.buttonStyle(PanelCardButtonStyle())
            .help(device.name+" · 已连接 · "+device.batteryLabel+"\n打开蓝牙设置")
    }
}
