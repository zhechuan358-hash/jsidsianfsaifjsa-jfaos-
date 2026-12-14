import Foundation

final class TaskReports {
    private let directory: URL
    private let receive: ([ReportedTask],[ReportedTask]) -> Void
    private let queue=DispatchQueue(label:"local.flowcloud.task-reports",qos:.utility)
    private var reading=false
    private var previous=[String:StagePlan]()
    private var initialized=false
    private var dismissed=[String:Date]()
    func dismiss(_ task:ReportedTask) {
        dismissed=dismissed.filter{Date().timeIntervalSince($0.value)<3600}
        dismissed[task.id]=task.revision;previous[task.id]=nil
    }
    init(directory: URL=FileManager.default.temporaryDirectory.appendingPathComponent("local.flowcloud-tasks"),receive: @escaping ([ReportedTask],[ReportedTask]) -> Void) {
        self.directory=directory;self.receive=receive
    }
    static func read(_ directory: URL,now: Date=Date()) -> [ReportedTask] {
        let files=(try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey])) ?? []
        return files.filter{$0.pathExtension=="task"}.sorted{$0.lastPathComponent<$1.lastPathComponent}.prefix(24).compactMap {file in
            let parts=file.deletingPathExtension().lastPathComponent.components(separatedBy:"--")
            guard parts.count==2,["trae","codex","chatgpt"].contains(parts[0]),UUID(uuidString:parts[1]) != nil,
                  let info=try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey]),
                  info.isRegularFile==true,info.isSymbolicLink != true,(info.fileSize ?? Int.max)<8192,
                  let modified=info.contentModificationDate,now.timeIntervalSince(modified)<3600,
                  let raw=try? String(contentsOf:file,encoding:.utf8),let plan=StagePlan(raw) else {return nil}
            return ReportedTask(id:file.lastPathComponent,client:parts[0]=="trae" ? "TRAE":parts[0]=="codex" ? "Codex":"ChatGPT",plan:plan,file:file,revision:modified)
        }
    }
    func scan() {
        guard !reading else {return};reading=true
        queue.async {
            let snapshot=Self.read(self.directory)
            DispatchQueue.main.async {
                let reports=snapshot.filter{self.dismissed[$0.id] != $0.revision}
                for task in reports {self.dismissed[task.id]=nil}
                let completed=self.initialized ? reports.filter{$0.plan.finished && self.previous[$0.id] != $0.plan}:[]
                self.initialized=true
                self.previous=Dictionary(uniqueKeysWithValues:reports.map{($0.id,$0.plan)})
                self.receive(reports.filter{!$0.plan.finished},completed);self.reading=false
            }
        }
    }
}
