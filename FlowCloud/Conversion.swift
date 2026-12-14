import SwiftUI
import UniformTypeIdentifiers

enum ConversionStatus: String {
    case ready="待转换", queued="排队中", running="转换中", checking="校验中", done="已完成", failed="失败", cancelled="已取消"
    var busy: Bool {self == .queued || self == .running || self == .checking}
}
struct ConversionJob: Identifiable {
    let id=UUID()
    let source: URL
    let kind: ConversionKind?
    var target: ConversionFormat
    var status: ConversionStatus = .ready
    var error=""
    var warning=""
    var outputs=[URL]()
    var note: String {kind?.note(target) ?? "暂不支持此格式"}
}
final class ConversionStore: ObservableObject {
    @Published var jobs=[ConversionJob]()
    @Published var selected: UUID?
    @Published var feedback=""
    @Published var directory=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/FlowCloud转换",isDirectory:true)
    private var pumping=false
    private var runner: Task<[URL],Error>?
    private var cancellation: ConversionCancellation?
    private var runningID: UUID?
    var busy: Bool {jobs.contains{$0.status.busy}}
    var pending: [ConversionJob] {jobs.filter{$0.status.busy}}
    func add(_ urls: [URL]) {
        feedback=""
        var skipped=0
        for raw in urls {
            let url=raw.standardizedFileURL
            guard url.isFileURL else {skipped+=1;continue}
            if jobs.contains(where:{$0.source==url}) {continue}
            guard jobs.count<20 else {skipped+=1;continue}
            let kind=try? ConversionKind.detect(url)
            var job=ConversionJob(source:url,kind:kind,target:kind?.targets(url).first ?? .png)
            if kind == nil {job.status = .failed;job.error="暂不支持此格式"}
            jobs.append(job)
        }
        if skipped>0 {feedback="未加入 \(skipped) 项，最多保留 20 个文件"}
    }
    func target(_ id: UUID,_ target: ConversionFormat) {
        guard let index=jobs.firstIndex(where:{$0.id==id}),!jobs[index].status.busy,
              jobs[index].kind?.targets(jobs[index].source).contains(target)==true else {return}
        jobs[index].target=target;jobs[index].status = .ready;jobs[index].outputs=[];jobs[index].error="";jobs[index].warning=""
    }
    func start() {
        for i in jobs.indices where jobs[i].kind != nil && [.ready,.failed,.cancelled].contains(jobs[i].status) {
            jobs[i].status = .queued;jobs[i].error="";jobs[i].warning=""
        }
        guard !pumping else {return}
        pumping=true
        Task { @MainActor [weak self] in
            guard let self else {return}
            defer {self.pumping=false;self.runner=nil;self.cancellation=nil;self.runningID=nil}
            while let job=self.jobs.first(where:{$0.status == .queued}) {
                let token=ConversionCancellation(),destination=self.directory,id=job.id
                self.cancellation=token
                self.runningID=id
                self.set(id,.running)
                let runner=Task.detached(priority:.utility) { [weak self] in
                    try await ConversionEngine.convert(job.source,to:job.target,directory:destination,cancellation:token) {
                        DispatchQueue.main.async {self?.set(id,.checking)}
                    } warning: {message in
                        DispatchQueue.main.async {
                            if let i=self?.jobs.firstIndex(where:{$0.id==id}) {self?.jobs[i].warning=message}
                        }
                    }
                }
                self.runner=runner
                do {
                    let outputs=try await runner.value
                    if let i=self.jobs.firstIndex(where:{$0.id==id}) {
                        self.jobs[i].outputs=outputs;self.jobs[i].status = .done
                    }
                } catch is CancellationError {self.set(id,.cancelled)}
                catch {
                    if let i=self.jobs.firstIndex(where:{$0.id==id}) {
                        self.jobs[i].status = .failed;self.jobs[i].error=error.localizedDescription
                    }
                }
                self.runner=nil;self.cancellation=nil;self.runningID=nil
            }
        }
    }
    private func set(_ id: UUID,_ status: ConversionStatus) {
        if let i=jobs.firstIndex(where:{$0.id==id}),jobs[i].status.busy {jobs[i].status=status}
    }
    func cancel() {
        for i in jobs.indices where jobs[i].status == .queued {jobs[i].status = .cancelled}
        cancellation?.cancel();runner?.cancel()
    }
    func remove(_ id: UUID) {
        if runningID==id {cancellation?.cancel();runner?.cancel()}
        jobs.removeAll{$0.id==id}
        if selected==id {selected=nil}
    }
    func clear() {
        cancellation?.cancel();runner?.cancel()
        jobs.removeAll();selected=nil;feedback=""
    }
    func select(_ id: UUID) {selected=id}
}
let conversionStore=ConversionStore()

