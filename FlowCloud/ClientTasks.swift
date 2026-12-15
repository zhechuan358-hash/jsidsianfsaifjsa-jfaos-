import AppKit
import ApplicationServices
import SQLite3

struct ClientTaskSnapshot {
    var tasks=[AutomaticTask]()
    var signal:ClientSignal = .limited
    var complete=true
}

// Reads only task containers and controls. Message bodies and composer values are excluded.
final class ClientTaskReader {
    private var prepared=Set<pid_t>()
    private let codex:CodexTaskReader
    init(codexDirectory:URL=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")) {
        codex=CodexTaskReader(directory:codexDirectory)
    }
    func read(_ bundle:String,name:String,pid:pid_t,authorized:Bool)->ClientTaskSnapshot {
        if bundle=="com.openai.codex" {
            let local=codex.read()
            if !local.isEmpty {
                return ClientTaskSnapshot(tasks:local,signal:local.contains{$0.status == .active} ? .active:.idle,complete:codex.complete)
            }
        }
        var result=authorized ? readAccessibility(bundle,name:name,pid:pid):ClientTaskSnapshot(complete:false)
        if result.tasks.contains(where:{$0.status == .active}) {result.signal = .active}
        return result
    }
    private func readAccessibility(_ bundle:String,name:String,pid:pid_t)->ClientTaskSnapshot {
        let root=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root,0.06)
        if prepared.insert(pid).inserted {
            for key in ["AXManualAccessibility","AXEnhancedUserInterface"] {
                if attribute(root,key) as? Bool == true {continue}
                var settable:DarwinBoolean=false
                if AXUIElementIsAttributeSettable(root,key as CFString,&settable) == .success,settable.boolValue {
                    _ = AXUIElementSetAttributeValue(root,key as CFString,kCFBooleanTrue)
                }
            }
        }
        guard var windows=attribute(root,"AXWindows") as? [AXUIElement],!windows.isEmpty else {
            prepared.remove(pid)
            return ClientTaskSnapshot(complete:false)
        }
        if let preferred=attribute(root,"AXFocusedWindow") ?? attribute(root,"AXMainWindow"),
           let index=windows.firstIndex(where:{CFEqual($0,preferred)}) {windows.insert(windows.remove(at:index),at:0)}
        var result=ClientTaskSnapshot(),seenButton=false,active=false,count=0
        let deadline=ProcessInfo.processInfo.systemUptime+0.60
        for window in windows.prefix(4) {
            var stack=[window],occurrences=[String:Int](),selected:String?,plans=[[AutomaticTaskStep]]()
            let scope=attribute(window,"AXTitle") as? String ?? name
            while let node=stack.popLast() {
                count+=1
                guard count<=1800,ProcessInfo.processInfo.systemUptime<deadline else {result.complete=false;break}
                let role=attribute(node,"AXRole") as? String ?? ""
                if ["AXTextArea","AXTextField","AXImage"].contains(role) {continue}
                let classes=(attribute(node,"AXDOMClassList") as? [String]) ?? []
                if Self.excludes(classes) {continue}
                if Self.isTaskRow(classes,role:role,bundle:bundle) {
                    let fields=taskFields(node,limit:60,deadline:deadline),labels=fields.labels
                    let titleNode=children(node).first{child in
                        ((attribute(child,"AXDOMClassList") as? [String]) ?? []).contains{$0.contains("__task-title___")}
                    }
                    let title=titleNode.flatMap{taskFields($0,limit:8,deadline:deadline).labels.first} ?? label(node) ?? labels.first{AutomaticTaskStatus.parse($0)==nil && !$0.isEmpty}
                    if let title,!title.isEmpty,title.count<=200 {
                        let occurrence=occurrences[title,default:0];occurrences[title]=occurrence+1
                        let identity=attribute(node,"AXDOMIdentifier") as? String ?? attribute(node,"AXIdentifier") as? String ?? ""
                        let id=bundle+":"+scope+":"+(identity.isEmpty ? title+":"+String(occurrence):identity)
                        let status=labels.filter{$0 != title}.compactMap(AutomaticTaskStatus.parse).first ?? Self.taskStatus(fields.classes) ?? .unknown
                        result.tasks.append(AutomaticTask(id:id,bundleIdentifier:bundle,client:bundle=="com.openai.codex" ? "Codex":name,title:title,status:status,destination:.application(bundle)))
                        if attribute(node,"AXSelected") as? Bool == true || classes.contains(where:{$0.contains("__selected___") || $0=="selected" || $0=="is-selected"}) {selected=id}
                    }
                    continue
                }
                if Self.isPlan(classes) {
                    let steps=planSteps(node,deadline:deadline)
                    if !steps.isEmpty {plans.append(steps)}
                    continue
                }
                if role=="AXButton",attribute(node,"AXEnabled") as? Bool != false {
                    seenButton=true
                    active=active || ["AXDescription","AXTitle","AXIdentifier","AXHelp"].contains {key in
                        (attribute(node,key) as? String).map(ClientSignal.isStop) ?? false
                    }
                }
                if role=="AXStaticText" || role=="AXLink" {continue}
                stack.append(contentsOf:children(node).prefix(250).reversed())
            }
            // A plan is attached only to an explicitly selected task in the same window.
            if plans.count==1,let selected,let index=result.tasks.firstIndex(where:{$0.id==selected}) {result.tasks[index].steps=plans[0]}
            // Read the current task list once, rather than duplicating it across editor windows.
            if !result.complete || !result.tasks.isEmpty {break}
        }
        result.signal=active ? .active:seenButton ? .idle:.limited
        result.tasks=result.tasks.enumerated().sorted {
            if ($0.element.status == .active) != ($1.element.status == .active) {return $0.element.status == .active}
            return $0.offset<$1.offset
        }.prefix(32).map(\.element)
        return result
    }
    static func isTaskRow(_ classes:[String],role:String,bundle:String)->Bool {
        if bundle=="cn.trae.app" || bundle.lowercased().contains("trae") {
            return classes.contains{$0.contains("__task-item___")}
        }
        return role=="AXGroup" && classes.contains("sidebar-item") && classes.contains("cursor-interaction")
    }
    static func isPlan(_ classes:[String])->Bool {
        // These are complete todo lists; collapsed previews and file-diff bars are excluded.
        classes.contains{["core-tasks-list-card__list","icd-tasks-list-card-content-expand","todo-list","plan-list","task-plan"].contains($0)}
    }
    static func taskStatus(_ classes:[String])->AutomaticTaskStatus? {
        if classes.contains(where:{$0.contains("__task-status__complete___")}) {return .completed}
        if classes.contains(where:{$0.contains("__task-status__interrupted___")}) {return .interrupted}
        if classes.contains(where:{$0.contains("__task-status__todo___")}) {return .waiting}
        return nil
    }
    static func stepStatus(_ classes:[String])->AutomaticTaskStatus? {
        for state in [AutomaticTaskStatus.completed,.active,.waiting] {
            let suffix=state == .active ? "in_progress":state == .waiting ? "pending":"completed"
            if classes.contains(where:{$0==suffix || $0=="core-tasks-list-card__row--"+suffix || $0=="core-tasks-list-card__task-icon--"+suffix}) {return state}
        }
        return nil
    }
    static func excludes(_ classes:[String])->Bool {
        classes.contains {value in ["markdown","prose","message-content","monaco-editor"].contains{value==($0) || value.hasPrefix($0+"-")}}
    }
    private func planSteps(_ root:AXUIElement,deadline:Double)->[AutomaticTaskStep] {
        var stack=[root],result=[AutomaticTaskStep](),count=0
        while count<160,ProcessInfo.processInfo.systemUptime<deadline,let node=stack.popLast() {
            count+=1
            let role=attribute(node,"AXRole") as? String ?? ""
            if ["AXTextField","AXTextArea"].contains(role) {continue}
            let classes=(attribute(node,"AXDOMClassList") as? [String]) ?? []
            let isStep=role=="AXCheckBox" || classes.contains{["core-tasks-list-card__row","icd-tasks-list-item-container","todo-item","plan-step","plan-item"].contains($0)}
            if isStep {
                let fields=taskFields(node,limit:24,deadline:deadline),labels=fields.labels
                if let title=label(node) ?? labels.first(where:{AutomaticTaskStatus.parse($0)==nil}),!title.isEmpty,title.count<=1000 {
                    var status=labels.filter{$0 != title}.compactMap(AutomaticTaskStatus.parse).first ?? Self.stepStatus(fields.classes) ?? .unknown
                    if role=="AXCheckBox",let checked=attribute(node,"AXValue") as? NSNumber {status=checked.boolValue ? .completed:.waiting}
                    result.append(AutomaticTaskStep(title:title,status:status))
                }
                continue
            }
            stack.append(contentsOf:children(node).prefix(80).reversed())
        }
        guard stack.isEmpty,result.count<=64 else {return []}
        return result
    }
    private func taskFields(_ root:AXUIElement,limit:Int,deadline:Double)->(labels:[String],classes:[String]) {
        var stack=[root],result=[String](),classes=[String](),count=0
        while let node=stack.popLast(),count<limit,ProcessInfo.processInfo.systemUptime<deadline {
            count+=1
            let role=attribute(node,"AXRole") as? String ?? ""
            classes.append(contentsOf:(attribute(node,"AXDOMClassList") as? [String]) ?? [])
            if ["AXTextArea","AXTextField","AXButton","AXImage"].contains(role) {continue}
            if role=="AXStaticText",let text=attribute(node,"AXValue") as? String,!text.isEmpty {result.append(text)}
            stack.append(contentsOf:children(node).prefix(40).reversed())
        }
        return (result,classes)
    }
    private func label(_ node:AXUIElement)->String? {
        for key in ["AXTitle","AXDescription"] {
            if let text=attribute(node,key) as? String,!text.isEmpty {return text}
        }
        return nil
    }
    private func children(_ node:AXUIElement)->[AXUIElement] {(attribute(node,"AXChildren") as? [AXUIElement]) ?? []}
    private func attribute(_ node:AXUIElement,_ key:String)->CFTypeRef? {
        var value:CFTypeRef?;AXUIElementCopyAttributeValue(node,key as CFString,&value);return value
    }
}

