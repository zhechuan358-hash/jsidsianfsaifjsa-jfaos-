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
    @Published var pinned = false
    @Published var apps: [NSRunningApplication] = []
    @Published var front: NSRunningApplication?
    @Published var busy = false
    @Published var unavailable = Set<UInt32>()
    func scan() {
        let ws = NSWorkspace.shared
        front = ws.frontmostApplication
        apps = ws.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }.sorted {
            ($0.localizedName ?? "") < ($1.localizedName ?? "")
        }
    }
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

import Carbon.HIToolbox

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let model = Monitor()
let flowPanel = NSPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
var hidden = false
var waitForExit = false
var entered: Date?, left: Date?
var cooldown = Date.distantPast
func expand(_ show: Bool) {
    if model.expanded == show { return }
    if show { model.scan() }
    withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .spring(duration:show ? 0.36 : 0.29,bounce:0.09)) {
        model.expanded = show
    }
}
func fold() {
    model.pinned = false
    waitForExit = true; cooldown = Date().addingTimeInterval(0.65)
    expand(false)
}
func track() {
    guard !hidden && !model.busy else { return }
    let p = NSEvent.mouseLocation, r = flowPanel.frame
    let x = abs(p.x - r.midX), y = r.maxY - p.y
    let inside = x < (model.expanded ? 185 : 98) && y >= 0 && y < (model.expanded ? 231 : 40)
    flowPanel.ignoresMouseEvents = !inside
    let now = Date()
    if inside {
        left = nil
        if entered == nil { entered = now }
        if !waitForExit && now > cooldown && now.timeIntervalSince(entered!) > 0.14 { expand(true) }
    } else {
        waitForExit = false; entered = nil
        if left == nil { left = now }
        if !model.pinned && now.timeIntervalSince(left!) > 0.35 { expand(false) }
    }
}
func showPanel() {
    if !hidden && !model.busy { flowPanel.orderFrontRegardless() }
}
func capture(_ video: Bool) {
    guard !model.busy else { return }
    model.busy = true
    fold()
    flowPanel.orderOut(nil)
    let proc = Process()
    let file = FileManager.default.urls(for:.moviesDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("FlowCloud-\(Int(Date().timeIntervalSince1970)).mov")
    proc.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
    proc.arguments = video ? ["-i","-v",file.path] : ["-i","-c"]
    proc.terminationHandler = { result in
        DispatchQueue.main.async {
            model.busy = false
            let saved = video && FileManager.default.fileExists(atPath:file.path)
            model.alert(saved ? "录屏已存入影片" : (result.terminationStatus == 0 && !video ? "截图已复制" : "已取消或未获权限"))
            model.refresh()
            showPanel()
        }
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+0.22) {
        do { try proc.run() }
        catch { model.busy = false; model.alert("无法打开系统截屏"); showPanel() }
    }
}
func registerKeys() {
    var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
        var key = EventHotKeyID()
        let code = GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),nil,MemoryLayout<EventHotKeyID>.size,nil,&key)
        guard code == noErr else { return code }
        let video = key.id == 2
        DispatchQueue.main.async { capture(video) }
        return noErr
    },1,&type,nil,nil)
    for (id,key) in [(UInt32(1),kVK_ANSI_S),(UInt32(2),kVK_ANSI_R)] {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(key),UInt32(cmdKey | optionKey),EventHotKeyID(signature:0x46434C44,id:id),GetApplicationEventTarget(),0,&ref)
        if status != noErr { model.unavailable.insert(id) }
    }
}

