import SwiftUI
import IOKit.ps
import UniformTypeIdentifiers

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
enum Destination: Equatable {
    case conversation(UUID), web(URL), file(URL), application(String), battery, bluetooth, detail
    static func parse(_ raw:String) -> Destination {
        guard !raw.isEmpty, raw.utf8.count <= 2048,
              !raw.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0)}) else {return .detail}
        if raw.hasPrefix("/") && !raw.hasPrefix("//") {return .file(URL(fileURLWithPath:raw).standardizedFileURL)}
        guard let u=URLComponents(string:raw),u.user==nil,u.password==nil else {return .detail}
        switch u.scheme?.lowercased() {
        case "https":
            if let host=u.host,!host.isEmpty,let url=u.url {return .web(url)}
        case "codex":
            if u.host=="threads",u.port==nil,u.query==nil,u.fragment==nil,u.path.hasPrefix("/"),
               let id=UUID(uuidString:String(u.path.dropFirst())) {return .conversation(id)}
        case "file":
            if (u.host ?? "").isEmpty,u.path.hasPrefix("/"),!u.path.hasPrefix("//"),u.query==nil,u.fragment==nil,!u.path.contains("\0") {
                return .file(URL(fileURLWithPath:u.path).standardizedFileURL)
            }
        default: break
        }
        return .detail
    }
    var link:URL? {
        switch self {
        case let .conversation(id):return URL(string:"codex://threads/"+id.uuidString.lowercased())
        case let .web(u),let .file(u):return u
        case .battery:return URL(string:"x-apple.systempreferences:com.apple.Battery-Settings.extension")
        case .bluetooth:return URL(string:"x-apple.systempreferences:com.apple.BluetoothSettings")
        default:return nil
        }
    }
    var label:String {
        switch self {
        case .conversation: return "打开此对话"
        case .web(let url): return "打开 "+(url.host ?? "网页")
        case .file(let url): return "查看 "+url.lastPathComponent
        case .application:return "打开应用"
        case .battery:return "打开电池设置"
        case .bluetooth:return "打开蓝牙设置"
        case .detail:return "查看详情"
        }
    }
}

struct StagePlan:Equatable {
    let destination:Destination
    var summary:String {
        steps.enumerated().map{ index,step in
            (index<current ? "✓ " : index==current ? "→ " : "    ")+step
        }.joined(separator:"\n")
    }
    let title:String
    let steps:[String]
    let current:Int
    var finished:Bool {current==steps.count}
    var countLabel:String { "\(min(current+1,steps.count))/\(steps.count)" }
    init?(_ raw:String) {
        let lines=raw.components(separatedBy:"\n").dropLast(raw.hasSuffix("\n") ? 1:0)
        guard (3...15).contains(lines.count),!lines[0].isEmpty,lines[0].count<=90 else{return nil}
        let hasTarget=lines[2].hasPrefix("@open ")
        destination=hasTarget ? Destination.parse(String(lines[2].dropFirst(6))) : .detail
        title=lines[0]
        steps=Array(lines.dropFirst(hasTarget ? 3:2))
        guard (1...12).contains(steps.count),steps.allSatisfy({!$0.isEmpty && $0.count<=90}) else{return nil}
        if lines[1]=="done" {current=steps.count}
        else {
            guard let n=Int(lines[1]), (1...steps.count).contains(n) else{return nil}
            current=n-1
        }
    }
}

enum ClientSignal:Equatable {
    case checking, missing, limited, idle, active
    var label:String {
        switch self {
        case .checking: return "正在检查客户端"
        case .missing: return "未检测到桌面客户端"
        case .limited: return "未读取到任务控件"
        case .idle: return "未检测到生成任务"
        case .active: return "正在处理"
        }
    }
    static func isStop(_ label:String)->Bool {
        let normalized=label.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        let name=normalized.components(separatedBy:" (")[0].components(separatedBy:"（")[0]
        return ["停止生成","停止回复","停止响应","停止回答","停止输出","停止任务","停止处理","停止运行","停止当前任务","中断任务","停止","stop generating","stop streaming","stop response","stop generating response","stop task","stop turn","stop running","stop","stop-button","composer-stop-button","interrupt turn"].contains(name)
    }
}

struct NotificationSource:Hashable {
    let bundleIdentifier:String
    let name:String
    let aliases:Set<String>
    static func normalized(_ value:String)->String {
        value.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
    }
    static func resolve(metadata:[String],headers:[String],sources:[NotificationSource])->NotificationSource? {
        let tokens=Set(metadata.flatMap{$0.components(separatedBy:CharacterSet.alphanumerics.union(CharacterSet(charactersIn:"._-")).inverted)}.map(normalized))
        if let source=sources.first(where:{tokens.contains(normalized($0.bundleIdentifier))}) {return source}
        let names=Set(metadata.map(normalized))
        if let source=sources.first(where:{!$0.aliases.isDisjoint(with:names)}) {return source}
        // Only the app header may identify the sender; never search message bodies.
        guard let header=headers.first else {return nil}
        let matches=sources.filter{$0.aliases.contains(normalized(header))}
        return matches.count==1 ? matches[0]:nil
    }
}
struct NotificationKey:Hashable {
    let bundleIdentifier:String
    let text:String
}
struct SystemNotice:Hashable {
    let source:NotificationSource
    let text:String
    var key:NotificationKey {NotificationKey(bundleIdentifier:source.bundleIdentifier,text:text)}
}
struct NotificationStream {
    private var visible=Set<NotificationKey>()
    private var recent=[NotificationKey:Double]()
    mutating func receive(_ notices:[SystemNotice],now:Double)->[SystemNotice] {
        recent=recent.filter{now-$0.value<10}
        var next=Set<NotificationKey>(),fresh=[SystemNotice]()
        for notice in notices {
            let key=notice.key
            guard next.insert(key).inserted else {continue}
            if !visible.contains(key),recent[key]==nil {fresh.append(notice)}
            recent[key]=now
        }
        visible=next
        return fresh
    }
}
struct NotificationVisit {
    let id=UUID()
    let bundleIdentifier:String
    let entries:Set<UUID>
    let expires=Date().addingTimeInterval(5)
}