struct CodexTaskEvents {
    var status:AutomaticTaskStatus = .unknown
    var steps=[AutomaticTaskStep]()
    private(set) var turn:String?
    private var rootTurn:String?
    mutating func consume(_ data:Data) {
        guard let row=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
              let payload=row["payload"] as? [String:Any] else {return}
        if row["type"] as? String == "event_msg" {
            switch payload["type"] as? String {
            case "task_started":
                guard let id=payload["turn_id"] as? String,!id.isEmpty else {return}
                turn=id;rootTurn=payload["root_turn_id"] as? String;status = .active;steps=[]
            case "task_complete":
                if matches(payload) {status=payload["error"].map{$0 is NSNull ? .completed:.failed} ?? .completed}
            case "turn_aborted":
                if matches(payload) {status = .interrupted}
            default:break
            }
        }
        guard row["type"] as? String == "response_item",status == .active,
              ["function_call","custom_tool_call"].contains(payload["type"] as? String ?? ""),
              let name=payload["name"] as? String,name.components(separatedBy:".").last=="update_plan",
              let raw=(payload["arguments"] ?? payload["input"]) as? String,let data=raw.data(using:.utf8),
              let plan=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
              let items=plan["plan"] as? [[String:Any]],!items.isEmpty,items.count<=64 else {return}
        var next=[AutomaticTaskStep]()
        for item in items {
            guard let text=item["step"] as? String,!text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,text.count<=1000,
                  let rawStatus=item["status"] as? String,let state=AutomaticTaskStatus.parse(rawStatus) else {return}
            next.append(AutomaticTaskStep(title:text,status:state))
        }
        steps=next
    }
    private func matches(_ payload:[String:Any])->Bool {
        guard let turn else {return true}
        if let id=payload["turn_id"] as? String {return id==turn || id==rootTurn}
        return rootTurn != nil && payload["root_turn_id"] as? String == rootTurn
    }
}