struct Cloud: View {
    @ObservedObject var m: Monitor
    var open: Bool { m.expanded }
    var idle: Bool { m.fraction == nil && m.until <= Date() }
    func icon(_ item: NSRunningApplication, _ size: CGFloat) -> some View {
        Image(nsImage:item.icon ?? NSImage()).resizable().frame(width:size,height:size)
    }
    func action(_ title:String,_ symbol:String,_ key:String,_ perform:@escaping ()->Void) -> some View {
        Button(action:perform) {
            HStack(spacing:6) {
                Image(systemName:symbol).foregroundStyle(.mint)
                Text(title).fontWeight(.medium)
                Spacer()
                Text(key).font(.system(size:11,weight:.medium)).foregroundStyle(.secondary)
            }.padding(.horizontal,11).frame(height:37)
                .background(.white.opacity(0.09),in:.capsule).contentShape(Capsule())
        }.buttonStyle(.plain)
    }
    var body: some View {
        ZStack(alignment:.top) {
            VStack(spacing:13) {
                HStack(spacing:8) {
                    if let f = m.fraction {
                        ZStack {
                            Circle().stroke(.white.opacity(0.2),lineWidth:2.5)
                            Circle().trim(from:0,to:f).stroke(.mint,style:StrokeStyle(lineWidth:2.5,lineCap:.round)).rotationEffect(.degrees(-90))
                        }.frame(width:16,height:16)
                    } else if idle, let current = m.front { icon(current,21) }
                    else { Image(systemName:"bell.fill").foregroundStyle(.mint) }
                    Text(idle ? (m.front?.localizedName ?? "FlowCloud") : m.title)
                        .font(.system(size:13,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength:2)
                    if idle { Image(systemName:m.plugged ? "bolt.fill" : "battery.75").foregroundStyle(.mint).font(.caption) }
                    Text(m.detail).monospacedDigit().font(.system(size:12,weight:.medium)).fixedSize()
                    if open {
                        Button { if m.pinned { fold() } else { m.pinned = true } } label:{
                            Image(systemName:m.pinned ? "pin.fill":"pin").frame(width:24,height:24)
                        }.help("固定或收起").buttonStyle(.plain)
                        Button { fold() } label:{ Image(systemName:"chevron.up").frame(width:22,height:24) }.buttonStyle(.plain).help("收起")
                    }
                }.frame(height:open ? 32:34).contentShape(Rectangle())
                    .onTapGesture { if !open { expand(true); m.pinned = true } }
                if open {
                    VStack(spacing:13) {
                        HStack {
                            Text("运行中 · \(m.apps.count)").fontWeight(.medium)
                            Spacer()
                            Text("CPU \(m.cpu)   ·   可用 \(m.disk)").monospacedDigit()
                        }.font(.caption).foregroundStyle(.secondary)
                        ScrollView(.horizontal,showsIndicators:false) {
                            HStack(spacing:8) {
                                ForEach(m.apps,id:\.processIdentifier) { item in
                                    Button {
                                        _ = item.activate(options:[])
                                        if !m.pinned { fold() }
                                    } label:{
                                        VStack(spacing:3) {
                                            icon(item,32).opacity(item.isHidden ? 0.55 : 1)
                                            Circle().fill(item.isActive ? Color.mint : Color.clear).frame(width:4,height:4)
                                        }
                                    }.buttonStyle(.plain).help((item.localizedName ?? "") + (item.isHidden ? " · 已隐藏" : (item.isActive ? " · 前台":" · 后台")))
                                }
                            }
                        }.frame(height:42)
                        HStack(spacing:9) {
                            action("截图","viewfinder",m.unavailable.contains(1) ? "冲突":"⌥⌘S"){capture(false)}
                            action("录屏","record.circle",m.unavailable.contains(2) ? "冲突":"⌥⌘R"){capture(true)}
                        }
                        HStack {
                            Button(action:m.toggle) {
                                Label(m.deadline != nil ? "暂停专注" : (m.paused != nil ? "继续专注":"专注 25 分钟"),systemImage:m.deadline != nil ? "pause.fill":"timer")
                            }
                            if m.deadline != nil || m.paused != nil {
                                Button("结束"){m.deadline = nil; m.paused = nil; m.refresh()}
                            }
                            Spacer()
                            if !m.task.isEmpty { Button("清除"){m.task = "";try? "clear".write(to:input,atomically:true,encoding:.utf8);m.refresh()} }
                            Text(m.power).monospacedDigit().foregroundStyle(.secondary)
                            Button { NSApp.terminate(nil) } label:{ Image(systemName:"power").frame(width:22,height:24) }.help("退出")
                        }.font(.caption).buttonStyle(.plain)
                    }.frame(width:320).transition(.opacity.combined(with:.offset(y:-8)))
                }
            }.padding(.horizontal,open ? 16:12).padding(.top,open ? 9:0)
        }
        .frame(width:open ? 354:190,height:open ? 223:34,alignment:.top)
        .background(.black.opacity(0.48))
        .clipShape(RoundedRectangle(cornerRadius:open ? 29:17,style:.continuous))
        .glassEffect(.regular,in:.rect(cornerRadius:open ? 29:17))
        .overlay(RoundedRectangle(cornerRadius:open ? 29:17).stroke(.white.opacity(0.14),lineWidth:0.7))
        .shadow(color:.black.opacity(0.22),radius:7,y:3)
        .environment(\.colorScheme,.dark)
        .padding(.top,5).frame(width:390,height:262,alignment:.top)
    }
}
final class MenuActions: NSObject {
    @objc func togglePanel() {
        hidden.toggle()
        if hidden { flowPanel.orderOut(nil) } else { showPanel() }
    }
    @objc func shot() { capture(false) }
    @objc func movie() { capture(true) }
}
let actions = MenuActions()
let status = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
status.button?.image = NSImage(systemSymbolName:"capsule.fill",accessibilityDescription:"FlowCloud")
let menu = NSMenu()
for (name,selector) in [("显示或隐藏浮窗",#selector(MenuActions.togglePanel)),("选区截图",#selector(MenuActions.shot)),("选区录屏",#selector(MenuActions.movie))] {
    menu.addItem(withTitle:name,action:selector,keyEquivalent:"").target = actions
}
menu.addItem(.separator())
menu.addItem(withTitle:"退出 FlowCloud",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
status.menu = menu
try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
model.refresh()
model.scan()
registerKeys()
flowPanel.isOpaque = false
flowPanel.backgroundColor = .clear
flowPanel.hasShadow = false
flowPanel.level = .statusBar
flowPanel.hidesOnDeactivate = false
flowPanel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
let host = NSHostingView(rootView:Cloud(m:model))
host.sizingOptions = []
flowPanel.contentView = host
func position() {
    guard let screen = NSScreen.screens.first else { return }
    flowPanel.setFrame(NSRect(x:screen.frame.midX-195,y:screen.visibleFrame.maxY-262,width:390,height:262),display:true)
}
position()
track()
showPanel()
NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main){_ in position()}
NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main){_ in model.scan()}
NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main){_ in position();showPanel()}
Timer.scheduledTimer(withTimeInterval:1,repeats:true){_ in model.refresh(); if model.expanded {model.scan()} }
Timer.scheduledTimer(withTimeInterval:0.05,repeats:true){_ in track()}
app.run()
