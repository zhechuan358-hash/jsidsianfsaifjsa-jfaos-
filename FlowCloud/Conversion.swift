import SwiftUI
import UniformTypeIdentifiers

enum ConversionStatus: String {
    case ready="待转换", queued="排队中", running="转换中", checking="校验中", done="已完成", failed="失败", cancelled="已取消"
    var busy: Bool {self == .queued || self == .running || self == .checking}
}
enum ConversionTool:String,CaseIterable,Identifiable {
    case pdf="转为 PDF",formats="格式转换",images="图片压缩",archive="文件压缩"
    var id:String {rawValue}
    var symbol:String {switch self {case .pdf:return "doc.richtext";case .formats:return "arrow.triangle.2.circlepath";case .images:return "photo";case .archive:return "doc.zipper"}}
    var displaySymbol:String {switch self {case .pdf:return "doc.text.image";case .formats:return "arrow.triangle.2.circlepath";case .images:return "photo.badge.arrow.down";case .archive:return "archivebox"}}
    var subtitle:String {switch self {case .pdf:return "图片 · Word · Excel · 文本";case .formats:return "PDF ↔ Office · 图片 · 音视频";case .images:return "PNG · JPEG";case .archive:return "ZIP"}}
    func targets(_ source:URL,kind:ConversionKind?)->[ConversionFormat] {
        switch self {
        case .pdf:return kind?.targets(source).contains(.pdf)==true ? [.pdf]:[]
        case .formats:return kind?.targets(source) ?? []
        case .images:return ["png","jpg","jpeg"].contains(source.pathExtension.lowercased()) ? [source.pathExtension.lowercased()=="png" ? .png:.jpg]:[]
        case .archive:return [.zip]
        }
    }
}
struct ConversionJob: Identifiable {
    let id=UUID()
    let source: URL
    let kind: ConversionKind?
    var tool:ConversionTool = .formats
    var target: ConversionFormat
    var status: ConversionStatus = .ready
    var error=""
    var warning=""
    var outputs=[URL]()
    var sourceSize:Int64?
    var outputSize:Int64?
    var sourceIcon:NSImage?
    var compressing:Bool {tool == .images || tool == .archive}
    var sourceVolume:String {sourceSize.map {ByteCountFormatter.string(fromByteCount:$0,countStyle:.file)} ?? ""}
    var note: String {tool == .images || tool == .archive ? tool.subtitle:kind?.note(target) ?? "暂不支持此格式"}
    var targets:[ConversionFormat] {tool.targets(source,kind:kind)}
    var savings:String {
        guard compressing,let before=sourceSize,let after=outputSize,before>0 else {return ""}
        let ratio=Int((Double(before-after)/Double(before)*100).rounded())
        return ByteCountFormatter.string(fromByteCount:before,countStyle:.file)+" → "+ByteCountFormatter.string(fromByteCount:after,countStyle:.file)+(ratio>=0 ? " · 缩小 \(ratio)%":" · 增加 \(-ratio)%")
    }
}
final class ConversionStore: ObservableObject {
    @Published var tool:ConversionTool?
    var onChange:((ConversionJob)->Void)?
    var visibleJobs:[ConversionJob] {jobs.filter{$0.tool==tool}}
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
        guard let tool else {feedback="先选择一个工具，再加入文件";return}
        var skipped=0
        for raw in urls {
            let url=raw.standardizedFileURL
            guard url.isFileURL else {skipped+=1;continue}
            if jobs.contains(where:{$0.source==url && $0.tool==tool}) {continue}
            guard jobs.count<20 else {skipped+=1;continue}
            let kind=try? ConversionKind.detect(url)
            let targets=tool.targets(url,kind:kind)
            var job=ConversionJob(source:url,kind:kind,tool:tool,target:targets.first ?? .png)
            job.sourceSize=(try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize).map(Int64.init)
            job.sourceIcon=NSWorkspace.shared.icon(forFile:url.path)
            if targets.isEmpty {job.status = .failed;job.error="此文件不适用于"+tool.rawValue}
            jobs.append(job)
            onChange?(job)
        }
        if skipped>0 {feedback="未加入 \(skipped) 项，最多保留 20 个文件"}
    }
    func target(_ id: UUID,_ target: ConversionFormat) {
        guard let index=jobs.firstIndex(where:{$0.id==id}),!jobs[index].status.busy,
              jobs[index].targets.contains(target) else {return}
        jobs[index].target=target;jobs[index].status = .ready;jobs[index].outputs=[];jobs[index].outputSize=nil;jobs[index].error="";jobs[index].warning=""
    }
    func start() {
        for i in jobs.indices where jobs[i].tool==tool && !jobs[i].targets.isEmpty && [.ready,.failed,.cancelled].contains(jobs[i].status) {
            jobs[i].status = .queued;jobs[i].error="";jobs[i].warning=""
            onChange?(jobs[i])
        }
        guard !pumping else {return}
        pumping=true
        Task { @MainActor [weak self] in
            guard let self else {return}
            defer {self.pumping=false;self.runner=nil;self.cancellation=nil;self.runningID=nil}
            while let job=self.jobs.first(where:{$0.status == .queued}) {
                let token=ConversionCancellation(),destination=self.directory,id=job.id
                if let i=self.jobs.firstIndex(where:{$0.id==id}) {self.jobs[i].sourceSize=(try? job.source.resourceValues(forKeys:[.fileSizeKey]).fileSize).map(Int64.init)}
                self.cancellation=token
                self.runningID=id
                self.set(id,.running)
                let runner=Task.detached(priority:.utility) { [weak self] in
                    if job.tool == .images || job.tool == .archive {
                        return try CompressionEngine.compress(job.source,image:job.tool == .images,directory:destination,cancellation:token) {
                            DispatchQueue.main.async {self?.set(id,.checking)}
                        }
                    }
                    return try await ConversionEngine.convert(job.source,to:job.target,directory:destination,cancellation:token) {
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
                        self.jobs[i].outputSize=outputs.first.flatMap {(try? $0.resourceValues(forKeys:[.fileSizeKey]).fileSize).map(Int64.init)}
                        self.jobs[i].outputs=outputs;self.jobs[i].status = .done
                        self.onChange?(self.jobs[i])
                    }
                } catch is CancellationError {self.set(id,.cancelled)}
                catch {
                    if let i=self.jobs.firstIndex(where:{$0.id==id}) {
                        self.jobs[i].status = .failed;self.jobs[i].error=error.localizedDescription
                        self.onChange?(self.jobs[i])
                    }
                }
                self.runner=nil;self.cancellation=nil;self.runningID=nil
            }
        }
    }
    private func set(_ id: UUID,_ status: ConversionStatus) {
        if let i=jobs.firstIndex(where:{$0.id==id}),jobs[i].status.busy,jobs[i].status != status {
            jobs[i].status=status
            onChange?(jobs[i])
        }
    }
    func cancel() {
        for i in jobs.indices where jobs[i].status == .queued {jobs[i].status = .cancelled;onChange?(jobs[i])}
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
    func select(_ id: UUID) {selected=id;if let job=jobs.first(where:{$0.id==id}) {tool=job.tool}}
}
let conversionStore=ConversionStore()