struct ConversionView: View {
    @ObservedObject var store: ConversionStore
    let owner: NSWindow
    @Binding var interacting: Bool
    @State private var dropping=false
    func chooseFiles() {
        interacting=true
        NSApp.activate(ignoringOtherApps:true)
        owner.makeKeyAndOrderFront(nil)
        let panel=NSOpenPanel();panel.allowsMultipleSelection=true;panel.canChooseDirectories=false;panel.prompt="加入转换"
        panel.beginSheetModal(for:owner) {response in
            if response == .OK {store.add(panel.urls)}
            interacting=false
        }
    }
    func chooseDirectory() {
        interacting=true
        NSApp.activate(ignoringOtherApps:true)
        owner.makeKeyAndOrderFront(nil)
        let panel=NSOpenPanel();panel.canChooseDirectories=true;panel.canChooseFiles=false;panel.canCreateDirectories=true;panel.prompt="输出到这里"
        panel.beginSheetModal(for:owner) {response in
            if response == .OK,let url=panel.url {store.directory=url}
            interacting=false
        }
    }
    func row(_ job: ConversionJob) -> some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:10) {
                Button {store.select(job.id)} label: {
                    HStack(spacing:10) {
                        Image(nsImage:NSWorkspace.shared.icon(forFile:job.source.path)).resizable().frame(width:26,height:26)
                        VStack(alignment:.leading,spacing:4) {
                            Text(job.source.lastPathComponent).font(.system(size:12,weight:.medium)).lineLimit(1).truncationMode(.middle)
                            Text(job.status.rawValue+(job.outputs.count>1 ? " · \(job.outputs.count) 页":""))
                                .font(.system(size:10)).foregroundStyle(job.status == .failed ? Color.orange:job.status == .done ? Color.cloudAccent:Color.primary.opacity(0.5))
                        }
                        Spacer(minLength:0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                if job.status.busy {
                    ProgressView().controlSize(.small).scaleEffect(0.7).frame(width:20)
                } else if job.kind != nil {
                    Menu {
                        ForEach(job.kind?.targets(job.source) ?? []) {target in
                            Button(target.label) {store.target(job.id,target)}
                        }
                    } label: {
                        HStack(spacing:4) {Text(job.target.label);Image(systemName:"chevron.down").font(.system(size:8,weight:.semibold))}
                            .font(.system(size:10,weight:.semibold)).foregroundStyle(Color.cloudAccent).padding(.horizontal,10).padding(.vertical,6)
                    }.menuStyle(.borderlessButton).fixedSize().help("选择输出格式")
                }
                Button {store.remove(job.id)} label:{Image(systemName:"trash").font(.system(size:11)).foregroundStyle(.secondary)}.buttonStyle(QuietButton()).help("删除转换任务")
            }
            if store.selected==job.id || job.status == .failed {
                Text(job.error.isEmpty ? (job.warning.isEmpty ? job.note:job.warning):job.error).font(.system(size:10)).foregroundStyle(Color.primary.opacity(0.55)).fixedSize(horizontal:false,vertical:true)
            }
            if !job.outputs.isEmpty {Button("查看输出") {NSWorkspace.shared.activateFileViewerSelecting(job.outputs)}.font(.system(size:11)).foregroundStyle(Color.cloudAccent).buttonStyle(QuietButton())}
        }.padding(12).background(Color.primary.opacity(store.selected==job.id ? 0.09:0.04),in:RoundedRectangle(cornerRadius:14,style:.continuous))
            .contextMenu {
                Button("查看原文件") {NSWorkspace.shared.activateFileViewerSelecting([job.source])}
                if !job.outputs.isEmpty {Button("查看输出") {NSWorkspace.shared.activateFileViewerSelecting(job.outputs)}}
                Button("删除任务") {store.remove(job.id)}
            }
    }
    var body: some View {
        VStack(spacing:12) {
            HStack {
                Button(action:chooseFiles) {Label("加入文件",systemImage:"plus")}.buttonStyle(QuietButton())
                Spacer()
                if !store.jobs.isEmpty {Button("全部清除",action:store.clear).buttonStyle(QuietButton()).foregroundStyle(.secondary)}
                if store.busy {Button("取消",action:store.cancel).buttonStyle(.plain)}
                else {Button("开始转换",action:store.start).buttonStyle(.plain).foregroundStyle(Color.cloudAccent).disabled(!store.jobs.contains{$0.kind != nil && [.ready,.failed,.cancelled].contains($0.status)})}
            }.font(.system(size:12,weight:.medium)).padding(.horizontal,4)
            if store.jobs.isEmpty {
                VStack(spacing:10) {
                    Image(systemName:"arrow.triangle.2.circlepath").font(.system(size:26,weight:.light)).foregroundStyle(Color.cloudAccent)
                    Text(dropping ? "松手加入转换":"拖入文件").font(.system(size:12))
                }.frame(maxWidth:.infinity).frame(height:66)
            } else {
                CompactScrollView(maximumHeight:210) {
                    VStack(spacing:8) {ForEach(store.jobs) {job in row(job)}}
                }
            }
            HStack(spacing:6) {
                Button(action:chooseDirectory) {Label(store.directory.lastPathComponent,systemImage:"folder")}.buttonStyle(.plain).lineLimit(1).disabled(store.busy)
                Spacer()
            }.font(.system(size:10)).foregroundStyle(Color.primary.opacity(0.5))
            if !store.feedback.isEmpty {Text(store.feedback).font(.system(size:10)).foregroundStyle(.orange)}
            Text("PDF ↔ Word / Excel · 图片 · 音视频").font(.system(size:10)).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
        }.padding(.horizontal,4).background(Color.cloudAccent.opacity(dropping ? 0.07:0),in:RoundedRectangle(cornerRadius:14))
            .overlay {if dropping {RoundedRectangle(cornerRadius:14).strokeBorder(Color.cloudAccent.opacity(0.5),lineWidth:1).allowsHitTesting(false)}}
            .onDrop(of:[UTType.fileURL.identifier],isTargeted:$dropping) {providers in
                for provider in providers {
                    provider.loadDataRepresentation(forTypeIdentifier:UTType.fileURL.identifier) {data,_ in
                        guard let data,let url=URL(dataRepresentation:data,relativeTo:nil) else {return}
                        DispatchQueue.main.async {store.add([url])}
                    }
                }
                return !providers.isEmpty
            }
    }
}