final class CodexTaskReader {
    private let directory:URL
    private struct Cached {
        let file:String
        let identity:String
        let modified:Date
        let size:Int
        let offset:Int
        let anchor:Data
        let events:CodexTaskEvents
    }
    private var cache=[String:Cached]()
    private(set) var complete=false
    init(directory:URL) {self.directory=directory}
    func read()->[AutomaticTask] {
        complete=false
        let database=directory.appendingPathComponent("state_5.sqlite")
        let wal=database.path+"-wal",shared=database.path+"-shm"
        let immutable = !FileManager.default.fileExists(atPath:wal) && !FileManager.default.fileExists(atPath:shared)
        let revision=try? database.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey])
        var location=URLComponents(url:database,resolvingAgainstBaseURL:false)
        if immutable {location?.queryItems=[URLQueryItem(name:"mode",value:"ro"),URLQueryItem(name:"immutable",value:"1")]}
        var handle:OpaquePointer?
        // Closed WAL databases can be read without creating sidecar files. Live WALs use SQLite's normal reader.
        guard sqlite3_open_v2(immutable ? location?.string ?? database.path:database.path,&handle,SQLITE_OPEN_READONLY | SQLITE_OPEN_URI,nil)==SQLITE_OK else {
            if let handle {sqlite3_close(handle)};return []
        }
        defer {sqlite3_close(handle)}
        sqlite3_busy_timeout(handle,25)
        var query:OpaquePointer?
        let suffix=" FROM threads WHERE archived=0 AND COALESCE(source, '') NOT LIKE '%subagent%' ORDER BY updated_at DESC LIMIT 24"
        if sqlite3_prepare_v2(handle,"SELECT id, COALESCE(NULLIF(name, ''), title), rollout_path"+suffix,-1,&query,nil) != SQLITE_OK {
            sqlite3_finalize(query);query=nil
            guard sqlite3_prepare_v2(handle,"SELECT id, title, rollout_path"+suffix,-1,&query,nil)==SQLITE_OK else {return []}
        }
        defer {sqlite3_finalize(query)}
        complete=true
        let sessionRoot=directory.appendingPathComponent("sessions").resolvingSymlinksInPath().path+"/"
        var result=[AutomaticTask](),bytes=0,ids=Set<String>()
        let deadline=ProcessInfo.processInfo.systemUptime+0.45
        var row=sqlite3_step(query)
        while row==SQLITE_ROW {
            defer {row=sqlite3_step(query)}
            func column(_ index:Int32)->String {sqlite3_column_text(query,index).map{String(cString:$0)} ?? ""}
            let id=column(0),title=String(column(1).trimmingCharacters(in:.whitespacesAndNewlines).prefix(200)),path=column(2)
            guard let uuid=UUID(uuidString:id),!title.isEmpty else {continue}
            let file=URL(fileURLWithPath:path).resolvingSymlinksInPath()
            guard file.path.hasPrefix(sessionRoot),file.pathExtension=="jsonl" else {continue}
            ids.insert(id)
            var events=CodexTaskEvents()
            if let info=try? file.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.contentModificationDateKey,.fileResourceIdentifierKey]),info.isRegularFile==true,
               let size=info.fileSize,let modified=info.contentModificationDate {
                let identity=info.fileResourceIdentifier.map{String(describing:$0)} ?? ""
                let cached=cache[id].flatMap{$0.file==file.path && $0.identity==identity ? $0:nil}
                if let cached {events=cached.events}
                if let cached,cached.modified==modified,cached.size==size {events=cached.events}
                else if bytes<4*1024*1024,ProcessInfo.processInfo.systemUptime<deadline,
                        let reader=try? FileHandle(forReadingFrom:file) {
                    defer {try? reader.close()}
                    do {
                        var incremental=cached.map{$0.size<size && size-$0.offset<=512*1024} ?? false
                        if incremental,let cached,!cached.anchor.isEmpty {
                            try reader.seek(toOffset:UInt64(cached.offset-cached.anchor.count))
                            incremental=try reader.read(upToCount:cached.anchor.count)==cached.anchor
                        }
                        let offset=incremental ? (cached?.offset ?? 0):max(0,size-512*1024)
                        if !incremental {events=CodexTaskEvents()}
                        try reader.seek(toOffset:UInt64(offset))
                        let data=try reader.read(upToCount:512*1024) ?? Data();bytes+=data.count
                        var lines=data.split(separator:10,omittingEmptySubsequences:false)
                        if !incremental,offset>0,!lines.isEmpty {lines.removeFirst()}
                        if data.last != 10,!lines.isEmpty {lines.removeLast()}
                        for line in lines {events.consume(Data(line))}
                        let consumed=data.lastIndex(of:10).map{$0+1} ?? 0
                        let anchor=consumed>0 ? Data(data.prefix(consumed).suffix(64)):(incremental ? cached?.anchor ?? Data():Data())
                        cache[id]=Cached(file:file.path,identity:identity,modified:modified,size:size,offset:offset+consumed,anchor:anchor,events:events)
                    } catch {complete=false}
                } else {complete=false}
                if events.status == .active,Date().timeIntervalSince(modified)>900 {events.status = .unknown}
            } else {complete=false;cache[id]=nil}
            result.append(AutomaticTask(id:"codex:"+id,bundleIdentifier:"com.openai.codex",client:"Codex",title:title,status:events.status,steps:events.steps,destination:.conversation(uuid)))
        }
        if row != SQLITE_DONE {complete=false}
        if immutable {
            let after=try? database.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey])
            guard after?.fileSize==revision?.fileSize,after?.contentModificationDate==revision?.contentModificationDate,
                  !FileManager.default.fileExists(atPath:wal),!FileManager.default.fileExists(atPath:shared) else {complete=false;return []}
        }
        cache=cache.filter{ids.contains($0.key)}
        return result
    }
}
