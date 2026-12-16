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
enum Destination: Equatable, Codable {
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
struct NotificationKey:Hashable, Codable {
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
enum AutomaticTaskStatus:String {
    case active, completed, waiting, failed, interrupted, unknown
    var label:String {
        switch self {
        case .active:return "进行中"
        case .completed:return "已完成"
        case .waiting:return "待处理"
        case .failed:return "失败"
        case .interrupted:return "已中断"
        case .unknown:return "未提供状态"
        }
    }
    static func parse(_ text:String)->Self? {
        switch text.trimmingCharacters(in:.whitespacesAndNewlines).lowercased() {
        case "进行中","正在处理","处理中","running","in_progress","in progress":return .active
        case "任务完成","已完成","completed","complete":return .completed
        case "待处理","等待中","pending","queued":return .waiting
        case "失败","failed","error":return .failed
        case "已中断","已取消","cancelled","canceled","interrupted":return .interrupted
        default:return nil
        }
    }
}
struct AutomaticTaskStep:Equatable {
    let title:String
    let status:AutomaticTaskStatus
}
struct AutomaticTask:Identifiable,Equatable {
    let id:String
    let bundleIdentifier:String
    let client:String
    var title:String
    var status:AutomaticTaskStatus
    var steps=[AutomaticTaskStep]()
    var destination:Destination
    var completedSteps:Int {steps.filter{$0.status == .completed}.count}
    var currentStep:String? {status == .active ? steps.first{$0.status == .active}?.title:nil}
    var summary:String {
        ([client+" · "+status.label]+steps.map{step in
            (step.status == .completed ? "✓ ":step.status == .active ? "→ ":"    ")+step.title+" · "+step.status.label
        }).joined(separator:"\n")
    }
}
enum PanelSection { case notifications, shelf, favorites, aesthetics, conversion }
final class Monitor: ObservableObject {
    private let historyURL:URL?
    init(historyURL:URL?=nil) {
        self.historyURL=historyURL
        if let historyURL,let data=try? Data(contentsOf:historyURL),let saved=try? JSONDecoder().decode([SavedNotice].self,from:data) {
            messages=saved.map(\.entry).filter{Date().timeIntervalSince($0.time)<=7*86400}.sorted{$0.time>$1.time}
        }
    }
    func saveHistory() {
        guard let historyURL,let data=try? JSONEncoder().encode(messages.map(SavedNotice.init)) else {return}
        do {try FileManager.default.createDirectory(at:historyURL.deletingLastPathComponent(),withIntermediateDirectories:true);try data.write(to:historyURL,options:.atomic)}
        catch {noticeHealth="通知记录保存失败"}
    }
    func pruneHistory(now:Date=Date()) {
        guard messages.contains(where:{now.timeIntervalSince($0.time)>7*86400}) else {return}
        messages.removeAll{now.timeIntervalSince($0.time)>7*86400}
        saveHistory()
    }
    @Published var expanded = false {didSet {if expanded {pendingBanners.removeAll()}}}
    @Published var section: PanelSection = .notifications
    var contentUntil=Date.distantPast
    var hasNewContent:Bool {Date()<contentUntil}
    func receivedContent(_ section:PanelSection,now:Date=Date()) {
        self.section=section
        contentUntil=now.addingTimeInterval(5)
    }
    func resetSection(now:Date=Date()) {
        if !expanded && now>=contentUntil && section != .notifications && section != .conversion {section = .notifications}
    }
    @Published var preferredWidth: CGFloat?
    @Published var maximumWidth: CGFloat = 720
    var resizing = false
    var contentWidth: CGFloat {
        return min(maximumWidth,max(340,preferredWidth ?? 600))
    }
    var windowWidth: CGFloat { contentWidth + 46 }
    var shelf: Bool {
        get { section == .shelf }
        set { section = newValue ? .shelf : .notifications }
    }
    @Published var files: [URL] = [] {didSet {onFilesChange?(files)}}
    var onFilesChange:(([URL])->Void)?
    @Published var fileFeedback = ""
    @Published var dragTarget = false
    var favoriteInteraction = false
    var popupTracking=false
    var searchInteraction=false
    @Published var bar: CGFloat = 32
    @Published var gap: CGFloat = 180
    @Published var messages: [Entry] = []
    @Published var linked=(UserDefaults.standard.object(forKey:"connectApps") as? Bool) ?? true
    @Published var notificationFocus:String?
    @Published var activityFocus:String?
    var compactApplications:[String] {
        var seen=Set<String>()
        return automaticTasks.filter{$0.status == .active || $0.status == .waiting}.map(\.bundleIdentifier).filter{seen.insert($0).inserted}
    }
    var visibleMessages:[Entry] {
        guard let notificationFocus else {return messages}
        return messages.filter{$0.source.group==notificationFocus}
    }
    var showingAppNotice:Bool {preview?.notificationKey != nil}
    func selectNotification() {notificationFocus=banner ? preview?.source.group:nil}
    func clearVisibleNotifications() {
        let ids=Set(visibleMessages.map(\.id))
        messages.removeAll{ids.contains($0.id)}
        notificationFocus=nil
        banner=false
        pendingBanners.removeAll{ids.contains($0.id)}
        if let feedback,ids.contains(feedback.id) {self.feedback=nil}
        saveHistory()
    }
    func removeNotification(_ id: UUID) {messages.removeAll{$0.id==id};pendingBanners.removeAll{$0.id==id};if feedback?.id==id {feedback=nil};if messages.isEmpty {banner=false};saveHistory()}
    func clearNotifications() {messages.removeAll();pendingBanners.removeAll();notificationFocus=nil;banner=false;pendingVisit=nil;transient=nil;feedback=nil;saveHistory()}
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
        for i in messages.indices where visit.entries.contains(messages[i].id) {messages[i].read=true}
        pendingBanners.removeAll{visit.entries.contains($0.id)}
        saveHistory()
        notificationFocus=nil
        fold()
    }
    @Published var signal:ClientSignal = .checking
    @Published var clients=[ClientTask]()
    @Published var automaticTasks=[AutomaticTask]()
    @Published var taskHealth=""
    var dismissedAutomaticTasks=[String:AutomaticTask]()
    var automaticBaseline=false
    var automaticStates=[String:AutomaticTaskStatus]()
    private var automaticSteps=[String:[AutomaticTaskStep]]()
    func receiveTasks(_ tasks:[AutomaticTask]) {
        if automaticBaseline {
            for task in tasks {
                let previous=automaticStates[task.id]
                guard task.status != .unknown,(previous != nil && previous != .unknown) || (previous == nil && task.status == .active) else {continue}
                if previous != task.status {
                    alert(task.client+" · "+task.title+" · "+task.status.label,Source(task.destination,"list.bullet"),task.summary)
                } else if task.status == .active,let steps=automaticSteps[task.id],steps != task.steps,!task.steps.isEmpty {
                    alert(task.client+" · "+task.title+" · "+(task.currentStep ?? "步骤已更新"),Source(task.destination,"list.bullet"),task.summary)
                }
            }
        }
        automaticBaseline=true
        for task in tasks where task.status != .unknown || automaticStates[task.id]==nil {
            automaticStates[task.id]=task.status
            if !task.steps.isEmpty || automaticSteps[task.id]==nil {automaticSteps[task.id]=task.steps}
        }
        if automaticStates.count>256 {
            automaticStates=Dictionary(tasks.map{($0.id,$0.status)},uniquingKeysWith:{$1})
            automaticSteps=Dictionary(tasks.map{($0.id,$0.steps)},uniquingKeysWith:{$1})
        }
        if automaticTasks != tasks {automaticTasks=tasks}
    }
    @Published var reportedTasks=[ReportedTask]()
    func receiveReports(_ reports:[ReportedTask],completed:[ReportedTask]) {
        if reportedTasks != reports {
            for report in reports {
                guard let previous=reportedTasks.first(where:{$0.id==report.id}),previous.plan != report.plan else {continue}
                let step=report.plan.finished ? "已完成":report.plan.steps[report.plan.current]
                alert(report.client+" · "+report.plan.title+" · "+step,Source(report.plan.destination,"list.bullet"),report.plan.summary)
            }
            reportedTasks=reports
        }
        for report in completed {alert(report.client+" · "+report.plan.title+" 已完成",Source(report.plan.destination,"checkmark.circle"),report.plan.summary)}
    }
    @Published var noticeHealth="正在检查通知连接"
    @Published var hiddenClients=Set<String>()
    var onTaskDismiss:((ReportedTask)->Void)?
    func removeReportedTask(_ task: ReportedTask) {
        do {try FileManager.default.removeItem(at:task.file);onTaskDismiss?(task);reportedTasks.removeAll{$0.id==task.id}}
        catch {noticeHealth="任务移除失败，请重试"}
    }
    @Published var trusted=AXIsProcessTrusted()
    @Published var plan:StagePlan?
    var chat:Bool { linked && (automaticTasks.contains{$0.status == .active} || (trusted && signal == .active && (clients.isEmpty || clients.contains{$0.signal == .active && !hiddenClients.contains($0.id)}))) }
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
        if added>0 {
            receivedContent(.shelf)
            alert("已暂存 \(added) 项",Source(files.last.map{.file($0)} ?? .detail,"tray.and.arrow.down"))
        }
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
        } else {
            if let previous=plan,previous.title==next.title,previous.current != next.current {
                alert(next.title+" · "+next.steps[next.current],Source(next.destination,"list.bullet"),next.summary)
            }
            plan=next
        }
    }

    @Published var transient:Entry?
    @Published var feedback:Entry?
    private var feedbackUntil=Date.distantPast
    private var pendingBanners=[Entry]()
    var canPresentCapsule:(()->Bool)?
    var preview:Entry? { transient ?? visibleMessages.first }
    @Published var banner=false {
        didSet { if !banner && transient != nil { transient=nil } }
    }
    var surfaceHeight:CGFloat = 132
    var hasActivity:Bool { plan != nil || chat || fraction != nil || !reportedTasks.isEmpty || !automaticTasks.isEmpty }
    var hasOngoingActivity:Bool {plan != nil || chat || fraction != nil || !reportedTasks.isEmpty || automaticTasks.contains{$0.status == .active || $0.status == .waiting}}
    var wingWidth:CGFloat {compactApplications.isEmpty ? 44:72}
    var triggerWidth:CGFloat {gap+12+2*wingWidth}
    var neckWidth:CGFloat {triggerWidth-12-2*min(13,bar/2)}
    var previewWidth:CGFloat {min(contentWidth,max(280,triggerWidth))}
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
        if feedback != nil && now>=feedbackUntil {feedback=nil}
        if banner && now>=until {banner=false}
        if expanded {pendingBanners.removeAll();return}
        if !banner && !pendingBanners.isEmpty && (canPresentCapsule?() ?? true) {
            transient=pendingBanners.removeFirst();until=now.addingTimeInterval(3);banner=true
        }
    }
    func alert(_ text:String,_ source:Source=Source(),_ details:String="",snapshot:Data?=nil, ephemeral:Bool=false,notificationKey:NotificationKey?=nil,record:Bool=true,capsule:Bool=true) {
        let item=Entry(text:text,source:source,details:details,snapshot:snapshot,notificationKey:notificationKey)
        if record {messages.insert(item,at:0)}
        if snapshot != nil {
            var bytes=0
            for i in messages.indices {
                guard let png=messages[i].snapshot else {continue}
                bytes+=png.count
                if bytes>max(snapshot?.count ?? 0,32*1024*1024) {messages[i].snapshot=nil}
            }
        }
        pruneHistory();if record {saveHistory()}
        guard capsule else {return}
        feedback=item;feedbackUntil=Date().addingTimeInterval(3)
        guard !expanded else {return}
        pendingBanners.append(item)
        if pendingBanners.count>100 {pendingBanners.removeFirst()}
        expireBanner()
    }
    func refresh() {
        let now = Date()
        pruneHistory(now:now)
        readPlan(now:now)
        let (level, ac) = battery()
        if power != "—" && ac != plugged { alert(ac ? "已接入电源" : "正在使用电池",Source(.battery,"bolt.fill",.primary)) }
        if power != level {power = level}
        if plugged != ac {plugged = ac}
        if let next = ticks() {
            if let old = previous {
                let delta = zip(next,old).map { Double($0 &- $1) }
                let total = delta.reduce(0,+)
                if total > 0 {
                    let value="\(Int((100 - delta[2]*100/total).rounded()))%"
                    if cpu != value {cpu=value}
                }
            }
            previous = next
        }
        if counter % 15 == 0, let bytes = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity {
            let value="\(bytes / 1000000000) GB"
            if disk != value {disk=value}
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
        expireBanner(now:now)
        let nextTitle:String, nextDetail:String, nextFraction:Double?
        if !task.isEmpty {
            nextTitle=task;nextDetail="\(percent)%";nextFraction=Double(percent)/100
        } else if let left = paused ?? deadline?.timeIntervalSinceNow {
            let s = Int(ceil(left))
            nextTitle=paused == nil ? "专注中" : "已暂停"
            nextDetail=String(format:"%02d:%02d",s/60,s%60)
            nextFraction=1-left/1500
        } else {nextTitle=plugged ? "电源已连接" : "电池";nextDetail=power;nextFraction=nil}
        if title != nextTitle {title=nextTitle}
        if detail != nextDetail {detail=nextDetail}
        if fraction != nextFraction {fraction=nextFraction}
    }
    func toggle() {
        if let end = deadline { paused = max(0,end.timeIntervalSinceNow); deadline = nil;alert("专注已暂停",Source(.detail,"pause.fill")) }
        else {let resumed=paused != nil;deadline = Date().addingTimeInterval(paused ?? 1500); paused = nil;alert(resumed ? "继续专注":"开始专注",Source(.detail,"timer"))}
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
let model = Monitor(historyURL:folder.appendingPathComponent("notification-history.json"))
conversionStore.onChange={job in
    if job.status == .ready || (job.status == .failed && job.targets.isEmpty) {model.receivedContent(.conversion)}
    let details=([job.error,job.warning,job.savings].filter{!$0.isEmpty}).joined(separator:"\n")
    model.alert(job.tool.rawValue+" · "+job.source.lastPathComponent+" · "+job.status.rawValue,Source(.file(job.outputs.first ?? job.source),job.tool.symbol),details)
}
screenRecorder.onFinish={result in
    switch result {
    case .success(let file):model.alert("录屏已存入影片",Source(.file(file),"record.circle",.red))
    case .failure(let error):
        if error is CancellationError {model.alert("已取消录屏",Source(.detail,"record.circle"),capsule:false)}
        else {model.alert("录屏未完成",Source(.detail,"record.circle",.red),error.localizedDescription+"\n首次使用请检查系统的屏幕录制授权。")}
    }
}
let downloadShelf=try? DownloadShelf(stateURL:folder.appendingPathComponent("download-shelf.json"),desktop:FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop"))
if let downloadShelf {
    model.files=downloadShelf.references
    model.onFilesChange={downloadShelf.saveReferences($0)}
    downloadShelf.onDirectory={directory,previous in
        if let previous,let i=model.files.firstIndex(of:previous) {model.files[i]=directory}
        else if !model.files.contains(directory) {model.files.insert(directory,at:0)}
    }
    downloadShelf.onDownload={url in
        model.alert("已暂存下载 · "+url.lastPathComponent,Source(.file(url),"tray.and.arrow.down"))
    }
    downloadShelf.onError={model.fileFeedback=$0}
}
let hoverContext = HoverContext()
let deviceWatcher = DeviceWatcher()
let devicePresentation = DevicePresentation()
model.canPresentCapsule={devicePresentation.current==nil && !hoverContext.overview}
let favoriteStore = MainActor.assumeIsolated {
    let store=FavoriteStore()
    store.onAdd={[weak store] item in
        model.receivedContent(.favorites)
        model.alert(store?.feedback ?? "已收藏",Source(item.url.map{.web($0)} ?? .detail,"bookmark.fill",.primary),item.title,ephemeral:true)
    }
    return store
}
let browserInbox = BrowserInbox { capture in
    MainActor.assumeIsolated {
        if capture.kind == "image",let source=FavoriteParser.webURL(capture.url),let image=capture.image.flatMap(FavoriteParser.webURL) {
            let id=aestheticStore.add(url:source,image:image,title:capture.title,author:capture.author)
            let saved=id != nil
            return BrowserReply(ok:saved,error:saved ? "":aestheticStore.feedback,pending:saved && aestheticStore.items.first{$0.id==id}?.localName==nil)
        }
        let saved = favoriteStore.add(capture) != nil
        return BrowserReply(ok: saved, error: saved ? "" : favoriteStore.feedback)
    }
}
final class IslandPanel:NSPanel {
    var acceptsInput = false
    override func sendEvent(_ event:NSEvent) {
        if self === flowPanel, LibraryPointer.handle(event,in:self,enabled:model.expanded && model.section == .aesthetics) {return}
        super.sendEvent(event)
    }
    override var canBecomeKey: Bool { acceptsInput }
    override func constrainFrameRect(_ frameRect:NSRect,to screen:NSScreen?)->NSRect {frameRect}
}
final class PanelHostingView<Content:View>:NSHostingView<Content> {
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
}
let flowPanel = IslandPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
let hitPanel=IslandPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
final class Trigger:NSButton {
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func resetCursorRects(){addCursorRect(bounds,cursor:.pointingHand)}
    override func mouseDown(with event:NSEvent) {
        let point=convert(event.locationInWindow,from:nil)
        let tasks=model.automaticTasks.filter{$0.status == .active || $0.status == .waiting}
        if !screenRecorder.active,!model.banner,tasks.count>1,model.plan==nil,model.reportedTasks.isEmpty,
           let index=TaskIconLayout.index(point:point,bar:model.bar,count:model.compactApplications.count) {
            interaction.open(now:ProcessInfo.processInfo.systemUptime,allowance:0.5)
            expand(true)
            model.section = .notifications
            model.activityFocus=model.compactApplications[index]
            return
        }
        model.activityFocus=nil
        super.mouseDown(with:event)
    }
    override func draggingEntered(_ sender:NSDraggingInfo)->NSDragOperation {
        guard !hidden, !model.busy, !dialogActive,
              !(model.section == .aesthetics && sender.draggingPasteboard.types?.contains(NSPasteboard.PasteboardType(AestheticArchive.dragType.identifier)) == true),
              sender.draggingPasteboard.canReadObject(forClasses:[NSURL.self,NSString.self,NSImage.self],options:nil) else {return []}
        let files=sender.draggingPasteboard.canReadObject(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true])
        if model.section == .conversion && !files {return []}
        let raw=sender.draggingPasteboard.string(forType:.URL) ?? sender.draggingPasteboard.string(forType:.string) ?? ""
        let link=FavoriteParser.input(raw)?.url
        let imageLink=link.map{ImageCollection.isImageURL($0) || ImageCollection.isImagePage($0)} ?? false
        let image=sender.draggingPasteboard.canReadObject(forClasses:[NSImage.self],options:nil) ||
            sender.draggingPasteboard.string(forType:.html).flatMap(ImageCollection.droppedImage) != nil
        model.section=DropRouting.destination(model.section,file:files,image:image || imageLink)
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
        guard !(model.section == .aesthetics && sender.draggingPasteboard.types?.contains(NSPasteboard.PasteboardType(AestheticArchive.dragType.identifier)) == true) else {return false}
        let urls=sender.draggingPasteboard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL] ?? []
        if !urls.isEmpty {
            if model.section == .conversion {conversionStore.add(urls);return true}
            if model.section == .aesthetics {urls.prefix(8).forEach(aestheticStore.importFile);return true}
            return model.stash(urls)
        }
        let text=sender.draggingPasteboard.string(forType:.URL) ?? sender.draggingPasteboard.string(forType:.string)
        if model.section == .aesthetics {
            if let html=sender.draggingPasteboard.string(forType:.html),let image=ImageCollection.droppedImage(html) {
                let source=text.flatMap{FavoriteParser.input($0)?.url} ?? image
                return aestheticStore.add(url:source,image:image) != nil
            }
            if let image=sender.draggingPasteboard.readObjects(forClasses:[NSImage.self],options:nil)?.first as? NSImage,let data=image.tiffRepresentation {
                aestheticStore.importImage(data,source:text.flatMap{FavoriteParser.input($0)?.url});return true
            }
        }
        if let text {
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
            if now-(entered ?? now)>=0.3 {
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
    if !show {model.resetSection();model.activityFocus=nil}
    track()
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
    if hitPanel.ignoresMouseEvents != hoverContext.overview {hitPanel.ignoresMouseEvents=hoverContext.overview}
    if hoverContext.overview {
        if model.expanded {fold()}
        if !flowPanel.ignoresMouseEvents {flowPanel.ignoresMouseEvents=true}
        return
    }
    let p=NSEvent.mouseLocation, r=hitPanel.frame
    let x=abs(p.x-r.midX), y=r.maxY-p.y
    let overTrigger=HoverPolicy.trigger(p,frame:r)
    let overBridge=HoverPolicy.bridge(p,frame:r,expanded:model.expanded)
    let overCard=model.expanded && x<model.contentWidth/2 && y>=r.height+8 && y<=r.height+8+model.surfaceHeight
    let overPreview=(model.banner || devicePresentation.current != nil) && x<model.previewWidth/2 && y>=r.height+8 && y<=r.height+8+(model.banner ? 44:DevicePresentation.height)
    let ignoresMouse = !MainActor.assumeIsolated({ LibraryPointer.tracking }) && !overPreview && !overCard && !(overTrigger && y<=r.height) && !model.resizing
    if flowPanel.ignoresMouseEvents != ignoresMouse {flowPanel.ignoresMouseEvents=ignoresMouse}
    switch interaction.update(now:ProcessInfo.processInfo.systemUptime,trigger:overTrigger,card:overCard || overBridge || model.dragTarget || model.favoriteInteraction || model.searchInteraction || model.popupTracking || model.resizing || Date()<model.contentUntil,expanded:model.expanded,dragging:NSEvent.pressedMouseButtons != 0,hoverAllowed:hoverContext.allowed) {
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
func capture(_ video: Bool,selection:Bool=false) {
    if video && !selection {
        if screenRecorder.active {screenRecorder.stop();return}
        guard !model.busy else {return}
        let screen=flowPanel.screen ?? NSScreen.main
        let display=(screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        screenRecorder.start(displayID:display)
        return
    }
    guard !model.busy && !screenRecorder.active else { return }
    model.busy = true
    fold()
    hitPanel.orderOut(nil); flowPanel.orderOut(nil)
    let proc = Process()
    let file = FileManager.default.urls(for:.moviesDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("FlowCloud-\(Int(Date().timeIntervalSince1970)).mov")
    proc.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
    let temp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".png")
    proc.arguments = video ? ["-i","-v","-Jvideo",file.path] : ["-i","-t","png",temp.path]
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
    var id=UUID()
    var time=Date()
    let text:String
    let source:Source
    let details:String
    var snapshot:Data?
    var notificationKey:NotificationKey?=nil
    var read=false
    func age(now:Date=Date())->String {
        let seconds=max(0,now.timeIntervalSince(time))
        if seconds<60 {return "刚刚"}
        if seconds<3600 {return "\(Int(seconds/60))分钟前"}
        if seconds<86400 {return "\(Int(seconds/3600))小时前"}
        return "\(min(7,Int(seconds/86400)))天前"
    }
}

struct SavedNotice:Codable {
    let id:UUID
    let time:Date
    let text:String
    let destination:Destination
    let symbol:String
    let details:String
    let notificationKey:NotificationKey?
    let read:Bool
    init(_ entry:Entry) {
        id=entry.id;time=entry.time;text=entry.text;destination=entry.source.destination;symbol=entry.source.symbol
        details=entry.details;notificationKey=entry.notificationKey;read=entry.read
    }
    var entry:Entry {Entry(id:id,time:time,text:text,source:Source(destination,symbol),details:details,snapshot:nil,notificationKey:notificationKey,read:read)}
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
        if case .conversation=destination {return "com.openai.codex"}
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

func showAutomaticTaskInfo(_ task:AutomaticTask) {
    fold();model.banner=false;dialogActive=true
    defer {dialogActive=false}
    let dialog=NSAlert()
    dialog.messageText=task.title
    dialog.informativeText=task.client+" · "+task.status.label+(task.steps.isEmpty ? "\n尚未提供步骤":"\n已完成 \(task.completedSteps)/\(task.steps.count) 步")
    if !task.steps.isEmpty {
        let scroll=NSScrollView(frame:NSRect(x:0,y:0,width:420,height:280))
        scroll.hasVerticalScroller=true;scroll.autohidesScrollers=true;scroll.drawsBackground=false
        let text=NSTextView(frame:scroll.bounds)
        text.isEditable=false;text.drawsBackground=false;text.font = .systemFont(ofSize:12)
        text.isVerticallyResizable=true;text.isHorizontallyResizable=false
        text.autoresizingMask=[.width]
        text.textContainer?.widthTracksTextView=true
        text.textContainer?.containerSize=NSSize(width:420,height:CGFloat.greatestFiniteMagnitude)
        text.string=task.summary
        scroll.documentView=text;dialog.accessoryView=scroll
    }
    dialog.addButton(withTitle:"关闭")
    NSApp.activate(ignoringOtherApps:true)
    dialog.runModal()
}

struct SourceIcon:View {
    let source:Source
    var size:CGFloat=28
    @State private var icon:NSImage?
    var body:some View {
        Group {
            if let image=icon {Image(nsImage:image).resizable().interpolation(.high).scaledToFit()}
            else {
                ZStack {
                    RoundedRectangle(cornerRadius:size*0.27,style:.continuous).fill(source.tint.opacity(0.16))
                    Image(systemName:source.symbol).font(.system(size:size*0.51,weight:.medium)).foregroundStyle(source.tint)
                }
            }
        }.frame(width:size,height:size).fixedSize().accessibilityHidden(true)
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
    var iconSize:CGFloat=20
    var showsSourceIcon=true
    var accessoryWidth:CGFloat?=nil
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
                if showsSourceIcon {SourceIcon(source:source,size:iconSize).frame(width:PanelGrid.slot)}
                content().frame(maxWidth:.infinity,alignment:.leading)
                Image(systemName:source.destination == .detail ? "chevron.right":"arrow.up.right")
                    .font(.system(size:10,weight:.regular)).foregroundStyle(Color.primary.opacity(hovering ? 0.85:0.4))
                    .frame(width:accessoryWidth)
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
var reading=false, generation=0
let clientTaskReader=ClientTaskReader()
var automaticLastSeen=[String:Date]()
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
    guard model.linked else {
        if model.signal != .checking {model.signal = .checking}
        if !model.clients.isEmpty {model.clients=[]}
        if !model.automaticTasks.isEmpty {model.automaticTasks=[]}
        if !model.taskHealth.isEmpty {model.taskHealth=""}
        automaticLastSeen.removeAll()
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
        let snapshots=clients.map{($0.0,clientTaskReader.read($0.0,name:$0.1,pid:$0.2,authorized:authorized))}
        let states=clients.enumerated().map{index,client in ClientTask(id:client.0,name:client.1,signal:snapshots[index].1.signal)}
        let signals=states.map(\.signal)
        let result:ClientSignal=signals.contains(.active) ? .active : (signals.contains(.idle) ? .idle : (signals.isEmpty ? .missing:.limited))
        DispatchQueue.main.async {
            reading=false
            guard model.linked,cycle==generation else {return}
            var seen=Set<String>()
            var tasks=snapshots.flatMap{$0.1.tasks}.filter{seen.insert($0.id).inserted}
            let now=Date(),ids=Set(tasks.map(\.id))
            for task in tasks {automaticLastSeen[task.id]=now}
            let partial=Set(snapshots.filter{!$0.1.complete}.map(\.0))
            if authorized {
                tasks.append(contentsOf:model.automaticTasks.filter{task in
                    !ids.contains(task.id) && partial.contains(task.bundleIdentifier) && now.timeIntervalSince(automaticLastSeen[task.id] ?? .distantPast)<5
                })
            }
            automaticLastSeen=automaticLastSeen.filter{now.timeIntervalSince($0.value)<5}
            model.dismissedAutomaticTasks=model.dismissedAutomaticTasks.filter{key,value in
                !tasks.contains(where:{$0.id==key && $0 != value})
            }
            tasks=tasks.filter{model.dismissedAutomaticTasks[$0.id] != $0}.enumerated().sorted {left,right in
                if (left.element.status == .active) != (right.element.status == .active) {return left.element.status == .active}
                return left.offset<right.offset
            }.prefix(64).map(\.element)
            model.receiveTasks(tasks)
            let health=authorized && snapshots.contains(where:{!$0.1.complete || $0.1.signal == .limited}) ? "部分任务暂时无法读取":""
            if model.taskHealth != health {model.taskHealth=health}
            clientMisses=clientMisses.filter{key,_ in states.contains{$0.id==key}}
            let stable=states.map {state -> ClientTask in
                if state.signal == .active {clientMisses[state.id]=0;return state}
                let count=(clientMisses[state.id] ?? 0)+1;clientMisses[state.id]=count
                if count<3,let prior=model.clients.first(where:{$0.id==state.id && $0.signal == .active}) {return prior}
                return state
            }
            if model.clients != stable {model.clients=stable}
            let hiddenClients=model.hiddenClients.intersection(Set(stable.filter{$0.signal == .active}.map(\.id)))
            if model.hiddenClients != hiddenClients {model.hiddenClients=hiddenClients}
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
    @ObservedObject private var recorder=screenRecorder
    @ObservedObject var m:Monitor
    @ObservedObject private var connections = devicePresentation
    @ObservedObject private var converter = conversionStore
    private var automatic:[AutomaticTask] {m.automaticTasks.filter{$0.status == .active || $0.status == .waiting}}
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var taskIndicator:some View {
        let running=automatic.contains{$0.status == .active}
        let tint:Color=running ? .mint:.orange
        let label=automaticLabel ?? ""
        return HStack(spacing:3) {
            if running {ActivityGlyph(size:10,tint:tint)}
            else {Image(systemName:"clock").font(.system(size:10))}
            Text(label).monospacedDigit().contentTransition(reduce ? .identity:.numericText())
        }
        .lineLimit(1).minimumScaleFactor(0.72)
        .font(.system(size:10,weight:.semibold,design:.rounded))
        .foregroundStyle(tint).padding(.horizontal,4).frame(height:19)
        .background(tint.opacity(0.16),in:Capsule())
        .animation(reduce ? nil:.smooth(duration:0.24),value:label)
        .animation(reduce ? nil:.smooth(duration:0.24),value:running)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel((running ? "进行中 ":"待处理 ")+label)
    }
    private var automaticLabel:String? {
        guard let first=automatic.first else {return nil}
        if automatic.count>1 {
            let active=automatic.filter{$0.status == .active}.count
            if active==0 {return "\(automatic.count)项待处理"}
            if active==automatic.count {return "\(active)项运行"}
            return "\(active)运行 \(automatic.count-active)待"
        }
        return first.steps.isEmpty ? first.status.label:"\(first.completedSteps)/\(first.steps.count)"
    }
    var body:some View {
        HStack(spacing:0){
            Group {
                if recorder.active {Image(systemName:"stop.circle.fill").font(.system(size:20)).foregroundStyle(.red)}
                else if m.banner,let latest=m.preview {NoticeIcon(entry:latest,size:20).foregroundStyle(.white)}
                else if automatic.count>1,m.plan==nil,m.reportedTasks.isEmpty {
                    TaskIconStack(tasks:automatic,applications:m.compactApplications)
                }
                else if let plan=m.plan {
                    ActivityGlyph(size:20,tint:.white)
                        .overlay(Circle().trim(from:0,to:CGFloat(plan.current)/CGFloat(plan.steps.count))
                        .stroke(.white,style:StrokeStyle(lineWidth:1.6,lineCap:.round)).rotationEffect(.degrees(-90)).padding(-2))
                } else if let report=m.reportedTasks.first {
                    ActivityGlyph(size:20,tint:.white)
                        .overlay(Circle().trim(from:0,to:CGFloat(report.plan.current)/CGFloat(report.plan.steps.count))
                        .stroke(.white,style:StrokeStyle(lineWidth:1.6,lineCap:.round)).rotationEffect(.degrees(-90)).padding(-2))
                } else if let task=automatic.first {
                    SourceIcon(source:Source(.application(task.bundleIdentifier)),size:20)
                } else if m.chat {ActivityGlyph(size:21,tint:.white)}
                else if m.fraction != nil && (!m.task.isEmpty || m.paused == nil) {ActivityGlyph(size:20,tint:.white)}
                else if m.fraction != nil {SourceIcon(source:m.activeSource,size:20)}
                else if converter.busy {ActivityGlyph(size:20,tint:.white)}
                else if let feedback=m.feedback {NoticeIcon(entry:feedback,size:16)}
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
            }.frame(width:m.wingWidth).overlay {
                if !m.banner,let feedback=m.feedback {EventPulse(started:feedback.time).id(feedback.id)}
            }.help(recorder.active ? "停止录屏":m.feedback?.text ?? "当前状态")
            Color.clear.frame(width:m.gap)
            Group {
                if recorder.active {RecordingClock(recorder:recorder).font(.system(size:11,weight:.medium,design:.rounded))}
                else if m.banner,let entry=m.preview {
                    Text(entry.notificationKey != nil ? "新消息":NoticeSummary(entry).status ?? "提醒")
                        .font(.system(size:11,weight:.medium)).lineLimit(1).minimumScaleFactor(0.8)
                }
                else if m.plan == nil && m.reportedTasks.isEmpty && !automatic.isEmpty {taskIndicator}
                else {Text(m.plan?.countLabel ?? m.reportedTasks.first?.plan.countLabel ?? (m.fraction == nil ? (converter.busy ? "\(converter.pending.count) 项" : (m.hasNewContent && m.shelf && !m.files.isEmpty ? "\(m.files.count) 项" : m.power)) : m.detail))
                        .font(.system(size:11,weight:.medium,design:.rounded)).monospacedDigit()
                }
            }.foregroundStyle(Color.white).frame(width:m.wingWidth)
        }.padding(.horizontal,6).frame(height:m.bar).background(.black,in:NotchSilhouette())
        .animation(.easeOut(duration:0.18),value:m.hasActivity)
    }
}
struct QuietButton:ButtonStyle {
    @Environment(\.accessibilityReduceMotion) var reduce
    var filled:Bool=false
    func makeBody(configuration:Configuration)->some View {
        configuration.label.contentShape(Rectangle()).modifier(TextAction(pressed:configuration.isPressed))
    }
}
// The surface changes its path; content keeps its natural size throughout.
struct NotchSlide:ViewModifier,Animatable {
    var progress:CGFloat
    let retreat:CGFloat
    var animatableData:CGFloat {
        get {progress}
        set {progress=newValue}
    }
    func body(content:Content)->some View {
        // Flatten into a rounded lip before the last few points slide behind the notch.
        let t=min(1,max(0,progress))
        let lip=max(0,1-t/0.42)
        let lift=min(retreat,8)*lip*lip+max(0,retreat-8)*max(0,1-t/0.14)
        content
            .scaleEffect(x:1-0.13*lip,y:0.48+0.52*t,anchor:.top)
            .offset(y:-lift)
            .opacity(min(1,t*10))
    }
}
struct PanelEntrance:ViewModifier,Animatable {
    var progress:CGFloat
    var stage:CGFloat
    var animatableData:CGFloat {get {progress} set {progress=newValue}}
    func body(content:Content)->some View {
        let start:CGFloat=0.20+stage*0.18
        let t=min(1,max(0,(progress-start)/(1-start)))
        content.opacity(t).scaleEffect(x:0.54+0.46*t,y:0.91+0.09*t,anchor:.top)
            .offset(y:-(1-t)*(10+stage*16))
    }
}
struct NoticeSummary {
    let title:String
    let detail:String?
    let context:String?
    let status:String?
    init(_ entry:Entry) {
        var title=entry.text,detail:String?,context:String?,status:String?
        let parts=entry.text.components(separatedBy:" · ")
        let last=parts.last ?? ""
        if entry.notificationKey != nil {
            if parts.count>1 {
                context=parts[0];title=parts[1]
                if parts.count>2 {detail=parts.dropFirst(2).joined(separator:" · ")}
            }
        } else if entry.source.symbol=="externaldrive.fill",let prefix=["已连接磁盘 ","已推出磁盘 "].first(where:entry.text.hasPrefix) {
            title=String(entry.text.dropFirst(prefix.count));status=prefix=="已连接磁盘 " ? "已连接":"已推出"
        } else if parts.count>=3,let tool=ConversionTool.allCases.first(where:{$0.rawValue==parts[0] && $0.symbol==entry.source.symbol}),ConversionStatus(rawValue:last) != nil {
            title=parts.dropFirst().dropLast().joined(separator:" · ");context=tool.rawValue;status=last
        } else if entry.source.symbol=="bookmark.fill",["已收藏","这条内容已收藏"].contains(entry.text),!entry.details.isEmpty {
            title=entry.details;status="已收藏";context="收藏"
        } else if entry.text.hasPrefix("已暂存下载 · ") {
            title=String(entry.text.dropFirst("已暂存下载 · ".count));status="已暂存";context="下载"
        } else if entry.source.symbol=="tray.and.arrow.down",entry.text.hasPrefix("已暂存 "),entry.text.hasSuffix(" 项") {
            title="文件暂存";status=String(entry.text.dropFirst("已暂存 ".count))
        } else {
            let states:[String:(String,String)]=["已接入电源":("电源","已接入"),"正在使用电池":("电池","使用中"),"开始专注":("专注","已开始"),"继续专注":("专注","已继续"),"专注已暂停":("专注","已暂停"),"专注完成":("专注","已完成"),"截图已复制":("截图","已复制"),"截图已生成":("截图","已生成"),"录屏已存入影片":("录屏","已保存")]
            if let state=states[entry.text],["bolt.fill","timer","pause.fill","viewfinder","record.circle"].contains(entry.source.symbol) {
                title=state.0;status=state.1
            } else {
                if entry.source.symbol != "list.bullet",let suffix=[" 已完成"," 已连接"," 已断开"].first(where:entry.text.hasSuffix) {
                    title=String(entry.text.dropLast(suffix.count));status=String(suffix.dropFirst())
                }
                if ["TRAE","TRAE CN","Codex","ChatGPT","FlowCloud"].contains(parts[0]),parts.count>1 {
                    context=parts[0]
                    if entry.source.symbol=="list.bullet",parts.count>=3 {
                        title=parts.dropFirst().dropLast().joined(separator:" · ")
                        detail=last
                    } else {title=String(title.dropFirst((parts[0]+" · ").count))}
                } else if entry.source.symbol=="list.bullet",parts.count>1 {
                    title=parts[0];detail=parts.dropFirst().joined(separator:" · ")
                }
            }
        }
        self.title=title.isEmpty ? entry.text:title
        self.detail=detail;self.context=context;self.status=status
    }
}

private struct NoticeIcon:View {
    let entry:Entry
    var size:CGFloat=20
    var body:some View {
        Group {
            if entry.notificationKey != nil || entry.source.group != "local.flowcloud" {
                SourceIcon(source:entry.source,size:size)
            } else {
                Image(systemName:entry.source.symbol=="externaldrive.fill" ? "externaldrive":entry.source.symbol)
                    .font(.system(size:min(size,16),weight:.regular)).foregroundStyle(.secondary)
            }
        }.frame(width:size,height:size).fixedSize().accessibilityHidden(true)
    }
}

private struct NoticeText:View {
    let summary:NoticeSummary
    var compact=false
    private var caption:String? {
        if compact {
            let values=[summary.context,summary.detail].compactMap{$0}.filter{!$0.isEmpty}
            return values.isEmpty ? nil:values.joined(separator:" · ")
        }
        return summary.detail
    }
    var body:some View {
        VStack(alignment:.leading,spacing:compact ? 2:4) {
            HStack(spacing:8) {
                Text(summary.title).font(RowTypography.title).foregroundStyle(.primary)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength:4)
                if let status=summary.status {
                    Text(status).font(RowTypography.status).monospacedDigit().fixedSize()
                        .foregroundStyle(status=="失败" ? Color.orange:["已完成","已连接","已推出","已断开","已暂停","已保存","已复制","已生成","已收藏","已暂存"].contains(status) ? Color.secondary:Color.primary)
                }
            }
            if let caption {Text(caption).font(RowTypography.caption).foregroundStyle(.secondary).lineLimit(1)}
        }
    }
}

private struct NoticeLabel:View {
    let entry:Entry
    var body:some View {
        HStack(spacing:8) {
            let summary=NoticeSummary(entry)
            if entry.notificationKey != nil,let app=summary.context {
                let hasTitle=summary.detail != nil && summary.title != app
                VStack(alignment:.leading,spacing:2) {
                    HStack(alignment:.firstTextBaseline,spacing:8) {
                        Text(hasTitle ? summary.title:app)
                            .font(.system(size:12,weight:.semibold))
                            .foregroundStyle(.primary).layoutPriority(1)
                        if hasTitle {
                            Text(app).font(.system(size:10)).foregroundStyle(.secondary)
                        }
                    }
                    Text(summary.detail ?? summary.title)
                        .font(.system(size:12)).foregroundStyle(Color.primary.opacity(0.78))
                }.lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
            } else {
                NoticeIcon(entry:entry)
                NoticeText(summary:summary,compact:true)
            }
            Image(systemName:"chevron.right").font(.system(size:9,weight:.regular)).foregroundStyle(.tertiary)
        }.padding(.horizontal,16).frame(height:44)
            .accessibilityElement(children:.ignore).accessibilityLabel(entry.text)
    }
}

private struct NotificationRowStyle:ViewModifier {
    func body(content:Content)->some View {
        content.padding(.horizontal,12).padding(.vertical,8)
            .modifier(PanelCardSurface())
    }
}

private struct NotificationRemoval:View {
    let help:String
    let action:()->Void
    var body:some View {
        Button(role:.destructive,action:action) {
            RemovalGlyph()
        }.buttonStyle(QuietButton()).help(help).accessibilityLabel(help)
    }
}

private enum ComputerParameters {
    static let system:String = {
        let version=ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }()
    static let memory=ByteCountFormatter.string(fromByteCount:Int64(ProcessInfo.processInfo.physicalMemory),countStyle:.memory)
    static let processor:String = {
        var size=0
        guard sysctlbyname("machdep.cpu.brand_string",nil,&size,nil,0)==0,size>0 else {return "\(ProcessInfo.processInfo.processorCount) 核处理器"}
        var value=[CChar](repeating:0,count:size)
        guard sysctlbyname("machdep.cpu.brand_string",&value,&size,nil,0)==0 else {return "\(ProcessInfo.processInfo.processorCount) 核处理器"}
        return String(cString:value)
    }()
}

struct Cloud:View {
    @ObservedObject private var live=liveActivities
    @ObservedObject private var recorder=screenRecorder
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
    @State private var showingTaskHistory=false
    @State private var query=""
    @State private var aestheticAction:AestheticAction?
    @FocusState private var searching:Bool
    var motion:Animation {reduce ? .easeOut(duration:0.14):.spring(response:0.40,dampingFraction:0.86,blendDuration:0.08)}
    func row(_ e:Entry) -> some View {
        let summary=NoticeSummary(e)
        let taskStatus=e.notificationKey==nil && e.source.symbol=="list.bullet" ? AutomaticTaskStatus.parse(summary.detail ?? ""):nil
        let status=summary.status ?? taskStatus?.label
        return HStack(spacing:8) {
        NoticeIcon(entry:e).frame(width:PanelGrid.slot)
        JumpRow(source:e.source,title:e.text,details:e.details,snapshot:e.snapshot,notificationApp:e.notificationKey?.bundleIdentifier,showsSourceIcon:false,accessoryWidth:12) {
            HStack(spacing:8) {
                VStack(alignment:.leading,spacing:3) {
                    Text(summary.title).font(.system(size:13,weight:.semibold)).foregroundStyle(.primary)
                        .lineLimit(1).truncationMode(.middle)
                    if taskStatus==nil,let detail=summary.detail {Text(detail).font(RowTypography.caption).foregroundStyle(.secondary).lineLimit(1)}
                    HStack(spacing:6) {
                        Text(summary.context ?? notificationName(e.source)).lineLimit(1)
                        Text(e.age()).monospacedDigit().fixedSize()
                        if e.read {Text("已查看").fixedSize()}
                    }.font(RowTypography.detail).foregroundStyle(PanelTone.detail)
                }.frame(maxWidth:.infinity,alignment:.leading)
                if let status {
                    Text(status).font(RowTypography.status).monospacedDigit().lineLimit(1)
                        .foregroundStyle(status=="失败" ? Color.orange:["进行中","待处理"].contains(status) ? Color.primary:Color.secondary)
                        .frame(width:64,alignment:.trailing)
                }
            }
        }
        NotificationRemoval(help:"移除这条通知记录") {m.removeNotification(e.id)}
        }.modifier(NotificationRowStyle())
    }
    var notificationFilters:some View {
        HStack(spacing:12) {
            Button("最近"){m.notificationFocus=nil}
                .foregroundStyle(m.notificationFocus==nil ? Color.primary:Color.secondary)
                .font(.system(size:12,weight:m.notificationFocus==nil ? .semibold:.regular))
            ScrollView(.horizontal) {
                HStack(spacing:12) {
                    ForEach(notificationGroups,id:\.self) {id in
                        let entries=m.messages.filter{$0.source.group==id}
                        if let first=entries.first {
                            Button {m.notificationFocus=id} label: {
                                HStack(spacing:4) {
                                    Text(notificationName(first.source))
                                    Text("\(entries.count)").monospacedDigit()
                                }.fixedSize()
                            }.foregroundStyle(m.notificationFocus==id ? Color.primary:Color.secondary)
                                .font(.system(size:11,weight:m.notificationFocus==id ? .semibold:.regular))
                        }
                    }
                }
            }.scrollIndicators(.never)
        }.buttonStyle(QuietButton()).frame(height:24).padding(.horizontal,12)
    }
    func notificationName(_ source:Source)->String {
        if source.group=="local.flowcloud" {return "本机"}
        return source.name ?? (source.group=="com.openai.codex" ? "Codex":source.group.components(separatedBy:".").last ?? "应用")
    }
    var taskHistory:some View {
        let archived=m.automaticTasks.filter{$0.status != .active && $0.status != .waiting}
        return Group {
            if !archived.isEmpty {
                Button {withAnimation(reduce ? nil:.easeOut(duration:0.18)) {showingTaskHistory.toggle()}} label: {
                    HStack(spacing:4) {Text("任务记录");Text("\(archived.count)").monospacedDigit();Image(systemName:showingTaskHistory ? "chevron.up":"chevron.down").font(.system(size:9))}
                }.buttonStyle(QuietButton()).font(.system(size:10)).foregroundStyle(.secondary).fixedSize().frame(height:24)
            }
        }.padding(.leading,PanelGrid.inset).padding(.trailing,PanelGrid.trailing)
    }
    @State private var frontTaskID:String?
    @State private var listMode=false

    private func taskRow(_ task:AutomaticTask)->some View {
        HStack(spacing:8) {
            SourceIcon(source:Source(.application(task.bundleIdentifier)),size:20).frame(width:PanelGrid.slot)
            Button {showAutomaticTaskInfo(task)} label: {automaticContent(task)}
                .buttonStyle(QuietButton()).frame(maxWidth:.infinity,alignment:.leading)
                .help("查看任务步骤").contextMenu {
                    Button("查看步骤"){showAutomaticTaskInfo(task)}
                    Button(task.destination.label){Source(task.destination).open(task.title,details:task.summary)}
                }
            NotificationRemoval(help:"移除显示，保留客户端原任务") {
                m.dismissedAutomaticTasks[task.id]=task
                m.automaticTasks.removeAll{$0.id==task.id}
            }
        }.modifier(NotificationRowStyle())
    }

    private func taskDeck(_ tasks:[AutomaticTask])->some View {
        let index=tasks.firstIndex{$0.id==frontTaskID} ?? 0
        let offsets=tasks.count==2 ? [0,1]:[-1,0,1]
        let cards=offsets.map{tasks[(index+$0+tasks.count)%tasks.count]}
        return VStack(spacing:6) {
            ForEach(cards) {task in
                let selected=task.id==tasks[index].id
                Group {
                    if selected {taskRow(task)}
                    else {
                        Button {frontTaskID=task.id} label:{
                            HStack(spacing:8) {
                                SourceIcon(source:Source(.application(task.bundleIdentifier)),size:18)
                                Text(task.title).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength:4)
                                if task.status == .waiting {Text(task.status.label).foregroundStyle(.secondary).fixedSize()}
                            }.font(.system(size:12,weight:.medium))
                                .padding(.horizontal,12).frame(height:32).contentShape(Capsule())
                                .background(.primary.opacity(0.06),in:Capsule())
                        }.buttonStyle(QuietButton()).help("展开"+task.title).accessibilityValue(task.status.label)
                    }
                }
                .padding(.horizontal,selected ? 0:18)
                .transition(.opacity)
            }
        }
        .animation(reduce ? nil:.spring(response:0.38,dampingFraction:0.86),value:cards.map(\.id))
    }

    private func deckControls(_ tasks:[AutomaticTask])->some View {
        let index=tasks.firstIndex{$0.id==frontTaskID} ?? 0
        return HStack(spacing:6) {
            Button {withAnimation(reduce ? nil:motion){listMode.toggle()}} label:{
                Label(listMode ? "聚焦":"列表",systemImage:listMode ? "rectangle.center.inset.filled":"list.bullet")
                    .frame(minHeight:26)
            }
            Spacer()
            if !listMode {
                Button {frontTaskID=tasks[(index+tasks.count-1)%tasks.count].id} label:{
                    Image(systemName:"chevron.left").frame(width:28,height:26).contentShape(Rectangle())
                }.accessibilityLabel("上一项任务")
                Button {frontTaskID=tasks[(index+1)%tasks.count].id} label:{
                    Image(systemName:"chevron.right").frame(width:28,height:26).contentShape(Rectangle())
                }.accessibilityLabel("下一项任务")
            }
        }.font(.system(size:12,weight:.medium)).buttonStyle(QuietButton()).padding(.horizontal,12)
    }

    var activity:some View {
        let tasks=displayedTasks
        let multiple=tasks.count>1 && !showingTaskHistory
        let focused=multiple && !listMode
        return VStack(spacing:8) {
            if m.activityFocus != nil {
                Button("全部任务"){m.activityFocus=nil}.buttonStyle(QuietButton()).font(.system(size:11)).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
            }
            if let plan=m.plan {
                    HStack(spacing:8) {
                    SourceIcon(source:Source(.detail,"list.bullet"),size:20).frame(width:PanelGrid.slot)
                    Button {Source(plan.destination,"list.bullet").open(plan.title,details:plan.summary)} label: {
                        stageContent(plan)
                    }.buttonStyle(QuietButton()).frame(maxWidth:.infinity,alignment:.leading)
                    NotificationRemoval(help:"移除进度记录，保留原任务") {try? FileManager.default.removeItem(at:m.planFile);m.plan=nil;m.lastSnapshot=nil}
                    }.modifier(NotificationRowStyle())
            }
            if multiple {deckControls(tasks)}
            if focused {taskDeck(tasks)}
            ForEach(taskClients,id:\.self) {client in
                let reports=m.reportedTasks.filter{taskClient($0.client)==client}
                let automatic=tasks.filter{taskClient($0.client)==client}
                let application=m.clients.first{taskClient($0.name)==client}
                let source=Source(.application(automatic.first?.bundleIdentifier ?? application?.id ?? (client=="Codex" ? "com.openai.codex":client=="TRAE" ? "cn.trae.app":"com.openai.chat")))
                    VStack(spacing:8) {
                        ForEach(reports) {task in
                            HStack(spacing:8) {
                                SourceIcon(source:source,size:20).frame(width:PanelGrid.slot)
                                Button {Source(task.plan.destination).open(task.plan.title,details:task.plan.summary)} label: {stageContent(task.plan,client:task.client)}
                                    .buttonStyle(QuietButton()).frame(maxWidth:.infinity,alignment:.leading)
                                NotificationRemoval(help:"移除进度记录，保留原任务") {m.removeReportedTask(task)}
                            }.modifier(NotificationRowStyle())
                        }
                        if !focused {ForEach(automatic) {task in taskRow(task)}}
                        if reports.isEmpty && automatic.isEmpty,let application {
                            HStack(spacing:8) {
                                SourceIcon(source:source,size:20).frame(width:PanelGrid.slot)
                                Button {source.open(client)} label: {
                                    HStack(spacing:8) {ActivityGlyph(size:14,active:m.expanded);Text("正在处理");Spacer();Text("客户端未提供步骤").font(.system(size:10)).foregroundStyle(.secondary)}
                                        .frame(minHeight:30)
                                }.buttonStyle(QuietButton())
                                NotificationRemoval(help:"移除显示，保留客户端原任务") {m.hiddenClients.insert(application.id)}
                            }.modifier(NotificationRowStyle())
                        }
                    }
            }
            if m.fraction != nil {
                HStack {
                    JumpRow(source:m.activeSource,title:m.title,details:m.task.isEmpty ? "本轮专注剩余 "+m.detail:m.title+" · "+m.detail,iconSize:20) {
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
                }.modifier(NotificationRowStyle())
            }
            if !m.task.isEmpty && (m.deadline != nil || m.paused != nil) {
                JumpRow(source:Source(.detail,"timer",.orange),title:m.paused == nil ? "专注中":"已暂停",details:"本轮专注剩余 "+m.focusDetail,iconSize:20) {
                    HStack {
                        Text(m.paused == nil ? "专注中":"已暂停")
                        Spacer()
                        taskTag(m.focusDetail)
                    }
                }.modifier(NotificationRowStyle())
            }
        }.font(.system(size:12,weight:.medium)).padding(.leading,PanelGrid.inset).padding(.trailing,PanelGrid.trailing)
    }
    func taskClient(_ name:String)->String {name.lowercased().hasPrefix("trae") ? "TRAE":name}
    var displayedTasks:[AutomaticTask] {
        var seen=Set<String>()
        return m.automaticTasks.filter{task in
            if let focus=m.activityFocus,task.bundleIdentifier != focus {return false}
            guard seen.insert(task.id).inserted,showingTaskHistory || task.status == .active || task.status == .waiting else {return false}
            if case .conversation=task.destination {return !m.reportedTasks.contains{$0.plan.destination==task.destination}}
            return true
        }
    }
    var taskClients:[String] {
        let fallback=m.clients.filter{$0.signal == .active && !m.hiddenClients.contains($0.id) && (m.activityFocus==nil || m.activityFocus==$0.id)}.map{taskClient($0.name)}
        return Array(Set(displayedTasks.map{taskClient($0.client)}+m.reportedTasks.map{taskClient($0.client)}+fallback)).sorted()
    }
    func taskTag(_ text:String)->some View {
        Text(text).font(RowTypography.status).monospacedDigit().lineLimit(1)
            .foregroundStyle(text=="失败" ? Color.orange:["已完成","已暂停","已中断","已取消"].contains(text) ? Color.secondary:Color.primary)
    }
    func automaticContent(_ task:AutomaticTask)->some View {
        HStack(spacing:10) {
            VStack(alignment:.leading,spacing:4) {
                Text(task.title).font(RowTypography.title).lineLimit(1).truncationMode(.middle)
                if let step=task.currentStep,!step.isEmpty,step != task.title {
                    Text(step).font(RowTypography.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            if task.status == .active && !task.steps.isEmpty && task.completedSteps < task.steps.count {
                Text("已完成 \(task.completedSteps)/\(task.steps.count) 步")
                    .font(RowTypography.metric).monospacedDigit().foregroundStyle(.secondary).fixedSize()
            } else {
                taskTag(task.status.label).fixedSize()
            }
        }
        .frame(minHeight:32)
        .accessibilityElement(children:.combine)
        .accessibilityValue(task.client+"，"+task.status.label)
    }
    func stageContent(_ plan:StagePlan,client:String="FlowCloud")->some View {
        HStack(spacing:8) {
        VStack(alignment:.leading,spacing:4) {
            HStack {
                Text(plan.title).font(.system(size:13,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength:8)
                ActivityGlyph(size:14,active:m.expanded && !plan.finished)
            }
            HStack(spacing:8) {
                Text(client+" · "+(plan.finished ? "全部步骤已完成":plan.steps[plan.current])).font(RowTypography.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength:0)
                Text("\(plan.current)/\(plan.steps.count) 步").font(RowTypography.metric).monospacedDigit().foregroundStyle(.primary)
            }
            ActivityTrack(steps:plan.steps.indices.map{$0<plan.current ? .completed:$0==plan.current ? .active:.waiting},active:m.expanded && !plan.finished)
        }.padding(.vertical,2).frame(maxWidth:.infinity,alignment:.leading)
        taskTag(plan.finished ? "已完成":"进行中").frame(width:64,alignment:.trailing)
        Image(systemName:"chevron.right").font(.system(size:10)).foregroundStyle(.tertiary).frame(width:12)
        }
    }
    var sections:some View {
        HStack(spacing:10) {
            FluidTabs(selection:$m.section,compact:true).frame(width:m.contentWidth<420 ? 140:150,height:40)
            HStack(spacing:6) {
                Image(systemName:"magnifyingglass").font(PanelIcon.action).foregroundStyle(.secondary)
                TextField(m.contentWidth<420 && !searching && query.isEmpty ? "":searchPlaceholder,text:$query)
                    .textFieldStyle(.plain).font(.system(size:13)).focused($searching).accessibilityLabel(searchPlaceholder)
            }.padding(.horizontal,12).frame(height:40).modifier(PanelCardSurface(selected:searching))
                .help(searchPlaceholder)
            if m.contentWidth>=420 {
            Text("\(sectionCount)").font(.system(size:11,weight:.medium)).monospacedDigit().foregroundStyle(.secondary)
                .frame(minWidth:20,minHeight:20).background(Color.primary.opacity(0.055),in:Circle())
            }
            Button(action:clearSection) {
                RemovalGlyph(width:40,height:40)
            }.foregroundStyle(.secondary)
                .buttonStyle(QuietButton())
                .help(m.section == .aesthetics ? "清空所有审美图片":"清除当前分类")
                .accessibilityLabel(m.section == .aesthetics ? "清空所有审美图片":"清除当前分类")
            Menu {
                if m.section == .aesthetics {
                    Button("新建分组…") {aestheticAction = .createGroup}
                    Button("上传图片…") {aestheticAction = .upload}
                    Button("选择多张图片") {aestheticAction = .select}
                    Button("导出全部图片…") {aestheticAction = .exportAll}.disabled(aestheticStore.items.isEmpty || aestheticStore.isExporting)
                    Button("导出当前范围…") {aestheticAction = .export}.disabled(aestheticStore.items.isEmpty || aestheticStore.isExporting)
                    Divider()
                }
                Button(m.deadline != nil ? "暂停专注":m.paused != nil ? "继续专注":"专注 25 分钟",action:m.toggle)
                if m.deadline != nil || m.paused != nil {Button("结束专注") {m.deadline=nil;m.paused=nil;m.refresh()}}
                Button(lightAppearance ? "切换暗色":"切换亮色") {withAnimation(reduce ? nil:.spring(response:0.38,dampingFraction:0.6)) {lightAppearance.toggle()}}
                Button("管理通知连接…") {actions.bridge()}
                Button("选区录屏") {capture(true,selection:true)}.disabled(recorder.active || m.busy)
                Button("退出 FlowCloud") {NSApp.terminate(nil)}
            } label:{Image(systemName:"gearshape").font(PanelIcon.action).frame(width:40,height:40)}
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().modifier(TextAction(pressed:false)).accessibilityLabel("工具与设置")
        }.buttonStyle(.plain).frame(height:40)
    }
    private var searchPlaceholder:String {
        switch m.section {
        case .notifications:return "搜索通知…"
        case .shelf:return "搜索文件…"
        case .favorites:return "搜索收藏…"
        case .aesthetics:return "搜索灵感…"
        case .conversion:return "搜索转换任务…"
        }
    }
    private var sectionCount:Int {
        switch m.section {
        case .notifications:return m.visibleMessages.count
        case .shelf:return m.files.count
        case .favorites:return favorites.items.count
        case .aesthetics:return aesthetics.items.count
        case .conversion:return converter.jobs.count
        }
    }
    private func clearSection() {
        switch m.section {
        case .notifications:m.clearNotifications()
        case .shelf:m.files.removeAll();m.fileFeedback=""
        case .favorites:favorites.clear()
        case .aesthetics:aesthetics.clear()
        case .conversion:converter.clear()
        }
    }
    private var captureTools:some View {
        HStack(spacing:12) {
            Button {capture(false)} label:{Label {Text("截图")} icon:{Image(systemName:"viewfinder").font(PanelIcon.action)}}
                .fixedSize(horizontal:true,vertical:false).help("选区截图 · ⌥⌘S").accessibilityLabel("截图").disabled(recorder.active)
            Button {capture(true)} label:{
                Label {
                    if recorder.active {RecordingClock(recorder:recorder).frame(width:32,alignment:.leading)}
                    else {Text("录屏")}
                } icon:{Image(systemName:recorder.active ? "stop.circle.fill":"record.circle").font(PanelIcon.action)}
            }.foregroundStyle(recorder.active ? Color.red:Color.secondary)
                .help(recorder.active ? "停止录屏 · ⌥⌘R":"直接录当前屏幕 · ⌥⌘R")
                .accessibilityLabel(recorder.active ? "停止录屏":"录屏").disabled(recorder.phase == .stopping)
                .contextMenu {Button("选区录屏") {capture(true,selection:true)}.disabled(recorder.active || m.busy)}
            Spacer(minLength:0)
            HStack(spacing:12) {
                HStack(spacing:5) {
                    Image(systemName:"cpu").font(PanelIcon.action)
                    Text(m.cpu).monospacedDigit()
                }
                HStack(spacing:5) {
                    Image(systemName:"memorychip").font(PanelIcon.action)
                    Text(ComputerParameters.memory).monospacedDigit()
                }
            }.foregroundStyle(PanelTone.body).fixedSize()
            Menu {
                Text(ComputerParameters.system)
                Text("处理器 · "+ComputerParameters.processor)
                Text("内存 · "+ComputerParameters.memory)
                Text("CPU 使用 · "+m.cpu)
                Text("磁盘可用 · "+m.disk)
                Text((m.plugged ? "已接电源 · ":"电池 · ")+m.power)
                Divider()
                Button("复制电脑参数") {
                    let value=[ComputerParameters.system,"处理器："+ComputerParameters.processor,"内存："+ComputerParameters.memory,"CPU 使用："+m.cpu,"磁盘可用："+m.disk,(m.plugged ? "已接电源：":"电池：")+m.power].joined(separator:"\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(value,forType:.string)
                }
            } label: {
                Image(systemName:"ellipsis").font(PanelIcon.action).frame(width:24,height:28)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().modifier(TextAction(pressed:false))
                .help("电脑参数 · 查看与复制").accessibilityLabel("电脑参数")
        }.font(.system(size:11,weight:.medium)).foregroundStyle(.secondary)
            .buttonStyle(QuietButton()).frame(height:28).padding(.leading,10)
    }
    var shelfContent:some View {
        let files=m.files.filter{query.isEmpty || $0.lastPathComponent.localizedCaseInsensitiveContains(query)}
        return VStack(spacing:8) {
            if m.files.isEmpty {
                VStack(spacing:7) {
                    Image(systemName:m.dragTarget ? "tray.and.arrow.down.fill":"tray.and.arrow.down")
                        .font(PanelIcon.empty).foregroundStyle(Color.cloudAccent)
                        .symbolEffect(.bounce,value:m.dragTarget && !reduce)
                    Text(m.dragTarget ? "松手暂存":"拖入文件")
                        .font(.system(size:13,weight:.medium))
                }.frame(maxWidth:.infinity).frame(height:110)
            } else if files.isEmpty {
                PanelEmptyState(title:"没有匹配的文件",height:148)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing:8) {
                        ForEach(files,id:\.self) {url in
                            let isDirectory=(try? url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory)==true
                            ZStack(alignment:.bottomTrailing) {
                                Button {
                                    if (try? url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory)==true {fold();NSWorkspace.shared.open(url)}
                                    else {Source(.file(url),"doc").open(url.lastPathComponent)}
                                } label:{
                                    VStack(alignment:.leading,spacing:8) {
                                        Image(nsImage:NSWorkspace.shared.icon(forFile:url.path)).resizable().frame(width:40,height:40)
                                            .frame(maxWidth:.infinity).frame(height:60)
                                        Text(url.lastPathComponent).font(.system(size:14,weight:.semibold)).foregroundStyle(.primary)
                                            .lineLimit(1).truncationMode(.middle).frame(height:20,alignment:.leading)
                                        HStack {
                                            Text(isDirectory ? "文件夹":url.pathExtension.isEmpty ? "文件":url.pathExtension.uppercased())
                                                .font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1)
                                            Spacer(minLength:24)
                                        }.frame(height:24)
                                    }.padding(12).frame(width:140,height:144,alignment:.leading)
                                        .contentShape(RoundedRectangle(cornerRadius:PanelGeometry.cardRadius))
                                }.buttonStyle(PanelCardButtonStyle())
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
                                Button {m.files.removeAll{$0==url};m.fileFeedback=""} label: {
                                    RemovalGlyph(height:24)
                                }.buttonStyle(QuietButton()).padding(.trailing,12).padding(.bottom,12)
                                    .help("移除这项暂存，保留原文件").accessibilityLabel("移除暂存："+url.lastPathComponent)
                            }
                        }
                    }
                }.frame(height:148).scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
            }
            if !m.files.isEmpty {
                HStack {
                    Text("\(m.files.count) 项").monospacedDigit()
                    Spacer()
                    Button("清空"){m.files.removeAll();m.fileFeedback=""}.buttonStyle(QuietButton()).help("只移除暂存引用，保留原文件")
                }.font(.system(size:11)).foregroundStyle(PanelTone.detail).padding(.horizontal,12)
            }
            if !m.fileFeedback.isEmpty && !m.fileFeedback.hasPrefix("已暂存") {
                Text(m.fileFeedback).font(.system(size:10)).foregroundStyle(Color.primary.opacity(0.6)).frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.horizontal,12)
            }
        }.padding(m.files.isEmpty ? 12:0)
            .background(RoundedRectangle(cornerRadius:PanelGeometry.cardRadius,style:.continuous).fill(Color.cloudAccent.opacity(m.dragTarget ? 0.12:m.files.isEmpty ? 0.035:0)))
            .overlay {
                if m.files.isEmpty || m.dragTarget {
                    RoundedRectangle(cornerRadius:PanelGeometry.cardRadius,style:.continuous).strokeBorder(Color.cloudAccent.opacity(m.dragTarget ? 0.6:0.22),style:StrokeStyle(lineWidth:1,dash:[4,5])).allowsHitTesting(false)
                }
            }
            .animation(motion,value:m.dragTarget)
    }
    private var notificationOverview:some View {
        let health=[m.taskHealth,m.linked && !m.trusted ? m.noticeHealth.replacingOccurrences(of:"第三方通知 · ",with:""):"",live.meetingHealth].filter{!$0.isEmpty}
        let hasHistory=m.automaticTasks.contains{$0.status != .active && $0.status != .waiting}
        return Group {
            if !health.isEmpty || !live.musicHealth.isEmpty || hasHistory {
                HStack(spacing:8) {
                    if let first=health.first {
                        Button {actions.bridge()} label: {
                            HStack(spacing:8) {
                                Image(systemName:"info.circle").frame(width:PanelGrid.slot)
                                Text(health.allSatisfy{$0.contains("辅助功能") && $0.contains("授权")} ? "辅助功能待授权":first).lineLimit(1)
                            }
                        }.help(health.joined(separator:"\n"))
                    }
                    if !live.musicHealth.isEmpty {
                        Button(live.musicHealth=="连接音乐状态" ? "连接音乐":live.musicHealth) {
                            if live.musicHealth=="连接音乐状态" {live.connectMusic()} else {live.refresh()}
                        }.lineLimit(1).help(live.musicHealth)
                    }
                    Spacer(minLength:4)
                    taskHistory
                }.buttonStyle(QuietButton()).font(.system(size:10)).foregroundStyle(.secondary)
                    .frame(height:24).padding(.horizontal,12)
            }
        }
    }
    var notificationContent:some View {
        VStack(spacing:8) {
                notificationOverview
                if m.plan != nil || !taskClients.isEmpty || m.fraction != nil || (!m.task.isEmpty && (m.deadline != nil || m.paused != nil)) {activity}
                if live.music != nil || !live.meetings.isEmpty {LiveActivityView(watcher:live,showsHealth:false)}
                if !converter.pending.isEmpty {
                    VStack(spacing:8) {
                        ForEach(converter.pending) {job in
                            Button {
                                converter.select(job.id)
                                m.section = .conversion
                            } label: {
                                HStack(spacing:8) {
                                    ActivityGlyph(size:16,active:m.expanded && job.status != .queued).frame(width:PanelGrid.slot)
                                    VStack(alignment:.leading,spacing:4) {
                                        HStack {
                                            Text(job.source.lastPathComponent).font(.system(size:13,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                                            Spacer(minLength:4)
                                        }
                                        ActivityTrack(active:m.expanded && job.status != .queued)
                                    }
                                    taskTag(job.status.rawValue).frame(width:64,alignment:.trailing)
                                    Text(job.target.label).font(RowTypography.detail).foregroundStyle(.secondary).fixedSize()
                                    Image(systemName:"chevron.right").font(.system(size:10,weight:.regular)).foregroundStyle(.tertiary)
                                }.frame(minHeight:38).contentShape(Rectangle())
                            }.buttonStyle(QuietButton()).modifier(NotificationRowStyle())
                        }
                    }.font(.system(size:12,weight:.medium)).padding(.leading,PanelGrid.inset).padding(.trailing,PanelGrid.trailing)
                }
                if !m.visibleMessages.isEmpty {
                    let entries=m.visibleMessages.filter{query.isEmpty || $0.text.localizedCaseInsensitiveContains(query)}
                    VStack(spacing:8) {
                        notificationFilters
                        if entries.isEmpty {PanelEmptyState(title:"没有匹配的通知",height:72)}
                        else {ForEach(entries){entry in row(entry).frame(minHeight:48)}}
                    }.padding(.leading,PanelGrid.inset).padding(.trailing,PanelGrid.trailing)
                } else if !m.hasActivity && converter.pending.isEmpty && live.music==nil && live.meetings.isEmpty {
                    PanelEmptyState(title:"暂无通知",symbol:"bell",height:56)
                }
        }
    }
    var notificationGroups:[String] {
        var seen=Set<String>()
        return m.messages.map{$0.source.group}.filter{seen.insert($0).inserted}
    }
    var content:some View {
        VStack(spacing:8) {
            sections.modifier(PanelEntrance(progress:reduce || m.expanded ? 1:0,stage:0))
            Group {
            if m.section == .conversion {ConversionView(store:converter,owner:flowPanel,interacting:Binding(get:{m.favoriteInteraction},set:{m.favoriteInteraction=$0}),dropping:m.dragTarget,query:query,keepVisible:{m.receivedContent(.conversion)})}
            else if m.section == .aesthetics {AestheticsView(store:aesthetics,owner:flowPanel,requestKeyboard:{NSApp.activate(ignoringOtherApps:true);flowPanel.makeKeyAndOrderFront(nil)},interacting:Binding(get:{m.favoriteInteraction},set:{m.favoriteInteraction=$0}),dropping:m.dragTarget,active:m.expanded,search:query,command:$aestheticAction)}
            else if m.section == .favorites {FavoritesView(store:favorites,interacting:Binding(get:{m.favoriteInteraction},set:{m.favoriteInteraction=$0}),requestKeyboard:{NSApp.activate(ignoringOtherApps:true);flowPanel.makeKeyAndOrderFront(nil)},owner:flowPanel,query:query)}
            else if m.shelf {shelfContent}
            else {
                VStack(spacing:12) {
                    if !devices.connected.isEmpty {
                        CompactScrollView(maximumHeight:92) {
                            VStack(spacing:8) {ForEach(devices.connected) {device in DeviceBadge(device:device)}}
                        }
                    }
                    CompactScrollView(maximumHeight:devices.connected.isEmpty ? 240:208) {notificationContent}
                }
            }
            }.modifier(PanelEntrance(progress:reduce || m.expanded ? 1:0,stage:1))
            captureTools.modifier(PanelEntrance(progress:reduce || m.expanded ? 1:0,stage:2))
        }.padding(PanelGeometry.inset)
        .animation(.easeOut(duration:0.18),value:m.messages.count)
        .animation(.easeOut(duration:0.18),value:m.hasActivity)
        .animation(.easeOut(duration:0.18),value:m.files.count)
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
        let showingDevice=connections.current != nil && !m.expanded && !m.banner
        let showing=m.expanded || m.banner || showingDevice
        let width=m.expanded ? m.contentWidth:(showing ? m.previewWidth:m.triggerWidth)
        let height=m.expanded ? expandedHeight:(showingDevice ? DevicePresentation.height:(m.banner ? 44:8))
        ZStack(alignment:.top) {
            Color.clear
            // One surface stays alive through banner, expansion and rapid reversals.
            ZStack(alignment:.top) {
                content.frame(width:m.contentWidth).fixedSize(horizontal:false,vertical:true)
                    .opacity(reduce && !m.expanded ? 0:1)
                    .onGeometryChange(for:CGFloat.self){$0.size.height} action:{expandedHeight=$0}
                    .allowsHitTesting(m.expanded)
                    .accessibilityHidden(!m.expanded)
                if let e=m.preview {
                    Button {e.source.open(e.text,details:e.details,notificationApp:e.notificationKey?.bundleIdentifier)} label:{
                        NoticeLabel(entry:e).frame(width:m.previewWidth)
                    }.buttonStyle(.plain)
                        .opacity(m.expanded || !m.banner ? 0:1)
                        .animation(nil,value:showingDevice)
                        .allowsHitTesting(!m.expanded && m.banner)
                        .accessibilityHidden(m.expanded || !m.banner)
                }
                DeviceConnectionPopup(event:connections.current,visible:showingDevice,obscured:m.expanded || m.banner) {event in
                    Source(.bluetooth).open(event.device.name)
                }.frame(width:m.previewWidth)
            }.frame(width:width,height:height,alignment:.top)
                .modifier(LiquidSurface(neckWidth:m.neckWidth,cornerRadius:PanelGeometry.outerRadius))
                .overlay(alignment:.leading){if m.expanded {resizeEdge(true)}}
                .overlay(alignment:.trailing){if m.expanded {resizeEdge(false)}}
                .onChange(of:height,initial:true){_,new in m.surfaceHeight=new;track()}
                .onDrop(of:[UTType.fileURL.identifier,UTType.url.identifier,UTType.plainText.identifier,UTType.image.identifier,UTType.html.identifier],delegate:FileDrop(m:m))
                .modifier(NotchSlide(progress:reduce ? 1:(showing ? 1:0),retreat:m.bar+8))
                .opacity(reduce && !m.expanded && !m.banner && !showingDevice ? 0:1)
                .allowsHitTesting(m.expanded || m.banner || showingDevice)
                .accessibilityHidden(!m.expanded && !m.banner && !showingDevice)
        }

        .padding(.top,8)
        .clipped()
        .animation(reduce || m.expanded ? motion:.timingCurve(0.32,0,0.24,1,duration:0.43),value:m.expanded)
        .animation(motion,value:m.banner)
        .animation(reduce ? .easeOut(duration:0.14):.spring(response:0.46,dampingFraction:0.86),value:connections.current?.id)
        .animation(.easeOut(duration:reduce ? 0.12:0.18),value:expandedHeight)
        .animation(reduce || m.resizing ? nil:motion,value:m.contentWidth)
        .onChange(of:m.contentWidth){positionPanel()}
        .onChange(of:m.triggerWidth){positionPanel()}
        .onChange(of:m.compactApplications){_,apps in
            if let focus=m.activityFocus,!apps.contains(focus) {m.activityFocus=nil}
        }
        .onChange(of:m.expanded){if !m.expanded {m.favoriteInteraction=false;m.searchInteraction=false;searching=false;flowPanel.resignKey()}}
        .onChange(of:m.section){query="";searching=false}
        .onChange(of:searching){if searching {NSApp.activate(ignoringOtherApps:true);flowPanel.makeKeyAndOrderFront(nil)};m.searchInteraction=searching}
        .onReceive(NotificationCenter.default.publisher(for:NSMenu.didBeginTrackingNotification)){_ in m.popupTracking=true}
        .onReceive(NotificationCenter.default.publisher(for:NSMenu.didEndTrackingNotification)){_ in m.popupTracking=false}
        .onExitCommand {fold()}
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
        !m.busy && !dialogActive && !(m.section == .aesthetics && info.hasItemsConforming(to:[AestheticArchive.dragType.identifier])) && info.hasItemsConforming(to:m.section == .conversion ? [UTType.fileURL.identifier]:[UTType.fileURL.identifier,UTType.url.identifier,UTType.plainText.identifier,UTType.image.identifier,UTType.html.identifier])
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
        if m.section == .aesthetics,!info.hasItemsConforming(to:[UTType.fileURL.identifier]),info.hasItemsConforming(to:[UTType.image.identifier]) {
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
            let providers=info.itemProviders(for:[UTType.url.identifier,UTType.plainText.identifier,UTType.html.identifier])
            for provider in providers.prefix(8) {
                let type=provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) ? UTType.url.identifier:UTType.plainText.identifier
                provider.loadItem(forTypeIdentifier:type,options:nil) {item,_ in
                    let text=(item as? URL)?.absoluteString ?? (item as? String) ?? (item as? Data).flatMap{String(data:$0,encoding:.utf8)}
                    if provider.hasItemConformingToTypeIdentifier(UTType.html.identifier) {
                        provider.loadItem(forTypeIdentifier:UTType.html.identifier,options:nil) {item,_ in
                            let html=(item as? String) ?? (item as? Data).flatMap{String(data:$0,encoding:.utf8)}
                            DispatchQueue.main.async {receive(text,html:html,collectingImages:collectingImages)}
                        }
                    } else {
                        DispatchQueue.main.async {receive(text,collectingImages:collectingImages)}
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
    private func receive(_ text:String?,html:String?=nil,collectingImages:Bool) {
        let link=text.flatMap{FavoriteParser.input($0)?.url}
        if let html,let image=ImageCollection.droppedImage(html) {
            m.section = .aesthetics
            _ = aestheticStore.add(url:link ?? image,image:image)
        } else if collectingImages || link.map({ImageCollection.isImageURL($0) || ImageCollection.isImagePage($0)}) == true {
            m.section = .aesthetics
            if let text {aestheticStore.add(text)} else {aestheticStore.feedback="未能读取图片链接"}
        } else if let text {_ = favoriteStore.add(text)}
        else {favoriteStore.feedback="未能读取内容，请粘贴后收藏"}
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
        dialog.informativeText = "读取客户端提供的任务列表和步骤，以及微信、飞书的系统横幅。内容仅保存在本机；未提供的步骤和状态不会推算。"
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
        } else { model.notificationFocus=nil;model.pendingVisit=nil;model.banner=false;model.signal = .checking;model.automaticTasks=[];model.taskHealth="";noticeStream=NotificationStream() }
    }
    @objc func hitNotch(){
        let r=hitPanel.frame
        if let event=NSApp.currentEvent, event.type == .leftMouseUp,
           NSEvent.mouseLocation.x<r.minX+6+model.wingWidth {
            if screenRecorder.active {screenRecorder.stop();return}
            if model.banner,let notice=model.preview {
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
            if model.chat,let task=model.automaticTasks.first(where:{$0.status == .active}) {Source(task.destination).open(task.title,details:task.summary);return}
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
        model.alert("流体云 · 横幅展示测试",Source(.detail,"bell.fill"),"此测试仅验证浮窗显示，不代表已收到第三方通知。",ephemeral:true,record:false)
    }
    @objc func previewBluetooth(_ sender:NSMenuItem) {
        hidden=false
        fold()
        showPanel()
        let device=deviceWatcher.connected.first ?? ConnectedDevice(id:"preview",name:"AirPods Pro",symbol:"airpodspro")
        devicePresentation.enqueue(device,connected:sender.tag != 2,preview:true)
    }
    @objc func shot() { capture(false) }
    @objc func movie() { capture(true) }
    @objc func selectedMovie() {capture(true,selection:true)}
}
let actions = MenuActions()
let status = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
status.button?.image = NSImage(systemSymbolName:"capsule.fill",accessibilityDescription:"FlowCloud")
let menu = NSMenu()
for (name,selector) in [("显示或隐藏浮窗",#selector(MenuActions.togglePanel)),("选区截图",#selector(MenuActions.shot))] {
    menu.addItem(withTitle:name,action:selector,keyEquivalent:"").target = actions
}
let recordingMenuItem=menu.addItem(withTitle:"录屏",action:#selector(MenuActions.movie),keyEquivalent:"")
recordingMenuItem.target=actions
menu.addItem(withTitle:"选区录屏",action:#selector(MenuActions.selectedMovie),keyEquivalent:"").target=actions
menu.addItem(.separator())
let appUpdater = MainActor.assumeIsolated {
    let updater = AppUpdater()
    updater.addMenuItems(to: menu)
    return updater
}
menu.addItem(.separator())
menu.addItem(withTitle:"退出 FlowCloud",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
menu.insertItem(noticeStatus,at:0)
menu.insertItem(withTitle:"管理通知连接…",action:#selector(MenuActions.bridge),keyEquivalent:"",at:1).target=actions
menu.insertItem(withTitle:"测试刘海横幅",action:#selector(MenuActions.testNotice),keyEquivalent:"",at:2).target=actions
menu.insertItem(withTitle:"预览蓝牙连接动效",action:#selector(MenuActions.previewBluetooth(_:)),keyEquivalent:"",at:3).target=actions
let disconnectionPreview=NSMenuItem(title:"预览蓝牙断开动效",action:#selector(MenuActions.previewBluetooth(_:)),keyEquivalent:"")
disconnectionPreview.tag=2;disconnectionPreview.target=actions
menu.insertItem(disconnectionPreview,at:4)
status.menu = menu
updateBanners()
Timer.scheduledTimer(withTimeInterval:0.4,repeats:true){_ in
    updateBanners()
    recordingMenuItem.title=screenRecorder.active ? "停止录屏 · "+screenRecorder.clock:"录屏"
}
NSApp.delegate=screenRecorder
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
flowPanel.acceptsMouseMovedEvents = true
flowPanel.collectionBehavior = [.canJoinAllSpaces,.canJoinAllApplications,.fullScreenAuxiliary,.stationary,.ignoresCycle]
let host = PanelHostingView(rootView:Cloud(m:model))
host.sizingOptions = []
flowPanel.contentView = host
hitPanel.isOpaque=false
hitPanel.backgroundColor = NSColor.black.withAlphaComponent(0.015)
hitPanel.hasShadow=false
hitPanel.hidesOnDeactivate=false
hitPanel.acceptsMouseMovedEvents=true
hitPanel.collectionBehavior=flowPanel.collectionBehavior
hitPanel.level=NSWindow.Level(rawValue:flowPanel.level.rawValue+1)
let trigger=Trigger(title:"",target:actions,action:#selector(MenuActions.hitNotch))
trigger.isBordered=false
trigger.registerForDraggedTypes([.fileURL,.URL,.string,.html,.png,.tiff])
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
    model.receiveReports(reports,completed:completed)
}
model.onTaskDismiss={taskReports.dismiss($0)}
Timer.scheduledTimer(withTimeInterval:1,repeats:true){_ in model.refresh(); updateLinks();taskReports.scan() }
downloadShelf?.refresh()
let downloadTimer=Timer(timeInterval:2,repeats:true){_ in downloadShelf?.refresh()}
RunLoop.main.add(downloadTimer,forMode:.common)
liveActivities.refresh()
let liveTimer=Timer(timeInterval:2,repeats:true){_ in liveActivities.refresh()}
RunLoop.main.add(liveTimer,forMode:.common)
deviceWatcher.onChange={device,connected in
    devicePresentation.enqueue(device,connected:connected)
    model.alert(device.name+(connected ? " 已连接":" 已断开"),Source(.bluetooth,device.symbol),device.batteryLabel,capsule:false)
}
deviceWatcher.refresh()
let deviceTimer=Timer(timeInterval:2,repeats:true){_ in deviceWatcher.refresh()}
RunLoop.main.add(deviceTimer,forMode:.common)
// Update click-through on pointer movement; the timer only maintains hover deadlines.
let pointerEvents:NSEvent.EventTypeMask=[.mouseMoved,.leftMouseDragged,.rightMouseDragged]
let localPointer=NSEvent.addLocalMonitorForEvents(matching:pointerEvents){event in track();return event}
let globalPointer=NSEvent.addGlobalMonitorForEvents(matching:pointerEvents){_ in track()}
let trackingTimer=Timer(timeInterval:0.025,repeats:true){_ in
    track()
}
RunLoop.main.add(trackingTimer,forMode:.common)
hoverContext.refresh()
let contextTimer=Timer(timeInterval:0.15,repeats:true){_ in hoverContext.refresh()}
RunLoop.main.add(contextTimer,forMode:.common)
let outsideClick=NSEvent.addGlobalMonitorForEvents(matching:.leftMouseDown){_ in
    if model.expanded && !dialogActive && !model.popupTracking {fold()}
}
app.run()