struct ClientTask: Identifiable, Equatable {
    let id: String
    let name: String
    let signal: ClientSignal
}
struct ReportedTask: Identifiable, Equatable {
    let id: String
    let client: String
    let plan: StagePlan
    let file: URL
    var revision:Date = .distantPast
}
enum PanelSection { case notifications, shelf, favorites, aesthetics, conversion }
final class Monitor: ObservableObject {
    @Published var expanded = false
    @Published var section: PanelSection = .notifications
    var contentUntil=Date.distantPast
    var hasNewContent:Bool {Date()<contentUntil}
    func receivedContent(_ section:PanelSection,now:Date=Date()) {
        self.section=section
        contentUntil=now.addingTimeInterval(5)
    }
    func resetSection(now:Date=Date()) {
        if !expanded && now>=contentUntil && section != .notifications {section = .notifications}
    }
    @Published var preferredWidth: CGFloat?
    @Published var maximumWidth: CGFloat = 720
    var resizing = false
    var contentWidth: CGFloat {
        return min(maximumWidth,max(340,preferredWidth ?? 472))
    }
    var windowWidth: CGFloat { contentWidth + 46 }
    var shelf: Bool {
        get { section == .shelf }
        set { section = newValue ? .shelf : .notifications }
    }
    @Published var files: [URL] = []
    @Published var fileFeedback = ""
    @Published var dragTarget = false
    var favoriteInteraction = false
    @Published var bar: CGFloat = 32
    @Published var gap: CGFloat = 180
    @Published var messages: [Entry] = []
    @Published var linked=(UserDefaults.standard.object(forKey:"connectApps") as? Bool) ?? true
    @Published var notificationFocus:String?
    var visibleMessages:[Entry] {
        let group=notificationFocus.flatMap{focus in messages.contains{$0.source.group==focus} ? focus:nil} ?? messages.first?.source.group
        return messages.filter{$0.source.group==group}
    }
    var showingAppNotice:Bool {visibleMessages.first?.notificationKey != nil}
    func selectNotification() {notificationFocus=visibleMessages.first?.source.group}
    func clearVisibleNotifications() {
        let ids=Set(visibleMessages.map(\.id))
        messages.removeAll{ids.contains($0.id)}
        notificationFocus=nil
        banner=false
    }
    func removeNotification(_ id: UUID) {messages.removeAll{$0.id==id};if messages.isEmpty {banner=false}}
    func clearNotifications() {messages.removeAll();notificationFocus=nil;banner=false;pendingVisit=nil;transient=nil}
    var pendingVisit:NotificationVisit?
    func beginVisit(_ bundleIdentifier:String)->NotificationVisit {
        let visit=NotificationVisit(bundleIdentifier:bundleIdentifier,entries:Set(messages.filter{$0.notificationKey?.bundleIdentifier==bundleIdentifier}.map(\.id)))
        pendingVisit=visit
        return visit
    }
    func finishVisit(_ bundleIdentifier:String) {
        guard let visit=pendingVisit else {return}
        guard Date()<visit.expires else {pendingVisit=nil;return}
        guard visit.bundleIdentifier==bundleIdentifier else {return}
        pendingVisit=nil
        messages.removeAll{visit.entries.contains($0.id)}
        notificationFocus=nil
        fold()
    }
    @Published var signal:ClientSignal = .checking
    @Published var clients=[ClientTask]()
    @Published var reportedTasks=[ReportedTask]()
    @Published var noticeHealth="正在检查通知连接"
    @Published var hiddenClients=Set<String>()
    var onTaskDismiss:((ReportedTask)->Void)?
    func removeReportedTask(_ task: ReportedTask) {
        do {try FileManager.default.removeItem(at:task.file);onTaskDismiss?(task);reportedTasks.removeAll{$0.id==task.id}}
        catch {noticeHealth="任务移除失败，请重试"}
    }
    @Published var trusted=AXIsProcessTrusted()
    @Published var plan:StagePlan?
    var chat:Bool { linked && trusted && signal == .active && (clients.isEmpty || clients.contains{$0.signal == .active && !hiddenClients.contains($0.id)}) }
    var connectionLabel:String {
        if !linked {return "连接应用"}
        return trusted ? "已授权" : "待授权"
    }
    @discardableResult
    func stash(_ urls:[URL]) -> Bool {
        var added=0
        for url in urls where url.isFileURL {
            let file=url.standardizedFileURL
            guard FileManager.default.fileExists(atPath:file.path), !files.contains(file) else {continue}
            guard files.count < 8 else {break}
            files.append(file)
            added+=1
        }
        fileFeedback=added > 0 ? "已暂存 \(added) 项" : (files.count >= 8 ? "暂存已满，先移除一项" : "文件已暂存或不可访问")
        if added>0 {receivedContent(.shelf)}
        return added > 0
    }
    var lastSnapshot:String?
    let planFile=FileManager.default.temporaryDirectory.appendingPathComponent("local.flowcloud-task.txt")
    func readPlan(now:Date) {
        let info=try? planFile.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard let info, info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? Int.max)<8192,
              let modified=info.contentModificationDate, now.timeIntervalSince(modified)<3600,
              let raw=try? String(contentsOf:planFile,encoding:.utf8) else {
            if plan != nil {plan=nil}
            lastSnapshot=nil
            return
        }
        guard raw != lastSnapshot else{return}
        lastSnapshot=raw
        guard let next=StagePlan(raw) else {plan=nil;return}
        if next.finished {
            if plan?.title==next.title || (counter>0 && now.timeIntervalSince(modified)<5) {
                alert(next.title+" 已完成",Source(next.destination,"checkmark.circle.fill"),next.summary)
            }
            plan=nil
        } else {plan=next}
    }

    @Published var transient:Entry?
    var preview:Entry? { transient ?? visibleMessages.first }
    @Published var banner=false {
        didSet { if !banner && transient != nil { transient=nil } }
    }
    var surfaceHeight:CGFloat = 132
    var hasActivity:Bool { plan != nil || chat || fraction != nil || !reportedTasks.isEmpty }
    var triggerWidth:CGFloat { gap+100 }
    var neckWidth:CGFloat {triggerWidth-12-2*min(13,bar/2)}
    var previewWidth:CGFloat {min(contentWidth,triggerWidth)}
    @Published var busy = false
    @Published var unavailable = Set<UInt32>()
    @Published var power = "—"; @Published var cpu = "—"; @Published var disk = "—"
    @Published var plugged = false
    @Published var title = "系统概览"; @Published var detail = ""; @Published var fraction: Double?
    var previous = ticks(), last = "", task = "", percent = 0
    var deadline: Date?, paused: TimeInterval?, until = Date.distantPast
    var counter = 0
    var jobSource=Source(.detail,"chart.line.uptrend.xyaxis",.blue)
    var activeSource:Source {
        task.isEmpty ? Source(.detail,"timer",.orange):jobSource
    }
    var focusDetail:String {
        let seconds=Int(ceil(max(0,paused ?? deadline?.timeIntervalSinceNow ?? 1500)))
        return String(format:"%02d:%02d",seconds/60,seconds%60)
    }
    func expireBanner(now:Date=Date()) {
        if banner && now>=until {banner=false}
    }
    func alert(_ text:String,_ source:Source=Source(),_ details:String="",snapshot:Data?=nil, ephemeral:Bool=false,notificationKey:NotificationKey?=nil) {
        let item=Entry(text:text,source:source,details:details,snapshot:snapshot,notificationKey:notificationKey)
        if ephemeral || source.destination == .battery {
            guard !expanded, !banner || transient != nil else {return}
            transient=item
            until=Date().addingTimeInterval(3)
            banner=true
            return
        }
        transient=nil
        messages.insert(item,at:0)
        if !expanded {notificationFocus=source.group}
        if messages.count > 30 { messages.removeLast() }
        if snapshot != nil {
            var bytes=0
            messages.removeAll { entry in
                guard let png=entry.snapshot else {return false}
                bytes+=png.count
                return bytes>max(snapshot?.count ?? 0,32*1024*1024)
            }
        }
        banner = !expanded
        until = Date().addingTimeInterval(3)
    }
    func refresh() {
        let now = Date()
        readPlan(now:now)
        let (level, ac) = battery()
        if power != "—" && ac != plugged { alert(ac ? "已接入电源" : "正在使用电池",Source(.battery,"bolt.fill",.primary)) }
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
            let lines=raw.components(separatedBy:"\n")
            let parts = lines[0].split(separator:" ",maxSplits:1)
            if parts.count == 2, let n = Int(parts[0]), (0...100).contains(n) {
                let dest:Destination=lines.count>1 && lines[1].hasPrefix("@open ") ? Destination.parse(String(lines[1].dropFirst(6))):.detail
                jobSource=Source(dest,"chart.line.uptrend.xyaxis",.cyan)
                percent = n
                task = String(parts[1].prefix(60))
                if n == 100 { alert(task + " 已完成",jobSource,"进度 100%"); task = "" }
            } else if raw.hasPrefix("clear") { task = "" }
        }
        if let end = deadline, end <= now { deadline = nil; alert("专注完成",Source(.detail,"timer",.orange),"本次专注已完成 25 分钟。") }
        fraction = nil
        expireBanner(now:now)
        if !task.isEmpty {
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
// All releases use a single lock and a fixed application identifier.
func prepareLaunch() -> Int32 {
    try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    let fd = open(folder.appendingPathComponent("flowcloud.lock").path,O_CREAT | O_RDWR | O_CLOEXEC,0o600)
    guard fd >= 0, flock(fd,LOCK_EX | LOCK_NB) == 0 else { exit(0) }
    let base=Bundle.main.bundleURL.deletingLastPathComponent()
    let project=base.lastPathComponent == "Release" ? base.deletingLastPathComponent() : base
    let versions = [("local.flowcloud.mac","FlowCloud.app"),("local.flowcloud.next","FlowCloudNext.app"),("local.flowcloud.island","FlowCloudIsland.app")]
    let olderApps = versions.flatMap { id,name in
        NSRunningApplication.runningApplications(withBundleIdentifier:id).filter {
            $0.bundleURL?.standardizedFileURL.path == project.appendingPathComponent(name).standardizedFileURL.path
        }
    }
    for old in olderApps { old.terminate() }
    for _ in 0..<40 {
        if olderApps.allSatisfy({$0.isTerminated}) {break}
        Thread.sleep(forTimeInterval:0.05)
    }
    if olderApps.contains(where:{!$0.isTerminated}) {
        let warning=NSAlert()
        warning.messageText="旧版流体云还在运行，请先退出旧版"
        warning.runModal()
        exit(0)
    }
    return fd
}
let instanceFD=prepareLaunch()
let model = Monitor()
let hoverContext = HoverContext()
let deviceWatcher = DeviceWatcher()
let devicePresentation = DevicePresentation()
let favoriteStore = MainActor.assumeIsolated {
    let store=FavoriteStore()
    store.onAdd={[weak store] item in
        model.receivedContent(.favorites)
        model.alert(store?.feedback ?? "已收藏",Source(item.url.map{.web($0)} ?? .detail,"bookmark.fill",.primary),item.title,ephemeral:true)
    }
    return store
}
MainActor.assumeIsolated {aestheticStore.onAdd={model.receivedContent(.aesthetics)}}
let browserInbox = BrowserInbox { capture in
    MainActor.assumeIsolated {
        if capture.kind == "image",let source=FavoriteParser.webURL(capture.url),let image=capture.image.flatMap(FavoriteParser.webURL) {
            let saved=aestheticStore.add(url:source,image:image,title:capture.title,author:capture.author) != nil
            if saved {model.receivedContent(.aesthetics)}
            return BrowserReply(ok:saved,error:saved ? "":aestheticStore.feedback)
        }
        let saved = favoriteStore.add(capture) != nil
        return BrowserReply(ok: saved, error: saved ? "" : favoriteStore.feedback)
    }
}
final class IslandPanel:NSPanel {
    var acceptsInput = false
    override var canBecomeKey: Bool { acceptsInput }
    override func constrainFrameRect(_ frameRect:NSRect,to screen:NSScreen?)->NSRect {frameRect}
}
let flowPanel = IslandPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
let hitPanel=IslandPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
final class Trigger:NSButton {
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func resetCursorRects(){addCursorRect(bounds,cursor:.pointingHand)}
    override func draggingEntered(_ sender:NSDraggingInfo)->NSDragOperation {
        guard !hidden, !model.busy, !dialogActive,
              sender.draggingPasteboard.canReadObject(forClasses:[NSURL.self,NSString.self],options:nil) else {return []}
        let files=sender.draggingPasteboard.canReadObject(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true])
        if !((model.section == .conversion && files) || (model.section == .aesthetics && !files)) {model.section=files ? .shelf:.favorites}
        model.dragTarget=true
        interaction.open(now:ProcessInfo.processInfo.systemUptime,allowance:3)
        expand(true)
        return .copy
    }
    override func draggingUpdated(_ sender:NSDraggingInfo)->NSDragOperation {model.dragTarget ? .copy:[]}
    override func draggingExited(_ sender:NSDraggingInfo?) {model.dragTarget=false}
    override func prepareForDragOperation(_ sender:NSDraggingInfo)->Bool {model.dragTarget}
    override func performDragOperation(_ sender:NSDraggingInfo)->Bool {
        model.dragTarget=false
        let urls=sender.draggingPasteboard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL] ?? []
        if !urls.isEmpty {
            if model.section == .conversion {conversionStore.add(urls);return true}
            return model.stash(urls)
        }
        if let text=sender.draggingPasteboard.string(forType:.string) ?? sender.draggingPasteboard.string(forType:.URL) {
            if model.section == .aesthetics {aestheticStore.add(text);return true}
            return favoriteStore.add(text) != nil
        }
        return false
    }
}
var hidden = false
// Hover timing uses a monotonic clock and no delayed callbacks.
struct NotchInteraction {
    enum Action { case show, hide, none }
    var entered:Double?
    var left:Double?
    var grace=0.0
    var waitForExit=false
    var openedByHover=false
    mutating func dismiss(){
        self=NotchInteraction()
        waitForExit=true
    }
    mutating func open(now:Double,allowance:Double) {
        self=NotchInteraction()
        grace=now+allowance
    }
    mutating func restore(now:Double,expanded:Bool) {
        let hovered=openedByHover
        self=NotchInteraction()
        if expanded {grace=now+0.5;openedByHover=hovered}
    }
    mutating func update(now:Double, trigger:Bool, card:Bool, expanded:Bool, dragging:Bool,hoverAllowed:Bool=true)->Action {
        if !hoverAllowed {
            entered=nil
            if expanded && openedByHover {dismiss();return .hide}
            if !expanded {return .none}
        }
        if !trigger { entered=nil;waitForExit=false }
        if expanded {
            if trigger || card {
                left=nil;grace=0
            } else if !dragging {
                if left == nil { left=now }
                if now>=grace && now-(left ?? now)>=0.24 {
                    dismiss()
                    return .hide
                }
            }
        } else if trigger && !waitForExit && !dragging {
            if entered == nil {entered=now}
            if now-(entered ?? now)>=0.15 {
                openedByHover=true
                left=nil
                return .show
            }
        } else { entered=nil }
        return .none
    }
}
var interaction=NotchInteraction()
var dialogActive=false
func expand(_ show: Bool) {
    guard model.expanded != show else {return}
    if show {model.selectNotification()}
    model.expanded=show
    model.banner=false
    if !show {flowPanel.ignoresMouseEvents=true}
    if !show {model.resetSection()}
}
func fold() {
    model.dragTarget=false
    interaction.dismiss()
    expand(false)
}
func track() {
    guard !hidden && !model.busy && !dialogActive else { return }
    model.expireBanner()
    model.resetSection()
    devicePresentation.update(available:!model.expanded && !model.banner && !hoverContext.overview)
    hitPanel.ignoresMouseEvents=hoverContext.overview
    if hoverContext.overview {
        if model.expanded {fold()}
        flowPanel.ignoresMouseEvents=true
        return
    }
    let p=NSEvent.mouseLocation, r=hitPanel.frame
    let x=abs(p.x-r.midX), y=r.maxY-p.y
    // Bridge the 8 pt gap for hover; clicks in the gap pass through.
    let overTrigger=y>=0 && y<=r.height+13 && x<r.width/2
    let overCard=model.expanded && x<model.contentWidth/2 && y>=r.height+8 && y<=r.height+8+model.surfaceHeight
    let overPreview=(model.banner || devicePresentation.current != nil) && x<model.previewWidth/2 && y>=r.height+8 && y<=r.height+8+(model.banner ? 44:DevicePresentation.height)
    flowPanel.ignoresMouseEvents = !overPreview && !overCard && !(overTrigger && y<=r.height)
    switch interaction.update(now:ProcessInfo.processInfo.systemUptime,trigger:overTrigger,card:overCard || model.dragTarget || model.favoriteInteraction || model.resizing || Date()<model.contentUntil,expanded:model.expanded,dragging:NSEvent.pressedMouseButtons != 0,hoverAllowed:hoverContext.allowed) {
    case .show: expand(true)
    case .hide: expand(false)
    case .none: break
    }
}
func showPanel() {
    if !hidden && !model.busy { flowPanel.orderFrontRegardless();hitPanel.orderFrontRegardless() }
}
func restoreOverlay() {
    guard !hidden, !model.busy, !dialogActive else {return}
    positionPanel()
    hoverContext.refresh()
    // Each Space and application set needs the floating windows ordered again.
    showPanel()
    interaction.restore(now:ProcessInfo.processInfo.systemUptime,expanded:model.expanded)
    track()
}
@discardableResult
func copyScreenshot(_ data:Data)->Bool {
    let clipboard=NSPasteboard.general
    clipboard.clearContents()
    return clipboard.setData(data,forType:.png)
}
func capture(_ video: Bool) {
    guard !model.busy else { return }
    model.busy = true
    fold()
    hitPanel.orderOut(nil); flowPanel.orderOut(nil)
    let proc = Process()
    let file = FileManager.default.urls(for:.moviesDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("FlowCloud-\(Int(Date().timeIntervalSince1970)).mov")
    proc.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
    let temp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".png")
    proc.arguments = video ? ["-i","-v",file.path] : ["-i","-t","png",temp.path]
    proc.terminationHandler = { result in
        DispatchQueue.main.async {
            model.busy = false
            let saved = video && FileManager.default.fileExists(atPath:file.path)
            defer { if !video {try? FileManager.default.removeItem(at:temp)} }
            if saved {
                model.alert("录屏已存入影片",Source(.file(file),"record.circle",.red))
            } else if !video,result.terminationStatus==0,let data=try? Data(contentsOf:temp),!data.isEmpty {
                let copied=copyScreenshot(data)
                model.alert(copied ? "截图已复制":"截图已生成",Source(.detail,"viewfinder",.cyan),snapshot:data)
            } else {
                model.alert("已取消或未获权限",Source(.detail,video ? "record.circle":"viewfinder"),"请检查屏幕录制权限或重新选择区域。")
            }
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
        let id = key.id
        DispatchQueue.main.async {
            switch id {
            case 1: capture(false)
            case 2: capture(true)
            case 3: actions.quickPanel()
            default: break
            }
        }
        return noErr
    },1,&type,nil,nil)
    for (id,key) in [(UInt32(1),kVK_ANSI_S),(UInt32(2),kVK_ANSI_R),(UInt32(3),kVK_ANSI_F)] {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(key),UInt32(cmdKey | optionKey),EventHotKeyID(signature:0x46434C44,id:id),GetApplicationEventTarget(),0,&ref)
        if status != noErr { model.unavailable.insert(id) }
    }
}

