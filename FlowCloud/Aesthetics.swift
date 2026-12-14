import SwiftUI
import ImageIO
import UniformTypeIdentifiers

struct Aesthetic: Identifiable, Codable {
    let id: UUID
    var title: String
    var author: String
    let source: URL
    var image: URL?
    var localName: String?
    var error = ""
}

enum ImageCollection {
    static func validated(_ data:Data) throws -> UTType {
        guard !data.isEmpty,data.count<=16_777_216,
              let source=CGImageSourceCreateWithData(data as CFData,nil),CGImageSourceGetStatus(source) == .statusComplete,
              let identifier=CGImageSourceGetType(source),let type=UTType(identifier as String),type.conforms(to:.image),
              let properties=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let w=properties[kCGImagePropertyPixelWidth] as? Int,let h=properties[kCGImagePropertyPixelHeight] as? Int,
              w>0,h>0,w<=32768,h<=32768,Int64(w)*Int64(h)<=100_000_000,
              CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:64] as CFDictionary) != nil
        else {throw URLError(.cannotDecodeContentData)}
        return type
    }
    static func thumbnail(_ url:URL)->NSImage? {
        guard let source=CGImageSourceCreateWithURL(url as CFURL,nil),
              let image=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:480,kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary) else {return nil}
        return NSImage(cgImage:image,size:NSSize(width:image.width,height:image.height))
    }
    static func fetch(_ url: URL, source: URL) async throws -> Data {
        var request=URLRequest(url:url,timeoutInterval:15)
        request.setValue(source.absoluteString,forHTTPHeaderField:"Referer")
        let config=URLSessionConfiguration.ephemeral;config.timeoutIntervalForResource=20
        let session=URLSession(configuration:config)
        defer {session.invalidateAndCancel()}
        let (bytes,response)=try await session.bytes(for:request)
        guard let http=response as? HTTPURLResponse,(200...299).contains(http.statusCode),
              http.mimeType?.hasPrefix("image/")==true,response.expectedContentLength<=16_777_216,
              let final=response.url,FavoriteParser.webURL(final.absoluteString) != nil else {throw URLError(.badServerResponse)}
        var data=Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count<16_777_216 else {throw URLError(.dataLengthExceedsMaximum)}
            data.append(byte)
        }
        _ = try validated(data)
        return data
    }
}

