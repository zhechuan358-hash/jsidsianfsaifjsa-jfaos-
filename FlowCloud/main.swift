import SwiftUI
import IOKit.ps

func battery() -> (String, Bool) {
    let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
    for item in IOPSCopyPowerSourcesList(info).takeRetainedValue() as NSArray {
        guard let source = IOPSGetPowerSourceDescription(info, item as CFTypeRef)?.takeUnretainedValue() as? [String: Any],
              source["Type"] as? String == "InternalBattery",
              let level = source["Current Capacity"] as? Int,
              let max = source["Max Capacity"] as? Int, max > 0 else { continue }
        return ("\(100 * level / max)%", source["Power Source State"] as? String == "AC Power")
    }
    return ("—", false)
}

func ticks() -> [UInt32]? {
    var load = host_cpu_load_info()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: load) / 4)
    let result = withUnsafeMutablePointer(to: &load) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
        }
    }
    guard result == KERN_SUCCESS else { return nil }
    let t = load.cpu_ticks
    return [t.0,t.1,t.2,t.3]
}

let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/FlowCloud")
let input = folder.appendingPathComponent("progress")
final class Monitor: ObservableObject {
    @Published var expanded = false
    @Published var power = "—"; @Published var cpu = "—"; @Published var disk = "—"
    @Published var plugged = false
    @Published var title = "系统概览"; @Published var detail = ""; @Published var fraction: Double?
    var previous = ticks(), last = "", task = "", percent = 0
    var deadline: Date?, paused: TimeInterval?, until = Date.distantPast
    var notice = "", counter = 0
    func alert(_ text: String) {
        notice = text
        until = Date().addingTimeInterval(5)
    }
    func refresh() {
        let now = Date()
        let (level, ac) = battery()
        if power != "—" && ac != plugged { alert(ac ? "已接入电源" : "正在使用电池") }
        power = level
        plugged = ac
        if let next = ticks() {
            if let old = previous {
                let delta = zip(next,old).map { Double($0 &- $1) }
                let total = delta.reduce(0,+)
                if total > 0 { cpu = "\(Int((100 - delta[2]*100/total).rounded()))%" }
            }
            previous = next
        }
        if counter % 15 == 0, let bytes = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity {
            disk = "\(bytes / 1000000000) GB"
        }
        counter += 1
        if let raw = try? String(contentsOf: input, encoding: .utf8), raw != last {
            last = raw
            let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator:" ",maxSplits:1)
            if parts.count == 2, let n = Int(parts[0]), (0...100).contains(n) {
                percent = n
                task = String(parts[1].prefix(60))
                if n == 100 { alert(task + " 已完成"); task = "" }
            } else if raw.hasPrefix("clear") { task = "" }
        }
        if let end = deadline, end <= now { deadline = nil; alert("专注完成") }
        fraction = nil
        if until > now { title = notice; detail = "" }
        else if !task.isEmpty {
            title = task; detail = "\(percent)%"; fraction = Double(percent)/100
        } else if let left = paused ?? deadline?.timeIntervalSinceNow {
            let s = Int(ceil(left))
            title = paused == nil ? "专注中" : "已暂停"
            detail = String(format:"%02d:%02d",s/60,s%60)
            fraction = 1-left/1500
        } else { title = plugged ? "电源已连接" : "电池"; detail = power }
    }
    func toggle() {
        if let end = deadline { paused = max(0,end.timeIntervalSinceNow); deadline = nil }
        else { deadline = Date().addingTimeInterval(paused ?? 1500); paused = nil }
        until = .distantPast
        refresh()
    }
}

struct Cloud: View {
    @ObservedObject var m: Monitor
    let resize: () -> Void
    func metric(_ text: String, _ value: String) -> some View {
        VStack(spacing:4) {
            Text(value).font(.system(size:17,weight:.semibold,design:.rounded))
            Text(text).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity)
    }
    var body: some View {
        VStack(spacing:12) {
            Button(action:resize) {
                HStack(spacing:10) {
                    if let f = m.fraction {
                        ZStack {
                            Circle().stroke(.secondary.opacity(0.25),lineWidth:3)
                            Circle().trim(from:0,to:f).stroke(.cyan,style:StrokeStyle(lineWidth:3,lineCap:.round)).rotationEffect(.degrees(-90))
                        }.frame(width:18,height:18)
                    } else {
                        Image(systemName:m.until > Date() ? "bell.fill" : (m.plugged ? "bolt.fill" : "battery.75")).foregroundStyle(.mint)
                    }
                    Text(m.title).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength:0)
                    Text(m.detail).monospacedDigit().fixedSize()
                    Image(systemName:"chevron.down").font(.caption2.bold()).rotationEffect(.degrees(m.expanded ? 180 : 0)).foregroundStyle(.secondary)
                }.font(.system(size:14,weight:.semibold)).frame(height:40).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(m.title + m.detail + (m.expanded ? " 收起" : " 展开"))
            if m.expanded {
                HStack {
                    metric(m.plugged ? "外接电源" : "电池",m.power)
                    Divider()
                    metric("CPU 使用率",m.cpu)
                    Divider()
                    metric("可用空间",m.disk)
                }.frame(height:42)
                Divider()
                HStack {
                    Button(action:m.toggle) {
                        Label(m.deadline != nil ? "暂停" : (m.paused != nil ? "继续" : "专注 25 分钟"),systemImage:m.deadline != nil ? "pause.fill" : "play.fill")
                    }.buttonStyle(.glass)
                    if m.deadline != nil || m.paused != nil {
                        Button("结束"){m.deadline = nil; m.paused = nil; m.refresh()}
                    }
                    Spacer()
                    if !m.task.isEmpty {
                        Button("清除"){m.task = ""; try? "clear".write(to:input,atomically:true,encoding:.utf8); m.refresh()}
                    }
                    Button("退出"){NSApp.terminate(nil)}.buttonStyle(.plain).foregroundStyle(.secondary)
                }.padding(.bottom,14)
            }
        }.padding(.horizontal,16)
        .frame(width:m.expanded ? 346 : 226)
        .glassEffect(.regular,in:.rect(cornerRadius:m.expanded ? 26 : 20))
        .padding(8)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let model = Monitor()
try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories:true)
model.refresh()
let panel = NSPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
panel.isOpaque = false
panel.backgroundColor = .clear
panel.level = .floating
panel.hidesOnDeactivate = false
panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
let host = NSHostingView(rootView: Cloud(m:model,resize:{
    model.expanded.toggle()
    position(true)
}))
host.sizingOptions = []
panel.contentView = host
func position(_ animated: Bool) {
    guard let screen = NSScreen.screens.first else { return }
    let size = NSSize(width:model.expanded ? 362 : 242,height:model.expanded ? 190 : 56)
    let rect = NSRect(x:screen.visibleFrame.midX-size.width/2,y:screen.visibleFrame.maxY-size.height,width:size.width,height:size.height)
    panel.setFrame(rect,display:true,animate:animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
}
position(false)
panel.orderFrontRegardless()
NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main){_ in position(false)}
Timer.scheduledTimer(withTimeInterval:1,repeats:true){_ in model.refresh()}
app.run()