struct Entry:Identifiable {
    let id=UUID()
    let time=Date()
    let text:String
    let source:Source
    let details:String
    let snapshot:Data?
    var notificationKey:NotificationKey?=nil
}

struct Source:Equatable {
    var destination:Destination
    var symbol:String
    var tint:Color
    init(_ destination:Destination = .detail,_ symbol:String="bell.fill",_ tint:Color = .primary){
        self.destination=destination
        self.symbol=symbol
        self.tint=tint
    }
    static var chat:Source {
        let id=NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.openai.codex") == nil ? "com.openai.chat":"com.openai.codex"
        return Source(.application(id),"bubble.left.fill")
    }
    var group:String {
        if case .application(let id)=destination {return id}
        return "local.flowcloud"
    }
    var name:String? {
        guard case .application=destination,let url=badgeURL else {return nil}
        return FileManager.default.displayName(atPath:url.path).replacingOccurrences(of:".app",with:"")
    }
    var icon:NSImage? {
        if case .file(let path)=destination {
            let kind=path.pathExtension.isEmpty ? UTType.folder : (UTType(filenameExtension:path.pathExtension) ?? .data)
            return NSWorkspace.shared.icon(for:kind)
        }
        return badgeURL.map{NSWorkspace.shared.icon(forFile:$0.path)}
    }
    var badgeURL:URL? {
        let ws=NSWorkspace.shared
        switch destination {
        case .conversation: return ws.urlForApplication(withBundleIdentifier:"com.openai.codex")
        case let .application(id):return ws.urlForApplication(withBundleIdentifier:id)
        case let .web(url):
            let host=url.host?.lowercased() ?? ""
            if host=="chatgpt.com" || host=="chat.openai.com" {return Source.chat.badgeURL}
            if host=="figma.com" || host.hasSuffix(".figma.com"),let app=ws.urlForApplication(withBundleIdentifier:"com.figma.Desktop"){return app}
            return ws.urlForApplication(toOpen:url)
        case let .file(url):return url
        default:return nil
        }
    }
    func open(_ title:String,details:String="",notificationApp:String?=nil) {
        if notificationApp==nil {fold();model.banner=false}
        switch destination {
        case .detail:
            showTaskInfo(title,details.isEmpty ? "没有附带可打开的链接。":details)
        case .application(let id):
            guard let url=badgeURL else {showTaskInfo(title,"未找到对应应用。");return}
            let visit=notificationApp==id ? model.beginVisit(id):nil
            let config=NSWorkspace.OpenConfiguration()
            config.activates=true
            NSWorkspace.shared.openApplication(at:url,configuration:config){ running,err in
                DispatchQueue.main.async {
                    if err != nil {
                        if model.pendingVisit?.id==visit?.id {model.pendingVisit=nil}
                        showTaskInfo(title,"应用暂时无法打开。")
                    } else if let visit,model.pendingVisit?.id==visit.id,
                              running?.isActive==true || NSWorkspace.shared.frontmostApplication?.bundleIdentifier==id {
                        model.finishVisit(id)
                    }
                }
            }
        case .file(let path):
            let url=path.resolvingSymlinksInPath()
            let ws=NSWorkspace.shared
            guard let attrs=try? url.resourceValues(forKeys:[.isRegularFileKey,.isDirectoryKey,.isPackageKey]) else {
                showTaskInfo(title,"找不到文件或没有访问权限。\n"+path.path);return
            }
            if attrs.isDirectory==true && attrs.isPackage != true {
                if !ws.open(url){ws.activateFileViewerSelecting([url])}
                return
            }
            let viewable:Set<String>=["png","jpg","jpeg","heic","gif","webp","mov","mp4","m4v","mp3","wav","pdf","txt","md","rtf","docx","pptx","xlsx"]
            if attrs.isRegularFile==true && viewable.contains(url.pathExtension.lowercased()) && !FileManager.default.isExecutableFile(atPath:url.path) && ws.open(url){return}
            ws.activateFileViewerSelecting([url])
        case .conversation,.web,.battery,.bluetooth:
            guard let url=destination.link else{return}
            if !NSWorkspace.shared.open(url) {showTaskInfo(title,"无法打开目标，请检查链接或应用。")}
        }
    }
}

func showTaskInfo(_ title:String,_ body:String) {
    dialogActive=true
    defer { dialogActive=false }
    let dialog=NSAlert()
    dialog.messageText=title
    dialog.informativeText=body
    dialog.addButton(withTitle:"完成")
    NSApp.activate(ignoringOtherApps:true)
    dialog.runModal()
}

struct SourceIcon:View {
    let source:Source
    var size:CGFloat=28
    @State private var icon:NSImage?
    var body:some View {
        Group {
            if let image=icon {Image(nsImage:image).resizable().interpolation(.high)}
            else {
                ZStack {
                    RoundedRectangle(cornerRadius:size*0.27,style:.continuous).fill(source.tint.opacity(0.16))
                    Image(systemName:source.symbol).font(.system(size:size*0.51,weight:.medium)).foregroundStyle(source.tint)
                }
            }
        }.frame(width:size,height:size).accessibilityHidden(true)
        .onChange(of:source,initial:true){_,new in
            icon=new.icon
        }
    }
}