@MainActor final class AestheticStore: ObservableObject {
    @Published private(set) var items=[Aesthetic]()
    @Published var feedback=""
    private let directory: URL
    private var tasks=[UUID:Task<Void,Never>]()
    var onAdd: (() -> Void)?
    private var file: URL {directory.appendingPathComponent("aesthetics.json")}
    init(directory: URL=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/FlowCloud/Aesthetics")) {
        self.directory=directory
        if let data=try? Data(contentsOf:file) {
            do {
                items=try JSONDecoder().decode([Aesthetic].self,from:data)
                for i in items.indices where items[i].localName==nil && items[i].error.isEmpty {items[i].error="抓取中断，可重试"}
            }
            catch {feedback="审美收藏无法读取，原文件已保留"}
        }
    }
    func localURL(_ item: Aesthetic) -> URL? {
        guard let name=item.localName,name==URL(fileURLWithPath:name).lastPathComponent,
              name.hasPrefix(item.id.uuidString+"."),let type=UTType(filenameExtension:URL(fileURLWithPath:name).pathExtension),type.conforms(to:.image) else {return nil}
        return directory.appendingPathComponent(name)
    }
    func importFile(_ url:URL) {
        let access=url.startAccessingSecurityScopedResource()
        defer {if access {url.stopAccessingSecurityScopedResource()}}
        guard url.isFileURL,let info=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              info.isRegularFile==true,info.isSymbolicLink != true,(info.fileSize ?? Int.max)<=16_777_216,
              let data=try? Data(contentsOf:url) else {feedback="请拖入 16 MB 以内的图片";return}
        importImage(data,title:url.deletingPathExtension().lastPathComponent,source:url)
    }
    func importImage(_ data:Data,title:String="图片",source:URL?=nil) {
        guard items.count<120 else {feedback="最多保留 120 项";return}
        do {
            let type=try ImageCollection.validated(data),id=UUID()
            let name=id.uuidString+"."+(type.preferredFilenameExtension ?? "png")
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            let local=directory.appendingPathComponent(name)
            try data.write(to:local,options:.atomic)
            let item=Aesthetic(id:id,title:String(title.prefix(240)),author:"",source:source ?? local,localName:name)
            items.insert(item,at:0)
            guard save() else {items.removeAll{$0.id==id};try? FileManager.default.removeItem(at:local);return}
            feedback="";onAdd?()
        } catch {feedback="未能读取图片，请检查格式或大小"}
    }
    func dragProvider(_ item:Aesthetic)->NSItemProvider {
        guard let local=localURL(item),let data=try? Data(contentsOf:local),let type=try? ImageCollection.validated(data) else {return NSItemProvider()}
        do {
            let exports=FileManager.default.temporaryDirectory.appendingPathComponent("local.flowcloud-image-exports",isDirectory:true)
            let old=(try? FileManager.default.contentsOfDirectory(at:exports,includingPropertiesForKeys:[.contentModificationDateKey])) ?? []
            for url in old {
                if let modified=try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate,Date().timeIntervalSince(modified)>7*86400 {try? FileManager.default.removeItem(at:url)}
            }
            let destination=exports.appendingPathComponent(UUID().uuidString,isDirectory:true)
            try FileManager.default.createDirectory(at:destination,withIntermediateDirectories:true)
            let title=item.title.components(separatedBy:CharacterSet(charactersIn:"/:\\").union(.controlCharacters)).joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
            let name=String((title.isEmpty ? "审美素材":title).prefix(80))+"."+(type.preferredFilenameExtension ?? local.pathExtension)
            let exported=destination.appendingPathComponent(name)
            try data.write(to:exported,options:.atomic)
            let provider=NSItemProvider();provider.suggestedName=name
            provider.registerDataRepresentation(forTypeIdentifier:UTType.fileURL.identifier,visibility:.all) {complete in complete(exported.dataRepresentation,nil);return nil}
            provider.registerFileRepresentation(forTypeIdentifier:type.identifier,fileOptions:[],visibility:.all) {complete in complete(exported,false,nil);return nil}
            provider.registerDataRepresentation(forTypeIdentifier:type.identifier,visibility:.all) {complete in complete(data,nil);return nil}
            return provider
        } catch {feedback="素材暂时无法拖出，请检查存储权限";return NSItemProvider()}
    }
    @discardableResult private func save() -> Bool {
        do {
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            try JSONEncoder().encode(items).write(to:file,options:.atomic);return true
        } catch {feedback="图片保存失败，请检查存储权限";return false}
    }
    @discardableResult func add(url: URL,image: URL?=nil,title: String="",author: String="") -> UUID? {
        guard FavoriteParser.webURL(url.absoluteString) != nil,
              image == nil || FavoriteParser.webURL(image?.absoluteString ?? "") != nil else {feedback="请加入图片或网页链接";return nil}
        if let existing=items.first(where:{FavoriteParser.key($0.source)==FavoriteParser.key(url) && (image==nil || $0.image==image)}) {
            feedback="这张图已收藏";return existing.id
        }
        guard items.count<120 else {feedback="最多保留 120 项";return nil}
        let item=Aesthetic(id:UUID(),title:String((title.isEmpty ? url.host ?? "图片":title).prefix(240)),author:String(author.prefix(120)),source:url,image:image)
        items.insert(item,at:0)
        guard save() else {items.removeAll{$0.id==item.id};return nil}
        feedback="";onAdd?();refresh(item.id);return item.id
    }
    func add(_ raw: String) {
        guard let url=FavoriteParser.input(raw)?.url else {feedback="请粘贴 Pinterest、花瓣或图片链接";return}
        let direct=["jpg","jpeg","png","webp","gif","heic","avif"].contains(url.pathExtension.lowercased())
        add(url:url,image:direct ? url:nil)
    }
    func refresh(_ id: UUID) {
        guard let original=items.first(where:{$0.id==id}),tasks[id]==nil else {return}
        tasks[id]=Task { [weak self] in
            do {
                var updated=original
                if updated.image==nil {
                    let meta=try await FavoriteParser.fetch(original.source)
                    updated.image=meta.image
                    if !meta.title.isEmpty {updated.title=meta.title}
                    if !meta.author.isEmpty {updated.author=meta.author}
                }
                guard let image=updated.image else {throw URLError(.cannotDecodeContentData)}
                let data=try await ImageCollection.fetch(image,source:original.source)
                guard !Task.isCancelled,let self,let index=self.items.firstIndex(where:{$0.id==id}) else {return}
                let name=id.uuidString+"."+(try ImageCollection.validated(data).preferredFilenameExtension ?? "png")
                try data.write(to:self.directory.appendingPathComponent(name),options:.atomic)
                let previous=self.items[index]
                updated.localName=name;updated.error="";self.items[index]=updated
                if !self.save() {self.items[index]=previous;if previous.localName==nil {try? FileManager.default.removeItem(at:self.directory.appendingPathComponent(name))}}
                self.tasks[id]=nil
            } catch {
                guard !Task.isCancelled,let self,let index=self.items.firstIndex(where:{$0.id==id}) else {return}
                self.items[index].error="未获取到图片，可用网页右键收藏图片"
                self.save();self.tasks[id]=nil
            }
        }
    }
    func remove(_ id: UUID) {erase(Set([id]))}
    func clear() {erase(Set(items.map(\.id)))}
    private func erase(_ ids: Set<UUID>) {
        let previous=items,removed=items.filter{ids.contains($0.id)}
        ids.forEach {tasks[$0]?.cancel();tasks[$0]=nil}
        items.removeAll{ids.contains($0.id)}
        guard save() else {items=previous;return}
        removed.compactMap(localURL).forEach {try? FileManager.default.removeItem(at:$0)}
        feedback=""
    }
}