struct ConversionView: View {
    @ObservedObject var store: ConversionStore
    let owner: NSWindow
    @Binding var interacting: Bool
    var dropping = false
    var query=""
    var keepVisible:()->Void = {}
    func chooseFiles() {
        interacting=true
        NSApp.activate(ignoringOtherApps:true)
        owner.makeKeyAndOrderFront(nil)
        let panel=NSOpenPanel();panel.allowsMultipleSelection=true;panel.canChooseDirectories=false;panel.prompt="上传文件"
        if store.tool == .images {panel.allowedContentTypes=[.png,.jpeg]}
        if store.tool == .pdf {panel.allowedContentTypes=["png","jpg","jpeg","tiff","bmp","gif","heic","webp","docx","doc","rtf","odt","xlsx","xls","ods","txt","html"].compactMap{UTType(filenameExtension:$0)}}
        panel.beginSheetModal(for:owner) {response in
            if response == .OK {store.add(panel.urls)}
            keepVisible()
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
            keepVisible()
            interacting=false
        }
    }
    func row(_ job: ConversionJob) -> some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:8) {
                Button {store.select(job.id)} label: {
                    HStack(spacing:8) {
                        if let icon=job.sourceIcon {Image(nsImage:icon).resizable().frame(width:24,height:24)}
                        else {Image(systemName:"doc").font(PanelIcon.action).frame(width:24,height:24)}
                        VStack(alignment:.leading,spacing:4) {
                            Text(job.source.lastPathComponent).font(RowTypography.title).lineLimit(1).truncationMode(.middle)
                            if !job.sourceVolume.isEmpty && job.savings.isEmpty {
                                Text(job.sourceVolume).font(RowTypography.metric).monospacedDigit().foregroundStyle(PanelTone.detail).lineLimit(1)
                            }
                        }
                        Spacer(minLength:0)
                    }.contentShape(Rectangle())
                }.buttonStyle(QuietButton())
                Text(job.status.rawValue+(job.outputs.count>1 ? " · \(job.outputs.count) 页":""))
                    .font(RowTypography.status).foregroundStyle(job.status == .failed ? Color.orange:job.status.busy ? Color.primary:Color.secondary).lineLimit(1)
                if job.status.busy {
                    ProgressView().controlSize(.small).scaleEffect(0.7).frame(width:20)
                } else if job.targets.count>1 {
                    Menu {
                        ForEach(job.targets) {target in
                            Button(target.label) {store.target(job.id,target)}
                        }
                    } label: {
                        HStack(spacing:4) {Text(job.target.label);Image(systemName:"chevron.down").font(PanelIcon.chevron)}
                            .font(RowTypography.detail).foregroundStyle(.secondary).padding(.horizontal,10).padding(.vertical,6)
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("选择输出格式")
                } else if let target=job.targets.first {
                    Text(target.label).font(RowTypography.detail).foregroundStyle(PanelTone.detail).fixedSize().padding(.horizontal,4)
                }
                Button {store.remove(job.id)} label:{RemovalGlyph()}.buttonStyle(QuietButton()).help("删除转换任务")
            }
            if !job.savings.isEmpty {Text(job.savings).font(RowTypography.metric).monospacedDigit().foregroundStyle(.primary)}
            if job.status == .failed || !job.warning.isEmpty || (store.selected==job.id && !job.compressing) {
                Text(job.error.isEmpty ? (job.warning.isEmpty ? job.note:job.warning):job.error).font(RowTypography.detail).foregroundStyle(job.status == .failed ? Color.orange:Color.secondary).fixedSize(horizontal:false,vertical:true)
            }
            if !job.outputs.isEmpty {Button("查看输出") {NSWorkspace.shared.activateFileViewerSelecting(job.outputs)}.font(RowTypography.status).foregroundStyle(Color.cloudAccent).buttonStyle(QuietButton())}
        }.padding(PanelGeometry.inset).modifier(PanelCardSurface(selected:store.selected==job.id))
            .contextMenu {
                Button("查看原文件") {NSWorkspace.shared.activateFileViewerSelecting([job.source])}
                if !job.outputs.isEmpty {Button("查看输出") {NSWorkspace.shared.activateFileViewerSelecting(job.outputs)}}
                Button("删除任务") {store.remove(job.id)}
            }
    }
    var body: some View {
        VStack(spacing:16) {
            if let tool=store.tool {
            HStack {
                Button {store.tool=nil;store.feedback=""} label:{Image(systemName:"chevron.left").font(PanelIcon.action).frame(width:24,height:28)}.buttonStyle(QuietButton()).help("返回工具")
                Text(tool.rawValue).font(.system(size:14,weight:.semibold))
                Spacer()
                Button("输出位置",action:chooseDirectory).buttonStyle(QuietButton()).font(.system(size:11)).foregroundStyle(.secondary)
            }
            if !store.visibleJobs.isEmpty {
            HStack(spacing:16) {
                Button("上传文件",action:chooseFiles).buttonStyle(QuietButton())
                Spacer()
                if !store.jobs.isEmpty {Button("全部清除",action:store.clear).buttonStyle(QuietButton()).foregroundStyle(.secondary)}
                if store.busy {Button("取消",action:store.cancel).buttonStyle(QuietButton())}
                else {Button(tool == .images || tool == .archive ? "开始压缩":"开始转换",action:store.start).buttonStyle(QuietButton()).foregroundStyle(Color.cloudAccent).disabled(!store.visibleJobs.contains{!$0.targets.isEmpty && [.ready,.failed,.cancelled].contains($0.status)})}
            }.font(.system(size:12,weight:.medium)).frame(height:32)
            }
            if store.visibleJobs.isEmpty {
                DropWell(active:dropping) {
                    VStack(spacing:16) {
                        Image(systemName:tool.displaySymbol).font(.system(size:32,weight:.regular)).foregroundStyle(Color.cloudAccent).frame(height:44)
                        VStack(spacing:8) {
                            Text(dropping ? "松手加入任务":"拖入文件").font(.system(size:14,weight:.medium))
                            if tool != .images && tool != .archive {Text(tool.subtitle).font(.system(size:11)).foregroundStyle(.secondary)}
                        }
                        Button("上传文件",action:chooseFiles).font(.system(size:12,weight:.medium)).foregroundStyle(Color.cloudAccent).buttonStyle(QuietButton()).frame(height:24)
                    }.frame(height:160)
                }
            } else {
                DropWell(active:dropping) {
                CompactScrollView(maximumHeight:210) {
                    let jobs=store.visibleJobs.filter{query.isEmpty || $0.source.lastPathComponent.localizedCaseInsensitiveContains(query)}
                    if jobs.isEmpty {PanelEmptyState(title:"没有匹配的任务",height:120)}
                    else {VStack(spacing:8) {ForEach(jobs) {job in row(job)}}}
                }}
            }
            } else {
                LazyVGrid(columns:[GridItem(.flexible(),spacing:12),GridItem(.flexible(),spacing:12)],spacing:12) {
                    ForEach(ConversionTool.allCases) {tool in
                        Button {store.tool=tool;store.feedback=""} label: {
                            VStack(spacing:8) {
                                Image(systemName:tool.displaySymbol).font(.system(size:24,weight:.regular)).foregroundStyle(Color.cloudAccent).frame(width:32,height:32)
                                VStack(spacing:4) {
                                    Text(tool.rawValue).font(.system(size:13,weight:.semibold))
                                    Text(tool.subtitle).font(.system(size:11)).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }.multilineTextAlignment(.center).frame(maxWidth:.infinity).frame(height:90).padding(16)
                                .contentShape(RoundedRectangle(cornerRadius:PanelGeometry.cardRadius,style:.continuous))
                        }.buttonStyle(PanelCardButtonStyle())
                    }
                }
            }
            if !store.feedback.isEmpty {Text(store.feedback).font(.system(size:10)).foregroundStyle(.orange)}
        }
            .onAppear(perform:keepVisible)
            .onChange(of:store.tool) {keepVisible()}
            .onDisappear {interacting=false}
            .contextMenu {Button("更改输出文件夹",action:chooseDirectory).disabled(store.busy)}
    }
}