// Consistent 24 pt icon column and 8 pt text gap within the 24 pt outer inset.
private enum PanelGrid {
    static let inset:CGFloat = 0
    static let slot:CGFloat = 24
    static let gap:CGFloat = 8
    static let trailing:CGFloat = 0
    static let canvasHeight:CGFloat = 520
}
struct JumpRow<Content:View>:View {
    let source:Source
    let title:String
    var details:String=""
    var snapshot:Data?=nil
    var notificationApp:String?=nil
    var iconSize:CGFloat=29
    @ViewBuilder var content:()->Content
    @State private var hovering=false
    var body:some View {
        Button {
            if let snapshot,let image=NSImage(data:snapshot) {
                fold();model.banner=false;dialogActive=true
                defer{dialogActive=false}
                let preview=NSAlert()
                preview.messageText="截图预览"
                let size=image.size
                let scale=min(1,580/max(size.width,1),410/max(size.height,1))
                let view=NSImageView(frame:NSRect(x:0,y:0,width:size.width*scale,height:size.height*scale))
                view.imageScaling = .scaleProportionallyDown
                view.image=image
                preview.accessoryView=view
                preview.addButton(withTitle:"关闭")
                preview.addButton(withTitle:"再次复制")
                NSApp.activate(ignoringOtherApps:true)
                if preview.runModal() == .alertSecondButtonReturn {copyScreenshot(snapshot)}
            } else {source.open(title,details:details,notificationApp:notificationApp)}
        } label:{
            HStack(spacing:PanelGrid.gap) {
                SourceIcon(source:source,size:iconSize).frame(width:PanelGrid.slot)
                content().frame(maxWidth:.infinity,alignment:.leading)
                Image(systemName:source.destination == .detail ? "chevron.right":"arrow.up.right")
                    .font(.system(size:10,weight:.semibold)).foregroundStyle(Color.primary.opacity(hovering ? 0.98:0.5))
            }.padding(.vertical,3).frame(minHeight:30)
                .contentShape(Rectangle())
        }.buttonStyle(QuietButton()).help(snapshot != nil ? "预览截图":source.destination.label)
        .accessibilityHint(snapshot != nil ? "预览截图":source.destination.label)
        .onHover{hovering=$0}
    }
}

func field(_ el:AXUIElement,_ name:String)->CFTypeRef? {
    var value:CFTypeRef?
    AXUIElementCopyAttributeValue(el,name as CFString,&value)
    return value
}
func notificationSources()->[NotificationSource] {
    let known:[String:Set<String>]=[
        "com.tencent.xinWeChat":["微信","wechat","weixin"],
        "com.electron.lark":["飞书","feishu","lark"],
        "com.openai.chat":["chatgpt"],"com.openai.codex":["codex"],
        "com.bytedance.trae":["trae"],"cn.trae.app":["trae","trae cn"],"com.electron.larkInternational":["lark","飞书"]
    ]
    let ws=NSWorkspace.shared
    var urls=known.keys.compactMap{ws.urlForApplication(withBundleIdentifier:$0)}
    urls+=ws.runningApplications.filter{$0.activationPolicy == .regular}.compactMap(\.bundleURL)
    for directory in [URL(fileURLWithPath:"/Applications"),FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")] {
        if let files=try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil) {
            urls+=files.filter{$0.pathExtension=="app"}
        }
    }
    var seen=Set<String>()
    return urls.compactMap {url in
        guard let bundle=Bundle(url:url),let id=bundle.bundleIdentifier,id != "local.flowcloud",seen.insert(id).inserted else {return nil}
        let names=[bundle.localizedInfoDictionary?["CFBundleDisplayName"] as? String,
                   bundle.infoDictionary?["CFBundleDisplayName"] as? String,
                   bundle.localizedInfoDictionary?["CFBundleName"] as? String,
                   bundle.infoDictionary?["CFBundleName"] as? String,
                   FileManager.default.displayName(atPath:url.path).replacingOccurrences(of:".app",with:"")].compactMap{$0}.filter{!$0.isEmpty}
        let aliases=Set(names.map(NotificationSource.normalized)).union(known[id] ?? [])
        return NotificationSource(bundleIdentifier:id,name:names.first ?? url.deletingPathExtension().lastPathComponent,aliases:aliases)
    }
}
func inspectBanners(_ pid:pid_t,sources:[NotificationSource])->[SystemNotice]? {
    let root=AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(root,0.12)
    guard let windows=field(root,"AXWindows") as? [AXUIElement] else {return nil}
    var found=[SystemNotice]()
    let end=Date().addingTimeInterval(0.55)
    func compact(_ node:AXUIElement)->Bool {
        guard let raw=field(node,"AXSize"), CFGetTypeID(raw)==AXValueGetTypeID() else {return false}
        var size=CGSize.zero
        return AXValueGetValue(raw as! AXValue,.cgSize,&size) && (280...640).contains(size.width) && (32...360).contains(size.height)
    }
    func children(_ node:AXUIElement)->[AXUIElement] {
        (field(node,"AXChildren") as? [AXUIElement]) ?? []
    }
    func label(_ node:AXUIElement)->String? {
        for key in ["AXValue","AXTitle","AXDescription"] {
            if let raw=field(node,key) as? String {
                let value=raw.trimmingCharacters(in:.whitespacesAndNewlines)
                if !value.isEmpty {return String(value.prefix(160))}
            }
        }
        return nil
    }
    func excluded(_ node:AXUIElement)->Bool {
        let id=(field(node,"AXIdentifier") as? String ?? "").lowercased()
        return id.contains("history") || id.contains("widget") || id.contains("notificationcenterlist")
    }
    var remaining=360
    for window in windows.prefix(12) {
        var stack=[(window,0)]
        while let (node,depth)=stack.popLast() {
            remaining-=1
            guard remaining>0, Date()<end else {return found.isEmpty ? nil : found}
            if excluded(node) {continue}
            let id=(field(node,"AXIdentifier") as? String ?? "").lowercased()
            // Never scan notification history or widgets as live messages.
            let identified=id.contains("banner") || id.contains("notificationshortlook")
            if !(depth==0 || identified) || !compact(node) {
                if depth<6 {stack.append(contentsOf:children(node).prefix(32).reversed().map{($0,depth+1)})}
                continue
            }
            var nodes=[(node,0)], labels=[String](), metadata=[String]()
            while let (el,level)=nodes.popLast() {
                remaining-=1
                guard remaining>0, Date()<end else {return found.isEmpty ? nil : found}
                if excluded(el) {continue}
                let role=field(el,"AXRole") as? String
                if let identifier=field(el,"AXIdentifier") as? String {metadata.append(String(identifier.prefix(256)))}
                if role=="AXStaticText" || role=="AXHeading" {
                    if labels.count<6,let text=label(el), !labels.contains(text) {labels.append(text)}
                } else if role=="AXImage" {
                    if let text=label(el) {metadata.append(text)}
                }
                if level<10 {nodes.append(contentsOf:children(el).prefix(48).reversed().map{($0,level+1)})}
            }
            if !labels.isEmpty,let source=NotificationSource.resolve(metadata:metadata,headers:labels,sources:sources) {
                let content=labels.filter{!source.aliases.contains(NotificationSource.normalized($0))}
                found.append(SystemNotice(source:source,text:([source.name]+content).joined(separator:" · ")))
            }
        }
    }
    return found
}
func taskSignal(_ pid:pid_t)->ClientSignal {
    let root=AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(root,0.10)
    guard let windows=field(root,"AXWindows") as? [AXUIElement], !windows.isEmpty else{return .limited}
    let end=ProcessInfo.processInfo.systemUptime+0.42
    var count=0
    var seenButton=false
    // Visit the bottom controls first. Never inspect text input or message values.
    for window in windows.prefix(4) {
        var stack=[window]
        while let node=stack.popLast() {
            count+=1
            guard count<750, ProcessInfo.processInfo.systemUptime<end else{return .limited}
            guard let role=field(node,"AXRole") as? String else {continue}
            if role=="AXButton" {
                seenButton=true
                for key in ["AXDescription","AXTitle","AXIdentifier","AXHelp"] {
                    if let value=field(node,key) as? String,ClientSignal.isStop(value) {return .active}
                }
                continue
            }
            if ["AXStaticText","AXTextArea","AXTextField","AXImage","AXLink"].contains(role){continue}
            if let children=field(node,"AXChildren") as? [AXUIElement] {stack.append(contentsOf:children.suffix(200))}
        }
    }
    return seenButton ? .idle:.limited
}