let aestheticStore=MainActor.assumeIsolated {AestheticStore()}

struct AestheticsView: View {
    @ObservedObject var store: AestheticStore
    let owner:NSWindow
    let requestKeyboard: () -> Void
    @Binding var interacting: Bool
    var dropping = false
    @State private var draft=""
    @State private var enteringLink=false
    @FocusState private var editing: Bool
    private func chooseImages() {
        interacting=true
        requestKeyboard()
        let panel=NSOpenPanel();panel.allowsMultipleSelection=true;panel.canChooseDirectories=false
        panel.allowedContentTypes=[.image];panel.prompt="上传图片"
        panel.beginSheetModal(for:owner) {response in
            if response == .OK {panel.urls.forEach(store.importFile)}
            interacting=false
        }
    }
    private func addLink() {
        store.add(draft)
        if store.feedback.isEmpty {draft="";enteringLink=false;editing=false}
    }
    var body: some View {
        VStack(spacing:16) {
            if enteringLink {
                HStack(spacing:8) {
                    TextField("图片或网页链接",text:$draft).textFieldStyle(.plain).focused($editing).onSubmit(addLink)
                    Button("添加",action:addLink)
                    Button("取消") {enteringLink=false;editing=false}
                }.font(.system(size:12)).buttonStyle(QuietButton()).frame(height:32)
            }
            if store.items.isEmpty {
                DropWell(active:dropping) {
                    VStack(spacing:16) {
                        DropArtwork(images:true,active:dropping)
                        VStack(spacing:8) {
                            Text(dropping ? "松手收集图片":"拖入图片，收集灵感").font(.system(size:14,weight:.medium))
                            Text("支持图片与网页链接").font(.system(size:11)).foregroundStyle(.secondary)
                        }
                        Button("上传图片",action:chooseImages).font(.system(size:12,weight:.medium)).foregroundStyle(Color.cloudAccent).buttonStyle(QuietButton()).frame(height:24)
                    }.frame(height:160)
                }
            } else {
                DropWell(active:dropping) {
                CompactScrollView(maximumHeight:220) {
                    LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:12) {
                        ForEach(store.items) {item in
                            VStack(alignment:.leading,spacing:6) {
                                Button {if let local=store.localURL(item) {NSWorkspace.shared.open(local)} else {NSWorkspace.shared.open(item.source)}} label: {
                                    Group {
                                        if let url=store.localURL(item),let image=ImageCollection.thumbnail(url) {Image(nsImage:image).resizable().scaledToFill()}
                                        else {Image(systemName:item.error.isEmpty ? "photo":"arrow.clockwise").font(.system(size:24)).foregroundStyle(.secondary).frame(maxWidth:.infinity)}
                                    }.frame(height:90).frame(maxWidth:.infinity).clipped().clipShape(RoundedRectangle(cornerRadius:10))
                                }.buttonStyle(QuietButton())
                                    .onDrag {store.dragProvider(item)}
                                Text(item.title).font(.system(size:11,weight:.medium)).lineLimit(1)
                                HStack {
                                    Text(item.author.isEmpty ? item.source.host ?? "图片":item.author).lineLimit(1)
                                    Spacer(minLength:0)
                                    Button {store.remove(item.id)} label:{Image(systemName:"trash")}.help("删除图片收藏")
                                }.font(.system(size:10)).foregroundStyle(.secondary).buttonStyle(QuietButton())
                                if !item.error.isEmpty {Text(item.error).font(.system(size:10)).foregroundStyle(.orange).lineLimit(2)}
                            }.contextMenu {
                                Button("打开来源") {NSWorkspace.shared.open(item.source)}
                                if !item.source.isFileURL {Button("重新抓取") {store.refresh(item.id)}}
                                Button("保存来源到网页收藏") {_ = favoriteStore.add(item.source.absoluteString)}
                                Button("删除图片") {store.remove(item.id)}
                            }
                        }
                    }
                }}
                HStack(spacing:16) {Button("上传图片",action:chooseImages);Spacer();Text("\(store.items.count) 张");Button("全部清除",action:store.clear)}
                    .font(.system(size:11)).foregroundStyle(.secondary).buttonStyle(QuietButton())
            }
            if !store.feedback.isEmpty {Text(store.feedback).font(.system(size:10)).foregroundStyle(.secondary)}
        }.contextMenu {
            Button("上传图片",action:chooseImages)
            Button("粘贴图片链接") {if let raw=NSPasteboard.general.string(forType:.string) {store.add(raw)}}
            Button("输入图片链接") {enteringLink=true;requestKeyboard();editing=true}
        }.onChange(of:editing) {interacting=editing}.onDisappear {interacting=false}
    }
}