var reading=false, generation=0
var clientMisses=[String:Int]()
var noticeStream=NotificationStream()
var noticeSources=notificationSources()
var checkingBanner=false
let noticeStatus=NSMenuItem(title:"正在检查通知",action:nil,keyEquivalent:"")
func reportNotice(_ state:String) {
    if model.noticeHealth != state {model.noticeHealth=state}
    if noticeStatus.title != state {
        noticeStatus.title=state
        UserDefaults.standard.set(state,forKey:"noticeHealth")
    }
}
func updateBanners(){
    guard model.linked else {reportNotice("第三方通知 · 未连接");return}
    guard AXIsProcessTrusted() else {reportNotice("第三方通知 · 辅助功能待授权");return}
    guard !checkingBanner else {return}
    guard let center=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.notificationcenterui").first?.processIdentifier else {reportNotice("第三方通知 · 未找到通知中心");return}
    checkingBanner=true
    let cycle=generation
    let sources=noticeSources
    DispatchQueue.global(qos:.utility).async {
        let result=inspectBanners(center,sources:sources)
        DispatchQueue.main.async {
            checkingBanner=false
            guard cycle==generation,model.linked,AXIsProcessTrusted() else {return}
            guard let items=result else {reportNotice("第三方通知 · 暂时无法读取横幅");return}
            if !items.isEmpty {reportNotice("第三方通知 · 已检测到横幅")}
            else if noticeStatus.title != "第三方通知 · 已检测到横幅" {reportNotice("第三方通知 · 等待系统横幅")}
            for item in noticeStream.receive(items,now:ProcessInfo.processInfo.systemUptime) {
                model.alert(String(item.text.prefix(90)),Source(.application(item.source.bundleIdentifier)),item.text,notificationKey:item.key)
            }
        }
    }
}
func updateLinks(){
    let authorized=AXIsProcessTrusted()
    if model.trusted != authorized {model.trusted=authorized;generation+=1}
    guard model.linked,authorized else {
        if model.signal != .checking {model.signal = .checking}
        if !model.clients.isEmpty {model.clients=[]}
        noticeStream=NotificationStream();clientMisses.removeAll()
        return
    }
    guard !reading else {return}
    reading=true
    let cycle=generation
    let clients=NSWorkspace.shared.runningApplications.filter {
        !$0.isTerminated && (["com.openai.codex","com.openai.chat","com.bytedance.trae","cn.trae.app"].contains($0.bundleIdentifier ?? "") || ($0.activationPolicy == .regular && $0.localizedName?.lowercased().hasPrefix("trae")==true))
    }.map {($0.bundleIdentifier ?? String($0.processIdentifier),$0.localizedName ?? "客户端",$0.processIdentifier)}
    DispatchQueue.global(qos:.utility).async {
        let states=clients.map{ClientTask(id:$0.0,name:$0.1,signal:taskSignal($0.2))}
        let signals=states.map(\.signal)
        let result:ClientSignal=signals.contains(.active) ? .active : (signals.contains(.idle) ? .idle : (signals.isEmpty ? .missing:.limited))
        DispatchQueue.main.async {
            reading=false
            guard model.linked,AXIsProcessTrusted(),cycle==generation else {return}
            clientMisses=clientMisses.filter{key,_ in states.contains{$0.id==key}}
            let stable=states.map {state -> ClientTask in
                if state.signal == .active {clientMisses[state.id]=0;return state}
                let count=(clientMisses[state.id] ?? 0)+1;clientMisses[state.id]=count
                if count<3,let prior=model.clients.first(where:{$0.id==state.id && $0.signal == .active}) {return prior}
                return state
            }
            if model.clients != stable {model.clients=stable}
            model.hiddenClients.formIntersection(Set(stable.filter{$0.signal == .active}.map(\.id)))
            let signal=stable.contains{$0.signal == .active} ? ClientSignal.active:result
            if model.signal != signal {model.signal=signal}
        }
    }
}
struct NotchSilhouette: Shape {
    func path(in rect:CGRect) -> Path {
        let w=rect.width,h=rect.height,r=min(13,h/2),s:CGFloat=6
        var p=Path()
        p.move(to:.zero)
        p.addQuadCurve(to:CGPoint(x:s,y:s),control:CGPoint(x:s,y:0))
        p.addLine(to:CGPoint(x:s,y:h-r))
        p.addQuadCurve(to:CGPoint(x:s+r,y:h),control:CGPoint(x:s,y:h))
        p.addLine(to:CGPoint(x:w-s-r,y:h))
        p.addQuadCurve(to:CGPoint(x:w-s,y:h-r),control:CGPoint(x:w-s,y:h))
        p.addLine(to:CGPoint(x:w-s,y:s))
        p.addQuadCurve(to:CGPoint(x:w,y:0),control:CGPoint(x:w-s,y:0))
        p.closeSubpath()
        return p
    }
}
struct Wing:View {
    @ObservedObject private var live=liveActivities
    @ObservedObject var m:Monitor
    @ObservedObject private var connections = devicePresentation
    @ObservedObject private var converter = conversionStore
    var body:some View {
        HStack(spacing:0){
            Group {
                if m.showingAppNotice && (m.banner || m.expanded),let latest=m.preview {SourceIcon(source:latest.source,size:20)}
                else if let plan=m.plan {
                    ActivityGlyph(size:20,tint:.white)
                        .overlay(Circle().trim(from:0,to:CGFloat(plan.current)/CGFloat(plan.steps.count))
                        .stroke(.white,style:StrokeStyle(lineWidth:1.6,lineCap:.round)).rotationEffect(.degrees(-90)).padding(-2))
                } else if let report=m.reportedTasks.first {
                    ActivityGlyph(size:20,tint:.white)
                        .overlay(Circle().trim(from:0,to:CGFloat(report.plan.current)/CGFloat(report.plan.steps.count))
                        .stroke(.white,style:StrokeStyle(lineWidth:1.6,lineCap:.round)).rotationEffect(.degrees(-90)).padding(-2))
                } else if m.chat {ActivityGlyph(size:21,tint:.white)}
                else if m.fraction != nil && (!m.task.isEmpty || m.paused == nil) {ActivityGlyph(size:20,tint:.white)}
                else if m.fraction != nil {SourceIcon(source:m.activeSource,size:20)}
                else if converter.busy {ActivityGlyph(size:20,tint:.white)}
                else if m.banner, let latest=m.preview {SourceIcon(source:latest.source,size:20)}
                else if !m.expanded, let event=connections.current {
                    Image(systemName:event.device.symbol).font(.system(size:17,weight:.medium)).foregroundStyle(.white)
                }
                else if m.hasNewContent && m.section == .favorites {
                    Image(systemName:"bookmark.fill").font(.system(size:13,weight:.medium)).foregroundStyle(.white)
                } else if m.hasNewContent && !m.files.isEmpty {
                    Image(systemName:"tray.full.fill").font(.system(size:13,weight:.medium)).foregroundStyle(.white)
                } else if live.music?.playing==true {
                    Image(systemName:"waveform").font(.system(size:15)).foregroundStyle(.white)
                } else if !live.meetings.isEmpty {
                    Image(systemName:"video.fill").font(.system(size:14)).foregroundStyle(.white)
                } else {
                    Image(systemName:m.messages.isEmpty ? "bell.fill":"bell.badge.fill")
                        .symbolRenderingMode(.palette).foregroundStyle(m.messages.isEmpty ? Color.white.opacity(0.76):Color.white,.white)
                        .font(.system(size:12,weight:.medium))
                }
            }.frame(width:44)
            Color.clear.frame(width:m.gap)
            Text(m.showingAppNotice && (m.banner || m.expanded) ? m.power : (m.plan?.countLabel ?? m.reportedTasks.first?.plan.countLabel ?? (m.fraction == nil ? (converter.busy ? "\(converter.pending.count) 项" : (m.hasNewContent && m.shelf && !m.files.isEmpty ? "\(m.files.count) 项" : m.power)) : m.detail)))
                .font(.system(size:11,weight:.medium,design:.rounded)).monospacedDigit()
                .foregroundStyle(Color.white)
                .frame(width:44)
        }.padding(.horizontal,6).frame(height:m.bar).background(.black,in:NotchSilhouette())
        .animation(.easeOut(duration:0.18),value:m.hasActivity)
    }
}
struct QuietButton:ButtonStyle {
    @Environment(\.accessibilityReduceMotion) var reduce
    var filled:Bool=false
    func makeBody(configuration:Configuration)->some View {
        configuration.label.modifier(TextAction(pressed:configuration.isPressed))
    }
}
// Reveal the card from its bottom edge while its top remains behind the cutout.
// Translation uses the live height for alerts, timers and the full history.
struct NotchSlide:ViewModifier,Animatable {
    var progress:CGFloat
    let collapsedWidth:CGFloat
    let expandedWidth:CGFloat
    var animatableData:CGFloat {
        get {progress}
        set {progress=newValue}
    }
    func body(content:Content)->some View {
        let t=min(1.12,max(-0.08,progress))
        let ratio=min(1,max(0.32,collapsedWidth/expandedWidth))
        content
            .visualEffect { item,geometry in
                item.offset(y:-geometry.size.height*(1-min(1,t)))
            }
            .scaleEffect(x:ratio+(1-ratio)*t,y:1,anchor:.top)
            .opacity(min(1,max(0,t*5)))
    }
}
struct Cloud:View {
    @ObservedObject private var live=liveActivities
    @ObservedObject var m:Monitor
    @ObservedObject private var converter = conversionStore
    @ObservedObject private var favorites = favoriteStore
    @ObservedObject private var aesthetics = aestheticStore
    @ObservedObject private var devices = deviceWatcher
    @ObservedObject private var connections = devicePresentation
    @State private var resizeStart: CGFloat?
    @AppStorage("lightAppearance") private var lightAppearance=false
    @Environment(\.accessibilityReduceMotion) var reduce
    @State private var expandedHeight:CGFloat=132
    var motion:Animation {reduce ? .easeOut(duration:0.14):.spring(response:0.52,dampingFraction:0.64,blendDuration:0.08)}
    func row(_ e:Entry) -> some View {
        HStack(spacing:8) {
        JumpRow(source:e.source,title:e.text,details:e.details,snapshot:e.snapshot,notificationApp:e.notificationKey?.bundleIdentifier) {
            VStack(alignment:.leading,spacing:4) {
                Text(e.text).font(.system(size:14,weight:.medium)).lineLimit(1).truncationMode(.middle)
                HStack(spacing:6){
                    Text(e.snapshot != nil ? "预览截图":e.source.destination.label).lineLimit(1)
                    Text(e.time,style:.time).monospacedDigit()
                }.font(.system(size:11)).foregroundStyle(.secondary)
            }
        }
        Button {m.removeNotification(e.id)} label:{Image(systemName:"trash").font(.system(size:11)).foregroundStyle(.secondary)}.buttonStyle(QuietButton()).help("删除通知")
        }
    }
    var heading:some View {
        HStack(spacing:8) {
            Image(systemName:m.section == .favorites ? "bookmark" : (m.shelf ? "tray" : (m.visibleMessages.isEmpty ? (m.hasActivity ? "list.bullet":"bell"):"bell.fill")))
                .font(.system(size:14,weight:.medium)).foregroundStyle(m.visibleMessages.isEmpty ? Color.primary.opacity(0.72):Color.cloudAccent).frame(width:PanelGrid.slot)
            Text(m.section == .favorites ? "我的收藏" : (m.shelf ? "文件暂存" : (m.visibleMessages.isEmpty ? (m.hasActivity ? "任务进度":"暂无新通知"):(m.visibleMessages.first?.source.name ?? "通知")))).font(.system(size:14,weight:.semibold))
            if m.section == .notifications && !m.visibleMessages.isEmpty {
                Text(String(m.visibleMessages.count)).font(.caption).foregroundStyle(.secondary)
                Button("全部清除"){m.clearNotifications()}.buttonStyle(QuietButton()).font(.caption).foregroundStyle(.secondary)
                if let next=m.messages.first(where:{$0.source.group != m.visibleMessages.first?.source.group}) {
                    Button("下一应用"){m.notificationFocus=next.source.group}.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }.padding(.leading,PanelGrid.inset).padding(.trailing,PanelGrid.trailing).frame(height:24)
    }
    var activity:some View {
        VStack(spacing:10) {
            if let plan=m.plan {
                HStack {
                JumpRow(source:Source(plan.destination,"list.bullet"),title:plan.title,details:plan.summary,iconSize:24) {
                    HStack(spacing:8) {
                        stageContent(plan)
                    }
                }.frame(minHeight:38)
                Button {try? FileManager.default.removeItem(at:m.planFile);m.plan=nil;m.lastSnapshot=nil} label:{Image(systemName:"trash")}.buttonStyle(QuietButton()).foregroundStyle(.secondary).help("删除任务")
                }
            }
            ForEach(m.reportedTasks) {task in
                HStack {
                    JumpRow(source:Source(task.plan.destination,"list.bullet"),title:task.client+" · "+task.plan.title,details:task.plan.summary,iconSize:24) {
                        stageContent(task.plan,client:task.client)
                    }
                    Button {m.removeReportedTask(task)} label:{Image(systemName:"trash")}.buttonStyle(QuietButton()).foregroundStyle(.secondary)
                }
            }
            ForEach(m.clients.filter{client in client.signal == .active && !m.hiddenClients.contains(client.id) && !m.reportedTasks.contains(where:{task in task.client.lowercased()==client.name.lowercased() || (task.client=="TRAE" && client.name.lowercased().hasPrefix("trae"))})}) {client in
                HStack {
                JumpRow(source:Source(.application(client.id)),title:client.name,iconSize:26) {
                    HStack(spacing:6) {
                        Text(client.name)
                        Spacer(minLength:4)
                        ActivityGlyph(size:16,active:m.expanded)
                        taskTag("处理中")
                    }
                }
                Button {m.hiddenClients.insert(client.id)} label:{Image(systemName:"trash")}.buttonStyle(QuietButton()).foregroundStyle(.secondary)
                }
            }
            if m.fraction != nil {
                HStack {
                    JumpRow(source:m.activeSource,title:m.title,details:m.task.isEmpty ? "本轮专注剩余 "+m.detail:m.title+" · "+m.detail,iconSize:26) {
                        HStack(spacing:8) {
                            Text(m.title).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength:4)
                            ActivityGlyph(size:16,active:m.expanded && (!m.task.isEmpty || m.paused == nil))
                            taskTag(m.detail)
                        }
                    }
                    if !m.task.isEmpty {
                        Button("清除"){m.task=""; try? "clear".write(to:input,atomically:true,encoding:.utf8);m.refresh()}.buttonStyle(.plain)
                    }
                }
            }
            if !m.task.isEmpty && (m.deadline != nil || m.paused != nil) {
                JumpRow(source:Source(.detail,"timer",.orange),title:m.paused == nil ? "专注中":"已暂停",details:"本轮专注剩余 "+m.focusDetail,iconSize:26) {
                    HStack {
                        Text(m.paused == nil ? "专注中":"已暂停")
                        Spacer()
                        taskTag(m.focusDetail)
                    }
                }
            }
        }.font(.system(size:12,weight:.medium)).padding(.leading,PanelGrid.inset).padding(.trailing,PanelGrid.trailing)
    }
    func taskTag(_ text:String)->some View {
        Text(text).font(.system(size:10,weight:.medium)).monospacedDigit().lineLimit(1)
            .foregroundStyle(Color.cloudAccent)
    }
    func stageContent(_ plan:StagePlan,client:String="")->some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Text(plan.title).font(.system(size:12,weight:.medium)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength:8)
                taskTag(plan.countLabel)
            }
            Text((client.isEmpty ? "":client+" · ")+plan.steps[min(plan.current,plan.steps.count-1)])
                .font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1)
            HStack(spacing:3) {
                ForEach(plan.steps.indices,id:\.self) {i in
                    Capsule().fill(i<plan.current ? Color.cloudAccent:i==plan.current ? Color.cloudAccent.opacity(0.5):Color.primary.opacity(0.10)).frame(height:2)
                }
            }.accessibilityLabel("已完成 \(plan.current) 步，共 \(plan.steps.count) 步")
        }.padding(.vertical,6)
    }
    var footer:some View {
        HStack(spacing:m.contentWidth<400 ? 4:10) {
            Button {capture(false)} label:{HStack(spacing:8){Image(systemName:"viewfinder").frame(width:m.contentWidth<400 ? 18:PanelGrid.slot);Text("截图")}}.help("选区截图 · ⌥⌘S")
            Button {capture(true)} label:{HStack(spacing:8){Image(systemName:"record.circle").frame(width:m.contentWidth<400 ? 18:PanelGrid.slot);Text("录屏")}}.help("选区录屏 · ⌥⌘R")
            Button(action:m.toggle) {
                HStack(spacing:8) {
                    Image(systemName:m.deadline != nil ? "pause.fill":(m.paused != nil ? "play.fill":"timer")).frame(width:m.contentWidth<400 ? 18:PanelGrid.slot)
                    Text(m.deadline != nil || m.paused != nil ? m.focusDetail : "专注").monospacedDigit()
                }
                    .frame(height:26).contentShape(Rectangle())
            }.help(m.deadline != nil ? "暂停专注":(m.paused != nil ? "继续专注":"专注 25 分钟"))
            if m.deadline != nil || m.paused != nil {
                Button {m.deadline=nil;m.paused=nil;m.refresh()} label:{Image(systemName:"stop.fill")}.help("结束专注")
            }
            Spacer()
            Button {withAnimation(reduce ? nil:.spring(response:0.38,dampingFraction:0.6)) {lightAppearance.toggle()}} label: {
                Image(systemName:lightAppearance ? "sun.max":"moon").contentTransition(.symbolEffect(.replace)).frame(width:24,height:28)
            }.help(lightAppearance ? "切换暗色":"切换亮色").accessibilityLabel("切换亮暗模式")
            Button {actions.bridge()} label:{Image(systemName:"link").frame(width:24,height:28)}.help(m.connectionLabel+" · 管理通知连接").accessibilityLabel("管理通知连接")
            Button {NSApp.terminate(nil)} label:{Image(systemName:"power").frame(width:24,height:28)}.help("退出流体云").accessibilityLabel("退出流体云")
        }.font(.system(size:12,weight:.medium)).foregroundStyle(Color.primary.opacity(0.60)).buttonStyle(QuietButton()).frame(height:34)
    }
    var sections:some View {
        FluidTabs(selection:$m.section).frame(maxWidth:.infinity)
    }
    var shelfContent:some View {
        VStack(spacing:8) {
            if m.files.isEmpty {
                VStack(spacing:7) {
                    Image(systemName:m.dragTarget ? "tray.and.arrow.down.fill":"tray.and.arrow.down")
                        .font(.system(size:26,weight:.light)).foregroundStyle(Color.cloudAccent)
                        .symbolEffect(.bounce,value:m.dragTarget && !reduce)
                    Text(m.dragTarget ? "松手暂存":"拖入文件")
                        .font(.system(size:13,weight:.medium))
                }.frame(maxWidth:.infinity).frame(height:110)
            } else {
                ScrollView {
                    LazyVGrid(columns:[GridItem(.flexible(),spacing:6),GridItem(.flexible(),spacing:6)],spacing:6) {
                        ForEach(m.files,id:\.self) {url in
                            Button {Source(.file(url),"doc").open(url.lastPathComponent)} label:{
                                HStack(spacing:8) {
                                    Image(nsImage:NSWorkspace.shared.icon(forFile:url.path)).resizable().frame(width:26,height:26)
                                    VStack(alignment:.leading,spacing:3) {
                                        Text(url.lastPathComponent).font(.system(size:11,weight:.medium)).lineLimit(1).truncationMode(.middle)
                                        Text("拖出使用").font(.system(size:10)).foregroundStyle(Color.primary.opacity(0.48))
                                    }
                                    Spacer(minLength:0)
                                }.padding(.horizontal,9).frame(height:50).frame(maxWidth:.infinity,alignment:.leading)
                                    .background(Color.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:12,style:.continuous))
                                    .contentShape(RoundedRectangle(cornerRadius:12))
                            }.buttonStyle(QuietButton())
                                .onDrag {
                                    let provider=NSItemProvider()
                                    provider.registerDataRepresentation(forTypeIdentifier:UTType.fileURL.identifier,visibility:.all) {complete in
                                        complete(url.dataRepresentation,nil)
                                        return nil
                                    }
                                    return provider
                                }
                                .contextMenu {
                                    Button("在访达中显示"){NSWorkspace.shared.activateFileViewerSelecting([url])}
                                    Button("移除暂存"){m.files.removeAll{$0==url};m.fileFeedback=""}
                                }
                                .help(url.lastPathComponent+" · 拖出使用，右键移除")
                        }
                    }
                }.frame(height:CGFloat(min(2,(m.files.count+1)/2))*56-6).scrollBounceBehavior(.basedOnSize).thinScrollBar()
            }
            if !m.files.isEmpty {
                HStack {
                    Text("\(m.files.count) 项").monospacedDigit()
                    Spacer()
                    Button("清空"){m.files.removeAll();m.fileFeedback=""}.buttonStyle(.plain).help("只移除暂存引用，保留原文件")
                }.font(.system(size:10)).foregroundStyle(Color.primary.opacity(0.48))
            }
            if !m.fileFeedback.isEmpty && !m.fileFeedback.hasPrefix("已暂存") {
                Text(m.fileFeedback).font(.system(size:10)).foregroundStyle(Color.primary.opacity(0.6)).frame(maxWidth:.infinity,alignment:.leading)
            }
        }.padding(12)
            .background(RoundedRectangle(cornerRadius:18,style:.continuous).fill(Color.cloudAccent.opacity(m.dragTarget ? 0.12 : 0.035)))
            .overlay {
                if m.files.isEmpty || m.dragTarget {
                    RoundedRectangle(cornerRadius:18,style:.continuous).strokeBorder(Color.cloudAccent.opacity(m.dragTarget ? 0.6:0.22),style:StrokeStyle(lineWidth:1,dash:[4,5])).allowsHitTesting(false)
                }
            }
            .animation(motion,value:m.dragTarget)
    }
    var notificationContent:some View {
        VStack(spacing:14) {
                HStack {
                    Button {actions.bridge()} label:{Text(m.noticeHealth.replacingOccurrences(of:"第三方通知 · ",with:""))}.buttonStyle(QuietButton())
                    Spacer(minLength:4)
                    if !m.messages.isEmpty {Text("\(m.messages.count) 条").monospacedDigit()}
                }.font(.system(size:10)).foregroundStyle(.secondary)
                if m.hasActivity { activity }
                if live.music != nil || !live.meetings.isEmpty || !live.musicHealth.isEmpty || !live.meetingHealth.isEmpty {LiveActivityView(watcher:live)}
                if !converter.pending.isEmpty {
                    VStack(spacing:10) {
                        ForEach(converter.pending) {job in
                            Button {
                                converter.select(job.id)
                                m.section = .conversion
                            } label: {
                                HStack(spacing:8) {
                                    Image(systemName:"arrow.triangle.2.circlepath").foregroundStyle(Color.cloudAccent).frame(width:PanelGrid.slot)
                                    Text(job.source.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength:4)
                                    taskTag(job.status.rawValue+" · "+job.target.label)
                                    Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold)).foregroundStyle(Color.primary.opacity(0.5))
                                }.frame(minHeight:38).contentShape(Rectangle())
                            }.buttonStyle(QuietButton())
                        }
                    }.font(.system(size:12,weight:.medium)).padding(.leading,PanelGrid.inset).padding(.trailing,PanelGrid.trailing)
                }
                if !devices.connected.isEmpty {
                    VStack(spacing:6) {
                        ForEach(devices.connected) {device in
                            DeviceBadge(device:device)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
                if !m.visibleMessages.isEmpty {
                    if Set(m.messages.map{$0.source.group}).count>1 {
                        ScrollView(.horizontal) {
                            HStack(spacing:16) {
                                ForEach(Array(Set(m.messages.map{$0.source.group})).sorted(),id:\.self) {id in
                                    let entry=m.messages.first{$0.source.group==id}
                                    Button {m.notificationFocus=id} label:{Text((entry?.source.name ?? "通知")+" \(m.messages.filter{$0.source.group==id}.count)").foregroundStyle(m.visibleMessages.first?.source.group==id ? Color.cloudAccent:Color.secondary)}.buttonStyle(QuietButton())
                                }
                            }.font(.system(size:11))
                        }.scrollIndicators(.hidden).frame(height:22)
                    }
                    heading
                    VStack(spacing:8) {
                        ForEach(m.visibleMessages){entry in
                            row(entry).frame(height:56)
                        }
                    }.padding(.leading,PanelGrid.inset).padding(.trailing,PanelGrid.trailing)
                } else if !m.hasActivity && converter.pending.isEmpty && devices.connected.isEmpty && live.music==nil && live.meetings.isEmpty {
                    VStack(spacing:9) {
                        Image(systemName:"bell").font(.system(size:24,weight:.light)).foregroundStyle(Color.primary.opacity(0.4))
                        Text("暂无通知").font(.system(size:12)).foregroundStyle(Color.primary.opacity(0.55))
                    }.frame(maxWidth:.infinity).frame(height:82)
                }
        }
    }
    var content:some View {
        VStack(spacing:16) {
            sections
            if m.section == .conversion {ConversionView(store:converter,owner:flowPanel,interacting:Binding(get:{m.favoriteInteraction},set:{m.favoriteInteraction=$0}),dropping:m.dragTarget)}
            else if m.section == .aesthetics {AestheticsView(store:aesthetics,owner:flowPanel,requestKeyboard:{NSApp.activate(ignoringOtherApps:true);flowPanel.makeKeyAndOrderFront(nil)},interacting:Binding(get:{m.favoriteInteraction},set:{m.favoriteInteraction=$0}),dropping:m.dragTarget)}
            else if m.section == .favorites {FavoritesView(store:favorites,interacting:Binding(get:{m.favoriteInteraction},set:{m.favoriteInteraction=$0}),requestKeyboard:{NSApp.activate(ignoringOtherApps:true);flowPanel.makeKeyAndOrderFront(nil)},owner:flowPanel)}
            else if m.shelf {shelfContent}
            else {CompactScrollView {notificationContent}}
            footer
        }.padding(.horizontal,24).padding(.top,16).padding(.bottom,20)
        .animation(motion,value:m.messages.count)
        .animation(motion,value:m.hasActivity)
        .animation(motion,value:m.files.count)
    }
    func resizeEdge(_ leading:Bool)->some View {
        Color.clear.frame(width:8).contentShape(Rectangle())
            .onHover {over in if over {NSCursor.resizeLeftRight.push()} else {NSCursor.pop()}}
            .gesture(DragGesture(minimumDistance:1).onChanged {value in
                if resizeStart == nil {resizeStart=m.contentWidth}
                m.resizing=true
                m.preferredWidth=min(m.maximumWidth,max(340,(resizeStart ?? m.contentWidth)+(leading ? -2:2)*value.translation.width))
            }.onEnded {_ in resizeStart=nil;m.resizing=false})
            .help("拖动调整宽度")
    }
    var body:some View {
        let width=m.expanded ? m.contentWidth:m.previewWidth
        let showingDevice=connections.current != nil && !m.expanded && !m.banner
        ZStack(alignment:.top) {
            Color.clear
            // One surface stays alive through banner, expansion and rapid reversals.
            ZStack(alignment:.top) {
                content.frame(width:m.contentWidth).fixedSize(horizontal:false,vertical:true)
                    .onGeometryChange(for:CGFloat.self){$0.size.height} action:{expandedHeight=$0}
                    .opacity(m.expanded ? 1:0)
                    .blur(radius:reduce || m.expanded ? 0:3)
                    .offset(y:reduce || m.expanded ? 0:6)
                    .allowsHitTesting(m.expanded)
                    .accessibilityHidden(!m.expanded)
                if showingDevice,let event=connections.current {
                    Button {Source(.bluetooth).open(event.device.name)} label:{
                        DeviceConnectionView(event:event).frame(width:m.previewWidth)
                    }.buttonStyle(.plain).id(event.id)
                } else if let e=m.preview {
                    Button {e.source.open(e.text,details:e.details,notificationApp:e.notificationKey?.bundleIdentifier)} label:{
                        HStack(spacing:8) {
                            SourceIcon(source:e.source,size:20)
                            Text(e.text).font(.system(size:12,weight:.medium)).lineLimit(1).truncationMode(.tail)
                            Spacer(minLength:0)
                            Image(systemName:"chevron.right").font(.system(size:9,weight:.semibold)).foregroundStyle(.secondary)
                        }.padding(.horizontal,16).padding(.top,8).frame(width:m.previewWidth,height:44)
                    }.buttonStyle(.plain)
                        .opacity(m.expanded ? 0:1).allowsHitTesting(!m.expanded && m.banner)
                        .accessibilityHidden(m.expanded || !m.banner)
                }
            }.frame(width:width,height:m.expanded ? expandedHeight:(showingDevice ? DevicePresentation.height:44),alignment:.top)
                .modifier(LiquidSurface(neckWidth:m.neckWidth))
                .overlay(alignment:.leading){if m.expanded {resizeEdge(true)}}
                .overlay(alignment:.trailing){if m.expanded {resizeEdge(false)}}
                .onGeometryChange(for:CGFloat.self){$0.size.height} action:{m.surfaceHeight=$0}
                .onDrop(of:[UTType.fileURL.identifier,UTType.url.identifier,UTType.plainText.identifier,UTType.image.identifier],delegate:FileDrop(m:m))
                .modifier(NotchSlide(progress:reduce ? 1:(m.expanded || m.banner || showingDevice ? 1:0),collapsedWidth:m.triggerWidth,expandedWidth:width))
                .opacity(reduce && !m.expanded && !m.banner && !showingDevice ? 0:1)
                .allowsHitTesting(m.expanded || m.banner || showingDevice)
                .accessibilityHidden(!m.expanded && !m.banner && !showingDevice)
        }

        .padding(.top,8)
        .clipped()
        .animation(motion,value:m.expanded)
        .animation(motion,value:m.banner)
        .animation(motion,value:connections.current?.id)
        .animation(reduce ? .easeOut(duration:0.12):.spring(response:0.42,dampingFraction:0.72),value:expandedHeight)
        .animation(reduce || m.resizing ? nil:motion,value:m.contentWidth)
        .onChange(of:m.contentWidth){positionPanel()}
        .onChange(of:m.expanded){if !m.expanded {m.favoriteInteraction=false;flowPanel.resignKey()}}
        .onAppear {flowPanel.appearance=NSAppearance(named:lightAppearance ? .aqua:.darkAqua)}
        .onChange(of:lightAppearance) {flowPanel.appearance=NSAppearance(named:lightAppearance ? .aqua:.darkAqua)}
        .environment(\.colorScheme,lightAppearance ? .light:.dark)
        .foregroundStyle(.primary)
        .padding(.top,10)
        .frame(width:m.windowWidth,height:PanelGrid.canvasHeight,alignment:.top)
        .overlay(alignment:.top) {
            if !m.expanded {
                Button { actions.clicked() } label: {
                    Color.black.opacity(0.01).frame(width:m.triggerWidth,height:10).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("展开流体云")
                 .accessibilityValue(m.plan.map { $0.title+" "+$0.countLabel+" "+$0.steps[$0.current] } ?? (m.chat ? (m.clients.first{$0.signal == .active}?.name ?? "客户端")+" 正在处理" : "通知，电量 "+m.power))
            }
        }
    }
}

struct FileDrop:DropDelegate {
    let m:Monitor
    func validateDrop(info:DropInfo)->Bool {
        !m.busy && !dialogActive && info.hasItemsConforming(to:m.section == .conversion ? [UTType.fileURL.identifier]:[UTType.fileURL.identifier,UTType.url.identifier,UTType.plainText.identifier,UTType.image.identifier])
    }
    func dropEntered(info:DropInfo) {
        let files=info.hasItemsConforming(to:[UTType.fileURL.identifier])
        m.section=DropRouting.destination(m.section,file:files,image:info.hasItemsConforming(to:[UTType.image.identifier]))
        m.dragTarget=true
        interaction.open(now:ProcessInfo.processInfo.systemUptime,allowance:3)
        expand(true)
    }
    func dropExited(info:DropInfo) {m.dragTarget=false}
    func dropUpdated(info:DropInfo)->DropProposal? {DropProposal(operation:.copy)}
    func performDrop(info:DropInfo)->Bool {
        m.dragTarget=false
        guard validateDrop(info:info) else {return false}
        if m.section == .aesthetics,!info.hasItemsConforming(to:[UTType.fileURL.identifier,UTType.url.identifier,UTType.plainText.identifier]),info.hasItemsConforming(to:[UTType.image.identifier]) {
            let providers=info.itemProviders(for:[UTType.image.identifier])
            for provider in providers.prefix(8) {
                guard let type=provider.registeredTypeIdentifiers.first(where:{UTType($0)?.conforms(to:.image)==true}) else {continue}
                provider.loadDataRepresentation(forTypeIdentifier:type) {data,_ in
                    DispatchQueue.main.async {if let data {aestheticStore.importImage(data)} else {aestheticStore.feedback="未能读取图片"}}
                }
            }
            return !providers.isEmpty
        }
        if !info.hasItemsConforming(to:[UTType.fileURL.identifier]) {
            let collectingImages=m.section == .aesthetics
            let providers=info.itemProviders(for:[UTType.url.identifier,UTType.plainText.identifier])
            for provider in providers.prefix(8) {
                let type=provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) ? UTType.url.identifier:UTType.plainText.identifier
                provider.loadItem(forTypeIdentifier:type,options:nil) {item,_ in
                    let text=(item as? URL)?.absoluteString ?? (item as? String) ?? (item as? Data).flatMap{String(data:$0,encoding:.utf8)}
                    DispatchQueue.main.async {
                        if let text {if collectingImages {aestheticStore.add(text)} else {_ = favoriteStore.add(text)}}
                        else {if collectingImages {aestheticStore.feedback="未能读取图片链接"} else {favoriteStore.feedback="未能读取内容，请粘贴后收藏"}}
                    }
                }
            }
            return !providers.isEmpty
        }
        let providers=info.itemProviders(for:[UTType.fileURL.identifier])
        let converting=m.section == .conversion
        let collectingImages=m.section == .aesthetics
        for provider in providers.prefix(converting ? 20:8) {
            provider.loadDataRepresentation(forTypeIdentifier:UTType.fileURL.identifier) {data,error in
                DispatchQueue.main.async {
                    guard let data,let url=URL(dataRepresentation:data,relativeTo:nil),url.isFileURL else {
                        m.fileFeedback="未能读取文件，请重新拖入"
                        return
                    }
                    if converting {conversionStore.add([url])}
                    else if collectingImages {aestheticStore.importFile(url)}
                    else {m.stash([url])}
                }
            }
        }
        return !providers.isEmpty
    }
}
final class MenuActions: NSObject {
    @objc func bridge() {
        dialogActive=true
        defer { dialogActive=false }
        let dialog=NSAlert()
        let hasAccess=AXIsProcessTrusted()
        let connected=model.linked && hasAccess
        dialog.messageText = connected ? "管理通知和任务" : "连接通知与任务状态"
        dialog.informativeText = "开启辅助功能后，可读取微信、飞书等应用的系统横幅，以及 TRAE / Codex / ChatGPT 的任务按钮状态。真实步骤需由任务上报，内容仅保存在本机。"
        dialog.addButton(withTitle:connected ? "断开连接":(model.linked ? "打开辅助功能设置":"开启并检查权限"))
        dialog.addButton(withTitle:"取消")
        if model.linked && !AXIsProcessTrusted(){dialog.addButton(withTitle:"断开连接")}
        fold()
        NSApp.activate(ignoringOtherApps:true)
        let result=dialog.runModal()
        guard result == .alertFirstButtonReturn || result == .alertThirdButtonReturn else {return}
        generation+=1
        model.linked = result == .alertFirstButtonReturn && !connected
        UserDefaults.standard.set(model.linked,forKey:"connectApps")
        if model.linked {
            if !AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt":true] as CFDictionary),
                let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        } else { model.messages=[];model.notificationFocus=nil;model.pendingVisit=nil;model.banner=false;model.signal = .checking;noticeStream=NotificationStream() }
    }
    @objc func hitNotch(){
        let r=hitPanel.frame
        if let event=NSApp.currentEvent, event.type == .leftMouseUp,
           NSEvent.mouseLocation.x<r.minX+50 {
            if model.showingAppNotice,let notice=model.preview {
                notice.source.open(notice.text,details:notice.details,notificationApp:notice.notificationKey?.bundleIdentifier)
                return
            }
            if let plan=model.plan {
                Source(plan.destination,"list.bullet").open(plan.title,details:plan.summary)
                return
            }
            if let report=model.reportedTasks.first {
                Source(report.plan.destination,"list.bullet").open(report.plan.title,details:report.plan.summary)
                return
            }
            if model.chat,let client=model.clients.first(where:{$0.signal == .active}) {Source(.application(client.id)).open(client.name);return}
            if model.fraction != nil {
                model.activeSource.open(model.title,details:model.title+" · "+model.detail)
                return
            }
        }
        clicked()
    }
    @objc func clicked(){
        guard !model.busy else {return}
        if model.expanded && !interaction.openedByHover {fold();return}
        interaction.open(now:ProcessInfo.processInfo.systemUptime,allowance:2)
        expand(true)
    }
    @objc func quickPanel() {
        guard !model.busy else { return }
        if !hidden && model.expanded { fold(); return }
        hidden = false
        interaction.open(now:ProcessInfo.processInfo.systemUptime,allowance:3)
        showPanel()
        expand(true)
    }
    @objc func togglePanel() {
        hidden.toggle()
        if hidden { fold(); hitPanel.orderOut(nil); flowPanel.orderOut(nil) } else { showPanel() }
    }
    @objc func testNotice() {
        hidden=false
        fold()
        showPanel()
        model.alert("流体云 · 横幅展示测试",Source(.detail,"bell.fill"),"此测试仅验证浮窗显示，不代表已收到第三方通知。",ephemeral:true)
    }
    @objc func previewHeadphones() {
        hidden=false
        fold()
        showPanel()
        devicePresentation.enqueue(ConnectedDevice(id:"preview",name:"耳机动效预览",symbol:"airpodspro"),connected:true,preview:true)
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
menu.insertItem(noticeStatus,at:0)
menu.insertItem(withTitle:"管理通知连接…",action:#selector(MenuActions.bridge),keyEquivalent:"",at:1).target=actions
menu.insertItem(withTitle:"测试刘海横幅",action:#selector(MenuActions.testNotice),keyEquivalent:"",at:2).target=actions
menu.insertItem(withTitle:"预览耳机动效",action:#selector(MenuActions.previewHeadphones),keyEquivalent:"",at:3).target=actions
status.menu = menu
updateBanners()
Timer.scheduledTimer(withTimeInterval:0.4,repeats:true){_ in updateBanners()}
try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
model.refresh()
// A completed job on disk is not a new notification after relaunch.
model.messages.removeAll()
model.banner=false
registerKeys()
let shortcut = model.unavailable.contains(3) ? "快捷键不可用" : "⌥⌘F"
menu.insertItem(withTitle:"展开或收起面板    " + shortcut, action:#selector(MenuActions.quickPanel), keyEquivalent:"", at:0).target = actions
flowPanel.isOpaque = false
flowPanel.acceptsInput = true
flowPanel.backgroundColor = .clear
flowPanel.hasShadow = false
flowPanel.level = NSWindow.Level(rawValue:NSWindow.Level.mainMenu.rawValue+2)
flowPanel.hidesOnDeactivate = false
flowPanel.collectionBehavior = [.canJoinAllSpaces,.canJoinAllApplications,.fullScreenAuxiliary,.stationary,.ignoresCycle]
let host = NSHostingView(rootView:Cloud(m:model))
host.sizingOptions = []
flowPanel.contentView = host
hitPanel.isOpaque=false
hitPanel.backgroundColor = NSColor.black.withAlphaComponent(0.015)
hitPanel.hasShadow=false
hitPanel.hidesOnDeactivate=false
hitPanel.collectionBehavior=flowPanel.collectionBehavior
hitPanel.level=NSWindow.Level(rawValue:flowPanel.level.rawValue+1)
let trigger=Trigger(title:"",target:actions,action:#selector(MenuActions.hitNotch))
trigger.isBordered=false
trigger.registerForDraggedTypes([.fileURL,.URL,.string])
trigger.setAccessibilityLabel("流体云 · 悬停或点按展开")
let wingHost=NSHostingView(rootView:Wing(m:model))
wingHost.sizingOptions=[]
hitPanel.contentView=wingHost
trigger.autoresizingMask=[.width,.height]
trigger.frame=wingHost.bounds
(trigger.cell as? NSButtonCell)?.highlightsBy=[]
wingHost.addSubview(trigger)
func positionPanel() {
    guard let screen = NSScreen.screens.first(where:{$0.safeAreaInsets.top > 0}) ?? NSScreen.screens.first else { return }
    model.maximumWidth=min(720,screen.visibleFrame.width-64)
    model.bar = screen.safeAreaInsets.top > 0 ? screen.safeAreaInsets.top : 24
    model.gap = max(0,(screen.auxiliaryTopRightArea?.minX ?? 0)-(screen.auxiliaryTopLeftArea?.maxX ?? 0))
    hitPanel.setFrame(NSRect(x:screen.frame.midX-model.triggerWidth/2,y:screen.frame.maxY-model.bar,width:model.triggerWidth,height:model.bar),display:true)
    trigger.frame=wingHost.bounds
    flowPanel.setFrame(NSRect(x:screen.frame.midX-model.windowWidth/2,y:screen.frame.maxY-model.bar+10-PanelGrid.canvasHeight,width:model.windowWidth,height:PanelGrid.canvasHeight),display:true)
}
positionPanel()
track()
showPanel()
NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main){_ in restoreOverlay()}
NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.activeSpaceDidChangeNotification,object:nil,queue:.main){_ in restoreOverlay()}
for event in [NSWorkspace.didMountNotification,NSWorkspace.didUnmountNotification] {
    NSWorkspace.shared.notificationCenter.addObserver(forName:event,object:nil,queue:.main){ note in
        guard let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else {return}
        model.alert((event == NSWorkspace.didMountNotification ? "已连接磁盘 " : "已推出磁盘 ") + url.lastPathComponent,Source(event == NSWorkspace.didMountNotification ? .file(url) : .detail,"externaldrive.fill",.blue),"磁盘已推出。",ephemeral:true)
        model.refresh()
    }
}
NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main){_ in restoreOverlay()}
NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main){note in
    guard let running=note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
          let id=running.bundleIdentifier else {return}
    model.finishVisit(id)
    hoverContext.browser=HoverPolicy.browser(id)
    restoreOverlay()
}
NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didLaunchApplicationNotification,object:nil,queue:.main){_ in
    noticeSources=notificationSources()
}
let taskReports=TaskReports {reports,completed in
    if model.reportedTasks != reports {model.reportedTasks=reports}
    for task in completed {model.alert(task.client+" · "+task.plan.title+" 已完成",Source(task.plan.destination,"checkmark.circle"),task.plan.summary)}
}
model.onTaskDismiss={taskReports.dismiss($0)}
Timer.scheduledTimer(withTimeInterval:1,repeats:true){_ in model.refresh(); updateLinks();taskReports.scan() }
liveActivities.refresh()
let liveTimer=Timer(timeInterval:2,repeats:true){_ in liveActivities.refresh()}
RunLoop.main.add(liveTimer,forMode:.common)
deviceWatcher.onChange={device,connected in
    devicePresentation.enqueue(device,connected:connected)
}
deviceWatcher.refresh()
let deviceTimer=Timer(timeInterval:2,repeats:true){_ in deviceWatcher.refresh()}
RunLoop.main.add(deviceTimer,forMode:.common)
let trackingTimer=Timer(timeInterval:0.025,repeats:true){_ in
    track()
}
RunLoop.main.add(trackingTimer,forMode:.common)
hoverContext.refresh()
let contextTimer=Timer(timeInterval:0.15,repeats:true){_ in hoverContext.refresh()}
RunLoop.main.add(contextTimer,forMode:.common)
app.run()
