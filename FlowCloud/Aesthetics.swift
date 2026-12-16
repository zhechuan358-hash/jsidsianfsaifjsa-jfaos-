import SwiftUI
import ImageIO
import UniformTypeIdentifiers

struct Aesthetic: Identifiable, Codable, Sendable {
    let id: UUID
    var title: String
    var author: String
    let source: URL
    var image: URL?
    var localName: String?
    var error = ""
    var previewRevision:UUID?
}

enum ImageCollection {
    private static let previews: NSCache<NSURL, NSImage> = {
        let cache=NSCache<NSURL,NSImage>();cache.countLimit=80;cache.totalCostLimit=32*1024*1024
        return cache
    }()
    static func isImageURL(_ url:URL)->Bool {
        let host=url.host?.lowercased() ?? ""
        return ["jpg","jpeg","png","webp","gif","heic","avif","tif","tiff","bmp"].contains(url.pathExtension.lowercased()) ||
            (["pinimg.com","huabanimg.com","huaban.com"].contains{host==$0 || host.hasSuffix("."+$0)} &&
             (host.contains("pinimg") || host.contains("hbimg") || host.contains("huabanimg")) && url.path.count>1)
    }
    static func isImagePage(_ url:URL)->Bool {
        let host=url.host?.lowercased() ?? ""
        return ((host=="pinterest.com" || host.hasSuffix(".pinterest.com")) && url.path.hasPrefix("/pin/")) ||
            ((host=="huaban.com" || host=="www.huaban.com") && url.path.hasPrefix("/pins/"))
    }
    static func droppedImage(_ html:String)->URL? {
        guard html.utf8.count<=2_097_152,let tag=FavoriteParser.captures(#"(<img\s[^>]*>)"#,html).first?.first else {return nil}
        for attribute in ["src","data-src"] {
            if let raw=FavoriteParser.captures(#"\s"#+attribute+#"\s*=\s*["']([^"']+)["']"#,tag).first?.first,
               let url=FavoriteParser.webURL(FavoriteParser.clean(raw)) {return url}
        }
        return nil
    }
    // Match the requested pin before inspecting images, so avatars and related pins cannot win.
    static func pinImage(_ html:String,url:URL)->URL? {
        guard isImagePage(url),let pinID=url.pathComponents.dropFirst().dropFirst().first else {return nil}
        let scripts=FavoriteParser.captures(#"<script[^>]*>(.*?)</script>"#,html).compactMap(\.first)
        func image(_ node:[String:Any])->URL? {
            if let images=node["images"] as? [String:Any] {
                for size in ["orig","original","originals","736x","564x"] {
                    if let image=images[size] as? [String:Any],let raw=image["url"] as? String,let url=FavoriteParser.webURL(raw) {return url}
                }
            }
            if let file=node["file"] as? [String:Any] {
                if let raw=file["url"] as? String,let url=FavoriteParser.webURL(raw) {return url}
                if let key=file["key"] as? String,!key.isEmpty,key.count<=160,
                   key.allSatisfy({$0.isASCII && ($0.isLetter || $0.isNumber || $0=="-" || $0=="_")}) {
                    return FavoriteParser.webURL("https://gd-hbimg.huaban.com/"+key)
                }
            }
            return nil
        }
        func find(_ value:Any,depth:Int=0)->URL? {
            guard depth<24 else {return nil}
            if let node=value as? [String:Any] {
                let id=(node["pin_id"] ?? node["id"]).map{String(describing:$0)}
                if id==pinID,let url=image(node) {return url}
                if let pin=node[pinID] as? [String:Any],let url=image(pin) {return url}
                for key in node.keys.sorted() {if let value=node[key],let url=find(value,depth:depth+1) {return url}}
            } else if let values=value as? [Any] {
                for value in values {if let url=find(value,depth:depth+1) {return url}}
            }
            return nil
        }
        for script in scripts {
            let text=script.trimmingCharacters(in:.whitespacesAndNewlines)
            let json:String
            if text.hasPrefix("{") {json=text}
            else if let start=text.firstIndex(of:"{"),let end=text.lastIndex(of:"}") {json=String(text[start...end])}
            else {continue}
            guard let data=json.data(using:.utf8),let root=try? JSONSerialization.jsonObject(with:data) else {continue}
            if let image=find(root) {return image}
        }
        return nil
    }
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
        if let cached=previews.object(forKey:url as NSURL) {return cached}
        guard let source=CGImageSourceCreateWithURL(url as CFURL,nil),
              let image=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:480,kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary) else {return nil}
        let preview=NSImage(cgImage:image,size:NSSize(width:image.width,height:image.height))
        previews.setObject(preview,forKey:url as NSURL,cost:image.bytesPerRow*image.height)
        return preview
    }
    static func cachedThumbnail(_ url:URL)->NSImage? {previews.object(forKey:url as NSURL)}
    static func invalidate(_ url:URL) {previews.removeObject(forKey:url as NSURL)}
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

struct AestheticGroup:Identifiable,Codable,Equatable,Sendable {
    let id:UUID
    var name:String
}
struct AestheticGrouping:Codable,Equatable {
    var groups=[AestheticGroup]()
    var assignments=[String:UUID]()
    func group(for id:UUID)->UUID? {assignments[id.uuidString]}
}

enum AestheticArchive {
    // SwiftUI hosts can report the entire scroll viewport as the visible rect.
    static func containsDrop(_ point:CGPoint,bounds:CGRect,visible:CGRect)->Bool {
        bounds.intersection(visible).contains(point)
    }
    static let dragType=UTType(exportedAs:"local.flowcloud.aesthetic-items")
    struct Image:Sendable {
        let item:Aesthetic
        let local:URL?
        let group:AestheticGroup?
    }
    private struct Source:Codable {
        let id:UUID
        let title:String
        let author:String
        let source:URL
        let group:String?
        let file:String?
        let status:String
    }
    struct Failure:LocalizedError {
        let message:String
        var errorDescription:String? {message}
    }
    private static func name(_ raw:String)->String {
        let clean=raw.components(separatedBy:CharacterSet(charactersIn:"/:\\").union(.controlCharacters)).joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
        var result=""
        for character in clean.prefix(80) {
            guard (result+String(character)).utf8.count<=200 else {break}
            result.append(character)
        }
        return result.isEmpty || result=="." || result==".." ? "审美素材":result
    }
    static func write(_ images:[Image],to destination:URL) throws -> Int {
        guard destination.isFileURL,!images.isEmpty else {throw Failure(message:"没有可导出的图片")}
        let fm=FileManager.default,work=fm.temporaryDirectory.appendingPathComponent("flowcloud-aesthetics-"+UUID().uuidString,isDirectory:true)
        let folder=work.appendingPathComponent("审美图片",isDirectory:true)
        let archive=destination.deletingLastPathComponent().appendingPathComponent(".flowcloud-"+UUID().uuidString+".zip")
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        defer {try? fm.removeItem(at:work);try? fm.removeItem(at:archive)}
        var sources=[Source](),groupFolders=[UUID:String](),exported=0
        for (index,image) in images.enumerated() {
            var path:String?
            if let local=image.local,fm.fileExists(atPath:local.path) {
                let values=try local.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
                guard values.isRegularFile==true,values.isSymbolicLink != true,(values.fileSize ?? Int.max)<=16_777_216 else {throw Failure(message:"图片副本无法读取，请重新加入原图")}
                let data=try Data(contentsOf:local)
                _ = try ImageCollection.validated(data)
                let groupFolder:String
                if let group=image.group {
                    groupFolder=groupFolders[group.id] ?? "\(groupFolders.count+1)-"+name(group.name)
                    groupFolders[group.id]=groupFolder
                } else {groupFolder="未分组"}
                let directory=folder.appendingPathComponent(groupFolder,isDirectory:true)
                try fm.createDirectory(at:directory,withIntermediateDirectories:true)
                let filename="\(index+1)-"+name(image.item.title)+"."+local.pathExtension
                try data.write(to:directory.appendingPathComponent(filename),options:.atomic)
                path=groupFolder+"/"+filename;exported+=1
            }
            sources.append(Source(id:image.item.id,title:image.item.title,author:image.item.author,source:image.item.source,group:image.group?.name,file:path,status:path != nil ? "已导出原图":image.item.error.isEmpty ? "原图尚未获取":image.item.error))
        }
        guard exported>0 else {throw Failure(message:"暂无可导出的原图，请等待抓取完成或重试")}
        let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        try encoder.encode(sources).write(to:folder.appendingPathComponent("来源信息.json"),options:.atomic)
        let process=Process();process.executableURL=URL(fileURLWithPath:"/usr/bin/ditto")
        process.arguments=["-c","-k","--keepParent",folder.path,archive.path]
        process.standardOutput=FileHandle.nullDevice;process.standardError=FileHandle.nullDevice
        try process.run();process.waitUntilExit()
        guard process.terminationStatus==0,(try archive.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)>0 else {throw Failure(message:"打包失败，请检查输出位置和可用空间")}
        if fm.fileExists(atPath:destination.path) {
            let values=try destination.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
            guard values.isRegularFile==true,values.isSymbolicLink != true else {throw Failure(message:"请选择普通 ZIP 文件的保存位置")}
            _ = try fm.replaceItemAt(destination,withItemAt:archive)
        } else {try fm.moveItem(at:archive,to:destination)}
        return exported
    }
}

@MainActor final class AestheticStore: ObservableObject {
    @Published private(set) var items=[Aesthetic]()
    @Published private(set) var grouping=AestheticGrouping()
    @Published private(set) var isExporting=false
    @Published var feedback=""
    private let directory: URL
    private var tasks=[UUID:Task<Void,Never>]()
    var onAdd: (() -> Void)?
    private var file: URL {directory.appendingPathComponent("aesthetics.json")}
    private var groupFile:URL {directory.appendingPathComponent("groups.json")}
    private var groupingReadable=true
    init(directory: URL=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/FlowCloud/Aesthetics")) {
        self.directory=directory
        if let data=try? Data(contentsOf:file) {
            do {
                items=try JSONDecoder().decode([Aesthetic].self,from:data)
                for i in items.indices where items[i].localName==nil && items[i].error.isEmpty {items[i].error="抓取中断，可重试"}
            }
            catch {feedback="审美收藏无法读取，原文件已保留"}
        }
        if let data=try? Data(contentsOf:groupFile) {
            do {
                let saved=try JSONDecoder().decode(AestheticGrouping.self,from:data)
                guard Set(saved.groups.map(\.id)).count==saved.groups.count else {throw CocoaError(.fileReadCorruptFile)}
                grouping=saved
                let groupIDs=Set(saved.groups.map(\.id)),itemIDs=Set(items.map{$0.id.uuidString})
                grouping.assignments=grouping.assignments.filter{itemIDs.contains($0.key) && groupIDs.contains($0.value)}
            } catch {groupingReadable=false;feedback="分组信息无法读取，原文件已保留"}
        }
    }
    @discardableResult private func saveGrouping(_ next:AestheticGrouping)->Bool {
        guard groupingReadable else {feedback="分组信息无法读取，原文件已保留";return false}
        do {
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            try JSONEncoder().encode(next).write(to:groupFile,options:.atomic)
            grouping=next;feedback="";return true
        } catch {feedback="分组保存失败，请检查存储权限";return false}
    }
    @discardableResult func createGroup(_ raw:String,moving ids:Set<UUID>=[])->UUID? {
        let name=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty,name.count<=32,grouping.groups.count<48 else {feedback="分组名称需为 1–32 个字，最多 48 组";return nil}
        var next=grouping;let id=UUID()
        guard ids.isSubset(of:Set(items.map(\.id))) else {feedback="拖动的图片已变更，请重新选择";return nil}
        next.groups.append(AestheticGroup(id:id,name:name))
        for item in ids {next.assignments[item.uuidString]=id}
        return saveGrouping(next) ? id:nil
    }
    func renameGroup(_ id:UUID,name raw:String) {
        let name=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty,name.count<=32 else {feedback="分组名称需为 1–32 个字";return}
        var next=grouping
        guard let index=next.groups.firstIndex(where:{$0.id==id}) else {return}
        next.groups[index].name=name;saveGrouping(next)
    }
    func moveGroup(_ id:UUID,by delta:Int) {
        var next=grouping
        guard let index=next.groups.firstIndex(where:{$0.id==id}),next.groups.indices.contains(index+delta) else {return}
        next.groups.swapAt(index,index+delta);saveGrouping(next)
    }
    func dissolveGroup(_ id:UUID) {
        var next=grouping
        next.groups.removeAll{$0.id==id}
        next.assignments=next.assignments.filter{$0.value != id}
        saveGrouping(next)
    }
    func moveImages(_ ids:Set<UUID>,to group:UUID?) {
        guard group==nil || grouping.groups.contains(where:{$0.id==group}) else {return}
        let valid=Set(items.map(\.id)).intersection(ids)
        guard !valid.isEmpty else {return}
        var next=grouping
        for id in valid {next.assignments[id.uuidString]=group}
        saveGrouping(next)
    }
    func localURL(_ item: Aesthetic) -> URL? {
        guard let name=item.localName,name==URL(fileURLWithPath:name).lastPathComponent,
              name.hasPrefix(item.id.uuidString+"."),let type=UTType(filenameExtension:URL(fileURLWithPath:name).pathExtension),type.conforms(to:.image) else {return nil}
        return directory.appendingPathComponent(name)
    }
    func importFile(_ url:URL) {importFile(url,to:nil)}
    func importFile(_ url:URL,to group:UUID?) {
        guard group==nil || grouping.groups.contains(where:{$0.id==group}) else {return}
        let access=url.startAccessingSecurityScopedResource()
        defer {if access {url.stopAccessingSecurityScopedResource()}}
        guard url.isFileURL,let info=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              info.isRegularFile==true,info.isSymbolicLink != true,(info.fileSize ?? Int.max)<=16_777_216,
              let data=try? Data(contentsOf:url) else {feedback="请拖入 16 MB 以内的图片";return}
        importImage(data,title:url.deletingPathExtension().lastPathComponent,source:url,group:group)
    }
    func importImage(_ data:Data,title:String="图片",source:URL?=nil,group:UUID?=nil) {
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
            feedback=""
            if let group {moveImages(Set([id]),to:group)}
            onAdd?()
        } catch {feedback="未能读取图片，请检查格式或大小"}
    }
    func dragProvider(_ item:Aesthetic,ids:Set<UUID>=[]) -> NSItemProvider {
        let provider=NSItemProvider()
        let valid=Set(items.map(\.id)).intersection(ids.isEmpty ? Set([item.id]):ids)
        if let payload=try? JSONEncoder().encode(valid.sorted{$0.uuidString<$1.uuidString}) {
            provider.registerDataRepresentation(forTypeIdentifier:AestheticArchive.dragType.identifier,visibility:.ownProcess) {complete in complete(payload,nil);return nil}
        }
        if let (exported,type,data)=dragFile(item) {
            provider.suggestedName=exported.lastPathComponent
            provider.registerDataRepresentation(forTypeIdentifier:UTType.fileURL.identifier,visibility:.all) {complete in complete(exported.dataRepresentation,nil);return nil}
            provider.registerFileRepresentation(forTypeIdentifier:type.identifier,fileOptions:[],visibility:.all) {complete in complete(exported,false,nil);return nil}
            provider.registerDataRepresentation(forTypeIdentifier:type.identifier,visibility:.all) {complete in complete(data,nil);return nil}
        }
        return provider
    }
    func dragFile(_ item:Aesthetic)->(URL,UTType,Data)? {
        guard let local=localURL(item),let data=try? Data(contentsOf:local),let type=try? ImageCollection.validated(data) else {return nil}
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
            return (exported,type,data)
        } catch {feedback="素材暂时无法拖出，请检查存储权限";return nil}
    }
    func loadDraggedImages(_ provider:NSItemProvider,completion:@escaping @MainActor (Set<UUID>)->Void) {
        provider.loadDataRepresentation(forTypeIdentifier:AestheticArchive.dragType.identifier) {data,_ in
            DispatchQueue.main.async {
                guard let data,data.count<=8192,let ids=try? JSONDecoder().decode([UUID].self,from:data),!ids.isEmpty,ids.count<=120 else {self.feedback="未能读取拖动的图片";return}
                completion(Set(ids))
            }
        }
    }
    var allImageIDs:Set<UUID> {Set(items.map(\.id))}
    func receiveGroupDrop(_ providers:[NSItemProvider],to group:UUID?)->Bool {
        let accepted=providers.filter{$0.hasItemConformingToTypeIdentifier(AestheticArchive.dragType.identifier) || $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)}
        guard group==nil || grouping.groups.contains(where:{$0.id==group}),!accepted.isEmpty else {return false}
        for provider in accepted.prefix(120) {
            if provider.hasItemConformingToTypeIdentifier(AestheticArchive.dragType.identifier) {
                loadDraggedImages(provider) {ids in self.moveImages(ids,to:group)}
            } else if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier:UTType.fileURL.identifier) {data,_ in
                    DispatchQueue.main.async {
                        guard let data,let url=URL(dataRepresentation:data,relativeTo:nil),url.isFileURL else {self.feedback="未能读取图片文件";return}
                        self.importFile(url,to:group)
                    }
                }
            }
        }
        return true
    }
    func exportImages(_ ids:Set<UUID>,to destination:URL) async {
        guard !isExporting else {return}
        let images=items.filter{ids.contains($0.id)}.map {item in
            AestheticArchive.Image(item:item,local:localURL(item),group:grouping.groups.first{$0.id==grouping.group(for:item.id)})
        }
        guard !images.isEmpty else {feedback="没有可导出的图片";return}
        isExporting=true;feedback="正在打包 \(images.count) 项…"
        defer {isExporting=false}
        do {
            let count=try await Task.detached(priority:.userInitiated) {try AestheticArchive.write(images,to:destination)}.value
            feedback=count==images.count ? "已导出 \(count) 张原图":"已导出 \(count) 张，\(images.count-count) 张未获取原图（见来源信息.json）"
        } catch {feedback="导出失败："+error.localizedDescription}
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
            if existing.localName==nil && tasks[existing.id]==nil {feedback="";refresh(existing.id);return existing.id}
            feedback="这张图已收藏";return existing.id
        }
        guard items.count<120 else {feedback="最多保留 120 项";return nil}
        let item=Aesthetic(id:UUID(),title:String((title.isEmpty ? url.host ?? "图片":title).prefix(240)),author:String(author.prefix(120)),source:url,image:image)
        items.insert(item,at:0)
        guard save() else {items.removeAll{$0.id==item.id};return nil}
        feedback="";refresh(item.id);return item.id
    }
    func add(_ raw: String) {
        guard let url=FavoriteParser.input(raw)?.url else {feedback="请粘贴 Pinterest、花瓣或图片链接";return}
        let direct=ImageCollection.isImageURL(url)
        add(url:url,image:direct ? url:nil)
    }
    func refresh(_ id: UUID) {
        guard let original=items.first(where:{$0.id==id}),tasks[id]==nil else {return}
        tasks[id]=Task { [weak self] in
            do {
                var updated=original
                var downloaded:Data?
                if updated.image==nil && !ImageCollection.isImagePage(original.source) {
                    downloaded=try? await ImageCollection.fetch(original.source,source:original.source)
                    if downloaded != nil {updated.image=original.source}
                }
                if updated.image==nil {
                    let meta=try await FavoriteParser.fetch(original.source,imageResolver:ImageCollection.pinImage)
                    updated.image=meta.image
                    if !meta.title.isEmpty {updated.title=meta.title}
                    if !meta.author.isEmpty {updated.author=meta.author}
                }
                guard let image=updated.image else {throw URLError(.cannotDecodeContentData)}
                let data:Data
                if let downloaded {data=downloaded} else {data=try await ImageCollection.fetch(image,source:original.source)}
                guard !Task.isCancelled,let self,let index=self.items.firstIndex(where:{$0.id==id}) else {return}
                let name=id.uuidString+"."+(try ImageCollection.validated(data).preferredFilenameExtension ?? "png")
                let local=self.directory.appendingPathComponent(name)
                try data.write(to:local,options:.atomic)
                ImageCollection.invalidate(local)
                let previous=self.items[index]
                updated.localName=name;updated.error="";updated.previewRevision=UUID();self.items[index]=updated
                if !self.save() {self.items[index]=previous;if previous.localName==nil {try? FileManager.default.removeItem(at:local)}}
                else {self.onAdd?()}
                self.tasks[id]=nil
            } catch {
                guard !Task.isCancelled,let self,let index=self.items.firstIndex(where:{$0.id==id}) else {return}
                self.items[index].error="未获取到原图，点击重试"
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
        removed.compactMap(localURL).forEach {ImageCollection.invalidate($0);try? FileManager.default.removeItem(at:$0)}
        feedback=""
        if ids.contains(where:{grouping.group(for:$0) != nil}) {
            var next=grouping;ids.forEach{next.assignments[$0.uuidString]=nil};saveGrouping(next)
        }
    }
}

let aestheticStore=MainActor.assumeIsolated {AestheticStore()}

private struct AestheticPreview:View {
    let url:URL?
    let failed:Bool
    let revision:UUID?
    @State private var preview:NSImage?
    @State private var unavailable=false
    init(url:URL?,failed:Bool,revision:UUID?) {
        self.url=url;self.failed=failed;self.revision=revision
        _preview=State(initialValue:url.flatMap(ImageCollection.cachedThumbnail))
    }
    var body:some View {
        GeometryReader {geometry in
            ZStack {
                Color.primary.opacity(0.045)
                if let preview {Image(nsImage:preview).resizable().scaledToFit().frame(width:geometry.size.width,height:geometry.size.height)}
                else if failed || unavailable {Image(systemName:"photo.badge.exclamationmark").font(.system(size:24)).foregroundStyle(.secondary)}
                else {ProgressView().controlSize(.small)}
            }.frame(width:geometry.size.width,height:geometry.size.height).clipped()
        }.aspectRatio(4/3,contentMode:.fit)
            .clipShape(RoundedRectangle(cornerRadius:PanelGeometry.imageRadius,style:.continuous))
            .task(id:(url?.absoluteString ?? "")+(revision?.uuidString ?? "")) {
                unavailable=false
                guard let url else {preview=nil;return}
                if let cached=ImageCollection.cachedThumbnail(url) {preview=cached;return}
                preview=nil
                let result=await Task.detached(priority:.userInitiated) {ImageCollection.thumbnail(url)}.value
                if !Task.isCancelled {preview=result;unavailable=result==nil}
            }
    }
}

private struct AestheticDetail:View {
    let item:Aesthetic
    let url:URL
    let hover:(Bool)->Void
    @State private var image:NSImage?
    @State private var unavailable=false
    private var title:String {
        let value=item.title.trimmingCharacters(in:.whitespacesAndNewlines)
        return value.isEmpty || value==item.source.host || value==item.source.absoluteString ? "图片预览":value
    }
    var body:some View {
        VStack(spacing:12) {
            Group {
                if let image {Image(nsImage:image).resizable().scaledToFit()}
                else if unavailable {Image(systemName:"photo.badge.exclamationmark").font(.system(size:24)).foregroundStyle(.secondary)}
                else {ProgressView().controlSize(.small)}
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            HStack(spacing:12) {
                VStack(alignment:.leading,spacing:4) {
                    Text(title).font(RowTypography.title).foregroundStyle(.primary).lineLimit(1)
                    Text(item.source.isFileURL ? "本地图片":"来源 · "+(item.source.host ?? "图片")).font(RowTypography.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength:0)
                Button {NSWorkspace.shared.open(url)} label:{Image(systemName:"arrow.up.right.square").font(PanelIcon.action).frame(width:28,height:28)}
                    .help("打开原图").accessibilityLabel("打开原图")
                Button {NSWorkspace.shared.open(item.source)} label:{Image(systemName:"link").font(PanelIcon.action).frame(width:28,height:28)}
                    .help("打开来源").accessibilityLabel("打开来源")
            }.buttonStyle(QuietButton())
        }.padding(16).modifier(LiquidSurface(neckWidth:0,cornerRadius:32)).onHover(perform:hover)
            .task(id:url) {
                let loaded=await Task.detached(priority:.userInitiated) {()->NSImage? in
                    guard let source=CGImageSourceCreateWithURL(url as CFURL,nil),
                          let cg=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:1200,kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary) else {return nil}
                    return NSImage(cgImage:cg,size:NSSize(width:cg.width,height:cg.height))
                }.value
                if !Task.isCancelled {image=loaded;unavailable=loaded==nil}
            }
    }
}

@MainActor private final class AestheticInspector:ObservableObject {
    @Published private(set) var activeID:UUID?
    weak var libraryBounds:NSView?
    private var anchors=[UUID:NSView]()
    private var window:NSPanel?
    private var hoverTask:Task<Void,Never>?
    private var closeTask:Task<Void,Never>?
    private var monitors=[Any]()
    private var pinned=false
    private var hoveredID:UUID?
    func anchor(_ view:NSView,id:UUID) {anchors[id]=view}
    func unanchor(_ view:NSView,id:UUID) {if anchors[id] === view {anchors[id]=nil}}
    func hover(_ over:Bool,item:Aesthetic,url:URL?,owner:NSWindow) {
        guard !pinned,!LibraryPointer.tracking else {return}
        if !over,hoveredID != item.id {return}
        hoveredID=over ? item.id:nil
        hoverTask?.cancel();closeTask?.cancel()
        if over,let url {
            if activeID != nil,activeID != item.id {dismiss(immediately:true);hoveredID=item.id}
            hoverTask=Task { [weak self] in
                try? await Task.sleep(for:.milliseconds(300))
                guard !Task.isCancelled else {return}
                self?.show(item,url:url,owner:owner,pin:false)
            }
        } else if activeID==item.id {scheduleClose()}
    }
    private func scheduleClose() {
        closeTask?.cancel()
        guard !pinned else {return}
        closeTask=Task { [weak self] in
            try? await Task.sleep(for:.milliseconds(220))
            if !Task.isCancelled {self?.dismiss()}
        }
    }
    private func inside(_ over:Bool) {
        closeTask?.cancel()
        if !over {scheduleClose()}
    }
    func show(_ item:Aesthetic,url:URL,owner:NSWindow,pin:Bool=true) {
        hoverTask?.cancel();closeTask?.cancel()
        guard let anchor=anchors[item.id],let host=anchor.window,let screen=host.screen else {return}
        pinned=pin
        let visible=screen.visibleFrame,rect=host.convertToScreen(anchor.convert(anchor.bounds,to:nil))
        // A hover preview must never cover the draggable title or the group bar.
        let bottom=libraryBounds.flatMap {view in
            view.window?.convertToScreen(view.convert(view.bounds,to:nil)).minY
        } ?? rect.minY
        let room=bottom-visible.minY-28
        guard pin || (room>=160 && !LibraryPointer.tracking && NSEvent.pressedMouseButtons==0) else {return}
        let size=NSSize(width:min(420,visible.width-32),height:min(352,pin ? visible.height-32:room))
        let x=min(visible.maxX-size.width-16,max(visible.minX+16,rect.midX-size.width/2))
        let below=(pin ? rect.minY:bottom)-12-size.height,above=rect.maxY+12
        let y=min(visible.maxY-size.height-16,max(visible.minY+16,below>=visible.minY+16 ? below:above))
        let target=NSRect(origin:NSPoint(x:x,y:y),size:size)
        let fresh=window==nil
        let panel=window ?? NSPanel(contentRect:target,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isOpaque=false;panel.backgroundColor = .clear;panel.hasShadow=false
        panel.level=NSWindow.Level(rawValue:owner.level.rawValue+1)
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]
        panel.appearance=owner.appearance
        panel.contentView=NSHostingView(rootView:AestheticDetail(item:item,url:url,hover:{[weak self] in self?.inside($0)})
            .environment(\.colorScheme,owner.appearance?.bestMatch(from:[.darkAqua,.aqua]) == .aqua ? .light:.dark))
        if fresh {panel.setFrame(target.offsetBy(dx:0,dy:8),display:false);panel.alphaValue=0}
        window=panel;activeID=item.id
        if fresh {owner.addChildWindow(panel,ordered:.above);panel.orderFrontRegardless()}
        NSAnimationContext.runAnimationGroup {context in
            context.duration=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0:0.22
            context.timingFunction=CAMediaTimingFunction(name:.easeOut)
            panel.animator().setFrame(target,display:true);panel.animator().alphaValue=1
        }
        if monitors.isEmpty {
            if let token=NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.keyDown],handler:{[weak self] event in
                guard let self else {return event}
                if event.type == .keyDown,event.keyCode==53 {self.dismiss();return nil}
                if event.type != .keyDown,event.window !== self.window {
                    let overAnchor=self.activeID.flatMap{self.anchors[$0]}.map {view in
                        guard let window=view.window else {return false}
                        return window.convertToScreen(view.convert(view.bounds,to:nil)).contains(NSEvent.mouseLocation)
                    } ?? false
                    if !overAnchor {self.dismiss()}
                }
                return event
            }) {monitors.append(token)}
            if let token=NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown],handler:{[weak self] _ in self?.dismiss()}) {monitors.append(token)}
        }
    }
    func dismiss(immediately:Bool=false) {
        hoverTask?.cancel();closeTask?.cancel();pinned=false;hoveredID=nil
        if activeID != nil {activeID=nil}
        monitors.forEach(NSEvent.removeMonitor);monitors=[]
        guard let panel=window else {return}
        window=nil
        if immediately {panel.parent?.removeChildWindow(panel);panel.orderOut(nil);return}
        NSAnimationContext.runAnimationGroup({context in
            context.duration=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0:0.16
            panel.animator().alphaValue=0
            panel.animator().setFrameOrigin(NSPoint(x:panel.frame.minX,y:panel.frame.minY+8))
        },completionHandler:{panel.parent?.removeChildWindow(panel);panel.orderOut(nil)})
    }
}

private struct AestheticAnchor:NSViewRepresentable {
    let id:UUID
    let inspector:AestheticInspector
    func makeNSView(context:Context)->NSView {let view=NSView();inspector.anchor(view,id:id);return view}
    func updateNSView(_ view:NSView,context:Context) {inspector.anchor(view,id:id)}
    func makeCoordinator()->Coordinator {Coordinator(id:id,inspector:inspector)}
    final class Coordinator {
        let id:UUID
        let inspector:AestheticInspector
        init(id:UUID,inspector:AestheticInspector) {self.id=id;self.inspector=inspector}
    }
    static func dismantleNSView(_ view:NSView,coordinator:Coordinator) {coordinator.inspector.unanchor(view,id:coordinator.id)}
}

private enum AestheticFilter:Equatable {case all,ungrouped,group(UUID)}
enum AestheticAction:Equatable {case createGroup,upload,select,export,exportAll}

// Capture the press before a scroll view or a button can claim the drag.
@MainActor enum LibraryPointer {
    private static weak var source:LibraryDrag.Source?
    static var tracking:Bool {source?.start != nil}
    static func handle(_ event:NSEvent,in window:NSWindow,enabled:Bool)->Bool {
        switch event.type {
        case .leftMouseDown:
            source?.reset()
            source=nil
            guard enabled,window.attachedSheet==nil else {return false}
            let point=event.locationInWindow
            source=LibraryDrag.Source.live.allObjects.first {view in
                guard view.window === window,!view.isHiddenOrHasHiddenAncestor,
                      let area=view.config?.inspector.libraryBounds,
                      area.bounds.contains(area.convert(point,from:nil)) else {return false}
                return AestheticArchive.containsDrop(view.convert(point,from:nil),bounds:view.bounds,visible:view.visibleRect)
            }
            guard let source else {return false}
            source.mouseDown(with:event)
        case .leftMouseDragged,.leftMouseUp:
            guard let current=source,current.window === window else {return false}
            if !enabled {current.reset();source=nil;return true}
            if event.type == .leftMouseUp {source=nil;current.mouseUp(with:event)}
            else {current.mouseDragged(with:event)}
        default:return false
        }
        return true
    }
}

private struct LibraryDrag:NSViewRepresentable {
    let item:Aesthetic
    let ids:Set<UUID>
    let inspector:AestheticInspector
    let store:AestheticStore
    let click:()->Void
    func makeNSView(context:Context)->Source {
        let source=Source()
        Source.live.add(source)
        return source
    }
    func updateNSView(_ view:Source,context:Context) {view.config=self}

    final class Source:NSView,NSDraggingSource {
        static let live=NSHashTable<Source>.weakObjects()
        var config:LibraryDrag?
        var start:NSPoint?
        private var moving=Set<UUID>()
        private weak var target:LibraryTarget.Target?
        private var ghost:NSImageView?
        private func destination(at point:NSPoint)->LibraryTarget.Target? {
            LibraryTarget.Target.live.allObjects.first {view in
                view.window === window && !view.isHiddenOrHasHiddenAncestor &&
                    view.config?.enabled == true && AestheticArchive.containsDrop(view.convert(point,from:nil),bounds:view.bounds,visible:view.visibleRect)
            }
        }
        func reset() {
            target?.config?.hover(false);target=nil
            ghost?.removeFromSuperview();ghost=nil
            start=nil;moving=[]
        }
        override func viewWillMove(toWindow newWindow:NSWindow?) {
            if newWindow==nil {reset()}
            super.viewWillMove(toWindow:newWindow)
        }
        override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
        override func hitTest(_ point:NSPoint)->NSView? {
            NSApp.currentEvent?.type == .rightMouseDown ? nil:super.hitTest(point)
        }
        override func mouseDown(with event:NSEvent) {
            reset()
            start=event.locationInWindow
            config?.inspector.dismiss(immediately:true)
        }
        override func mouseUp(with event:NSEvent) {
            guard start != nil else {return}
            let ids=moving,drop=destination(at:event.locationInWindow)
            reset()
            if !ids.isEmpty {drop?.config?.receive(ids)}
            else if bounds.contains(convert(event.locationInWindow,from:nil)) {config?.click()}
        }
        override func mouseDragged(with event:NSEvent) {
            let point=event.locationInWindow
            guard let config,let origin=start,let host=window?.contentView else {return}
            if moving.isEmpty {
                guard hypot(point.x-origin.x,point.y-origin.y)>3 else {return}
                moving=config.ids
                let preview=NSImageView(frame:NSRect(x:0,y:0,width:58,height:46))
                preview.image=config.store.localURL(config.item).flatMap(ImageCollection.cachedThumbnail) ?? NSImage(systemSymbolName:"photo",accessibilityDescription:nil)
                preview.imageScaling = .scaleProportionallyUpOrDown
                preview.alphaValue=0.8;preview.wantsLayer=true
                preview.layer?.cornerRadius=8;preview.layer?.masksToBounds=true
                host.addSubview(preview);ghost=preview
            }
            let next=destination(at:point)
            if next !== target {
                target?.config?.hover(false);target=next;target?.config?.hover(true)
            }
            let local=host.convert(point,from:nil)
            ghost?.setFrameOrigin(NSPoint(x:local.x+10,y:local.y-20))
            // Handle grouping locally, even when the source image is still downloading.
            // Only start a system file drag once the pointer leaves the library.
            let area=config.inspector.libraryBounds
            guard next==nil,let area,!area.bounds.insetBy(dx:-16,dy:-16).contains(area.convert(point,from:nil)),
                  config.store.localURL(config.item) != nil else {return}
            reset()
            guard let (url,type,data)=config.store.dragFile(config.item) else {return}
            let paste=NSPasteboardItem()
            paste.setString("library",forType:LibraryTarget.kind)
            paste.setString(url.absoluteString,forType:.fileURL)
            paste.setData(data,forType:NSPasteboard.PasteboardType(type.identifier))
            let drag=NSDraggingItem(pasteboardWriter:paste)
            let image=config.store.localURL(config.item).flatMap(ImageCollection.cachedThumbnail) ?? NSImage(systemSymbolName:"photo",accessibilityDescription:nil)
            drag.setDraggingFrame(NSRect(origin:convert(point,from:nil),size:bounds.size),contents:image)
            beginDraggingSession(with:[drag],event:event,source:self)
        }
        func draggingSession(_ session:NSDraggingSession,sourceOperationMaskFor context:NSDraggingContext)->NSDragOperation {
            context == .withinApplication ? .move:.copy
        }

    }
}

private struct LibraryTarget:NSViewRepresentable {
    static let kind=NSPasteboard.PasteboardType(AestheticArchive.dragType.identifier)
    let enabled:Bool
    let hover:(Bool)->Void
    let receive:(Set<UUID>)->Void
    func makeNSView(context:Context)->Target {
        let view=Target()
        Target.live.add(view)
        return view
    }
    func updateNSView(_ view:Target,context:Context) {view.config=self}
    final class Target:NSView {
        static let live=NSHashTable<Target>.weakObjects()
        var config:LibraryTarget?
        override func hitTest(_ point:NSPoint)->NSView? {nil}
    }
}
private struct LibraryBounds:NSViewRepresentable {
    let inspector:AestheticInspector
    func makeNSView(context:Context)->NSView {NSView()}
    func updateNSView(_ view:NSView,context:Context) {inspector.libraryBounds=view}
}

struct AestheticsView: View {
    @ObservedObject var store: AestheticStore
    let owner:NSWindow
    let requestKeyboard: () -> Void
    @Binding var interacting: Bool
    var dropping = false
    var active=true
    var search=""
    var command:Binding<AestheticAction?>?
    @StateObject private var inspector=AestheticInspector()
    @State private var filter=AestheticFilter.all
    @State private var dropTarget:AestheticFilter?
    @State private var selecting=false
    @State private var selected=Set<UUID>()
    @State private var newGroupTarget=false
    @State private var pendingGroupImages=Set<UUID>()
    @State private var groupDraft=""
    @State private var editingGroup:UUID?
    @State private var enteringGroup=false
    @State private var choosing=false
    @State private var draft=""
    @State private var enteringLink=false
    @FocusState private var editing: Bool
    private func chooseImages() {
        choosing=true;interacting=true
        requestKeyboard()
        let panel=NSOpenPanel();panel.allowsMultipleSelection=true;panel.canChooseDirectories=false
        panel.allowedContentTypes=[.image];panel.prompt="上传图片"
        let group:UUID?
        if case .group(let id)=filter {group=id} else {group=nil}
        panel.beginSheetModal(for:owner) {response in
            if response == .OK {panel.urls.forEach{store.importFile($0,to:group)}}
            choosing=false;updateInteraction()
        }
    }
    private func addLink() {
        store.add(draft)
        if store.feedback.isEmpty {draft="";enteringLink=false;editing=false}
    }
    private var visible:[Aesthetic] {
        store.items.filter {item in
            let matches:Bool
            switch filter {
            case .all:matches=true
            case .ungrouped:matches=store.grouping.group(for:item.id)==nil
            case .group(let id):matches=store.grouping.group(for:item.id)==id
            }
            return matches && (search.isEmpty || item.title.localizedCaseInsensitiveContains(search) || item.author.localizedCaseInsensitiveContains(search))
        }
    }
    private func updateInteraction() {interacting=editing || choosing || enteringGroup || inspector.activeID != nil}
    static func toggleAll(_ selected:Set<UUID>,in scope:Set<UUID>)->Set<UUID> {
        selected == scope ? []:scope
    }
    private var exportIDs:Set<UUID> {selecting ? selected:Set(visible.map(\.id))}
    private var exportName:String {
        if selecting {return "选中图片"}
        if !search.isEmpty {return "筛选结果"}
        switch filter {
        case .all:return "全部"
        case .ungrouped:return "未分组"
        case .group(let id):return store.grouping.groups.first{$0.id==id}?.name ?? "分组"
        }
    }
    private func chooseExport(all:Bool=false) {
        let ids=all ? store.allImageIDs:exportIDs
        let name=all ? "全部":exportName
        guard !ids.isEmpty,!store.isExporting,!choosing else {return}
        inspector.dismiss();choosing=true;updateInteraction();requestKeyboard()
        let panel=NSSavePanel();panel.allowedContentTypes=[.zip];panel.canCreateDirectories=true
        panel.nameFieldStringValue="审美-"+name.replacingOccurrences(of:"/",with:"-")+".zip";panel.prompt="导出"
        panel.beginSheetModal(for:owner) {response in
            choosing=false;updateInteraction()
            guard response == .OK,let url=panel.url else {return}
            Task {
                let access=url.startAccessingSecurityScopedResource()
                defer {if access {url.stopAccessingSecurityScopedResource()}}
                await store.exportImages(ids,to:url)
            }
        }
    }
    private func editGroup(_ group:AestheticGroup?=nil,moving ids:Set<UUID>?=nil) {
        pendingGroupImages=group == nil ? (ids ?? selected):[]
        store.feedback=""
        inspector.dismiss();editingGroup=group?.id;groupDraft=group?.name ?? "";enteringGroup=true
        requestKeyboard();editing=true;updateInteraction()
    }
    private func saveGroup() {
        if let id=editingGroup {store.renameGroup(id,name:groupDraft)}
        else if let id=store.createGroup(groupDraft,moving:pendingGroupImages) {
            filter = .group(id)
        }
        if store.feedback.isEmpty {enteringGroup=false;editing=false;selected=[];selecting=false;updateInteraction()}
    }
    @ViewBuilder private func destinations(_ ids:Set<UUID>)->some View {
        Button("未分组") {store.moveImages(ids,to:nil)}
        ForEach(store.grouping.groups) {group in
            Button(group.name) {store.moveImages(ids,to:group.id)}
        }
        Divider()
        Button("新建分组…") {editGroup(moving:ids)}
    }
    private func groupLabel(_ title:String,count:Int?=nil,selected:Bool,targeted:Bool=false)->some View {
        HStack(spacing:6) {
            Text(title).font(.system(size:12,weight:selected || targeted ? .semibold:.regular)).lineLimit(1)
            if let count {
                Text(String(count)).font(.system(size:10,weight:.medium)).monospacedDigit()
                    .padding(.horizontal,5).frame(minWidth:17,minHeight:17)
                    .background(.primary.opacity(0.09),in:Capsule())
            }
        }.fixedSize().padding(.horizontal,10).frame(height:30)
            .foregroundStyle(selected || targeted ? Color.primary:Color.secondary)
            .background(Color.primary.opacity(targeted ? 0.20:selected ? 0.12:0.04),in:Capsule())
            .overlay {if targeted {Capsule().strokeBorder(Color.accentColor,lineWidth:2)}}
            .contentShape(Rectangle())
    }
    private func groupButton(_ title:String,count:Int,destination:AestheticFilter)->some View {
        Button {filter=destination} label: {
            groupLabel(title,count:count,selected:filter==destination,targeted:dropTarget==destination)
        }
        .overlay {
            LibraryTarget(enabled:active,hover:{over in
                if over {dropTarget=destination} else if dropTarget==destination {dropTarget=nil}
            },receive:{ids in
                let group:UUID?
                if case .group(let id)=destination {group=id} else {group=nil}
                store.moveImages(ids,to:group)
                guard store.feedback.isEmpty else {return}
                selected=[];selecting=false
                store.feedback="已移入「"+title+"」 · \(ids.count) 张"
            })
        }
        .onDrop(of:[UTType.fileURL.identifier],isTargeted:Binding(get:{dropTarget==destination},set:{over in
            if over {dropTarget=destination} else if dropTarget==destination {dropTarget=nil}
        })) {providers in
            guard active,!providers.contains(where:{$0.hasItemConformingToTypeIdentifier(AestheticArchive.dragType.identifier)}) else {return false}
            if case .group(let id)=destination {return store.receiveGroupDrop(providers,to:id)}
            return store.receiveGroupDrop(providers,to:nil)
        }
    }
    private var groups:some View {
        VStack(spacing:6) {
            HStack(spacing:8) {
                ScrollView(.horizontal) {
                    HStack(spacing:6) {
                        Button {filter = .all} label:{groupLabel("全部",count:store.items.count,selected:filter == .all)}
                        groupButton("未分组",count:store.items.filter{store.grouping.group(for:$0.id)==nil}.count,destination:.ungrouped)
                        ForEach(store.grouping.groups) {group in
                            groupButton(group.name,count:store.items.filter{store.grouping.group(for:$0.id)==group.id}.count,destination:.group(group.id))
                                .contextMenu {
                                    Button("重命名…") {editGroup(group)}
                                    Button("向前移动") {store.moveGroup(group.id,by:-1)}.disabled(store.grouping.groups.first?.id==group.id)
                                    Button("向后移动") {store.moveGroup(group.id,by:1)}.disabled(store.grouping.groups.last?.id==group.id)
                                    Button("解散分组，保留图片") {store.dissolveGroup(group.id)}
                                }
                        }
                    }
                }.scrollIndicators(.never)
                Button {editGroup()} label:{
                    Label("新建分组",systemImage:"folder.badge.plus").fixedSize()
                        .padding(.horizontal,10).frame(height:30)
                        .background(Color.primary.opacity(newGroupTarget ? 0.18:0.04),in:Capsule())
                        .overlay {Capsule().strokeBorder(newGroupTarget ? Color.accentColor:Color.secondary.opacity(0.45),style:StrokeStyle(lineWidth:newGroupTarget ? 2:1,dash:[4,3]))}
                        .contentShape(Rectangle())
                }.help("新建分组，或拖入图片建组").accessibilityLabel("新建分组")
                    .overlay {
                        LibraryTarget(enabled:active && !enteringGroup,hover:{newGroupTarget=$0},receive:{editGroup(moving:$0)})
                    }
                    .popover(isPresented:$enteringGroup,attachmentAnchor:.rect(.bounds),arrowEdge:.bottom) {
                        VStack(alignment:.leading,spacing:12) {
                            Text(editingGroup==nil ? "新建分组":"重命名分组").font(RowTypography.title)
                            if !pendingGroupImages.isEmpty {
                                Text("保存后移入 \(pendingGroupImages.count) 张图片").foregroundStyle(.secondary)
                            }
                            TextField("分组名称",text:$groupDraft).textFieldStyle(.plain).focused($editing).onSubmit(saveGroup)
                                .padding(10).background(Color.primary.opacity(0.06),in:RoundedRectangle(cornerRadius:12))
                            if !store.feedback.isEmpty {Text(store.feedback).foregroundStyle(.secondary)}
                            HStack {Spacer();Button("取消") {enteringGroup=false};Button("保存",action:saveGroup)}.buttonStyle(QuietButton())
                        }.font(.system(size:12)).padding(16).frame(width:260)
                    }
            }.frame(height:30)
            HStack(spacing:8) {
                if selecting {
                    let scope=Set(visible.map(\.id))
                    let allSelected = !scope.isEmpty && selected == scope
                    Button(allSelected ? "取消全选":"全选") {selected=Self.toggleAll(selected,in:scope)}
                        .fixedSize().disabled(scope.isEmpty).foregroundStyle(Color.primary)
                    Menu("移动 \(selected.count)") {destinations(selected)}.disabled(selected.isEmpty).fixedSize()
                }
                Button(selecting ? "完成":"选择") {inspector.dismiss();selecting.toggle();selected=[]}.foregroundStyle(selecting ? Color.primary:Color.secondary)
                if !selecting {Button(action:chooseImages) {Label("上传",systemImage:"photo.badge.plus").fixedSize().frame(height:26)}.help("上传图片").accessibilityLabel("上传图片")}
                Spacer(minLength:0)
                if selecting || filter != .all || !search.isEmpty {
                    Button {chooseExport()} label:{Image(systemName:"square.and.arrow.up").font(PanelIcon.action).frame(width:24,height:28)}
                        .disabled(exportIDs.isEmpty || store.isExporting).help("打包导出 · "+exportName).accessibilityLabel("打包导出").accessibilityValue(exportName)
                }
                Button(store.isExporting ? "打包中…":"导出全部") {chooseExport(all:true)}
                    .fixedSize().disabled(store.items.isEmpty || store.isExporting)
                    .help("将整个审美库按分组导出为 ZIP，忽略搜索和选择")
            }.foregroundStyle(.secondary).frame(height:26).padding(.leading,10).padding(.trailing,6)
        }.font(.system(size:11,weight:.medium)).buttonStyle(QuietButton())
    }
    private func card(_ item:Aesthetic)->some View {
        let ids=selected.contains(item.id) ? selected:Set([item.id])
        let open:()->Void = {
            if selecting {if !selected.insert(item.id).inserted {selected.remove(item.id)}}
            else if let url=store.localURL(item) {inspector.show(item,url:url,owner:owner)}
            else if !item.error.isEmpty {store.refresh(item.id)}
        }
        return VStack(alignment:.leading,spacing:6) {
            Button(action:open) {
                AestheticPreview(url:store.localURL(item),failed:!item.error.isEmpty,revision:item.previewRevision)
                    .frame(maxWidth:.infinity).frame(height:82)
                    .overlay(alignment:.topLeading) {
                        if selecting {Image(systemName:selected.contains(item.id) ? "checkmark.circle.fill":"circle").font(.system(size:16)).foregroundStyle(.white).shadow(radius:3).padding(8)}
                    }
            }.buttonStyle(PanelCardButtonStyle(selected:selected.contains(item.id),radius:PanelGeometry.imageRadius)).accessibilityLabel("预览 "+item.title)
                .background(AestheticAnchor(id:item.id,inspector:inspector))
                .onHover {inspector.hover($0 && !selecting && active,item:item,url:store.localURL(item),owner:owner)}
            Text(item.title).font(RowTypography.title).lineLimit(1).truncationMode(.middle)
            HStack(spacing:6) {
                Text(item.source.isFileURL ? "本地图片":item.source.host?.contains("pinterest")==true || item.source.host?.contains("pinimg")==true ? "Pinterest":item.source.host?.contains("huaban")==true ? "花瓣":item.source.host ?? "图片")
                    .font(RowTypography.detail).foregroundStyle(PanelTone.detail).lineLimit(1)
                Spacer(minLength:0)
                if !item.error.isEmpty {Button {store.refresh(item.id)} label:{Image(systemName:"arrow.clockwise").font(PanelIcon.action).foregroundStyle(.orange)}.buttonStyle(QuietButton()).help("获取失败 · 重试")}
            }.padding(.trailing,28).frame(height:24)
                .overlay(alignment:.trailing) {
                    Button(role:.destructive) {store.remove(item.id)} label: {
                        RemovalGlyph(height:24)
                    }.buttonStyle(QuietButton()).help("删除这张图片")
                        .accessibilityLabel("删除 "+item.title)
                }
        }.padding(PanelGeometry.inset).frame(maxWidth:.infinity,alignment:.leading)
            .modifier(PanelCardSurface(selected:inspector.activeID==item.id || selected.contains(item.id)))
            .overlay(alignment:.top) {
                // Leave the bottom row available for retry and delete.
                LibraryDrag(item:item,ids:ids,inspector:inspector,store:store,click:open)
                    .padding(.bottom,PanelGeometry.inset+24)
            }
            .contextMenu {
                Menu("移至分组") {destinations(ids)}
                Button("打开来源") {NSWorkspace.shared.open(item.source)}
                if !item.source.isFileURL {Button("重新抓取") {store.refresh(item.id)}}
                Button("保存来源到网页收藏") {_ = favoriteStore.add(item.source.absoluteString)}
                Button("删除图片") {store.remove(item.id)}
            }
    }
    var body: some View {
        VStack(spacing:12) {
            groups
            if enteringLink {
                HStack(spacing:8) {
                    TextField("Pinterest、花瓣或原图链接",text:$draft).textFieldStyle(.plain).focused($editing).onSubmit(addLink)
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
                            Text("Pinterest · 花瓣 · 本地图片").font(.system(size:11)).foregroundStyle(.secondary)
                        }
                        Button("上传图片",action:chooseImages).font(.system(size:12,weight:.medium)).foregroundStyle(Color.cloudAccent).buttonStyle(QuietButton()).frame(height:24)
                    }.frame(height:160)
                }
            } else {
                Group {
                    if visible.isEmpty {PanelEmptyState(title:"没有匹配的图片",height:160)}
                    else {
                        GeometryReader {area in
                            let columns=max(2,Int((area.size.width+8)/132))
                            let width=(area.size.width+8)/CGFloat(columns)-8
                            ScrollView(.horizontal) {
                                LazyHStack(spacing:8) {ForEach(visible) {item in card(item).frame(width:width,height:160)}}
                            }.scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
                        }
                    }
                }.frame(height:160).overlay {
                    if dropping {RoundedRectangle(cornerRadius:PanelGeometry.cardRadius).strokeBorder(Color.cloudAccent.opacity(0.55),lineWidth:1).allowsHitTesting(false)}
                }
            }
            if !store.feedback.isEmpty {
                Text(store.feedback).font(.system(size:10)).foregroundStyle(.secondary)
                    .task(id:store.feedback) {
                        let message=store.feedback
                        guard message.hasPrefix("已移入「") else {return}
                        try? await Task.sleep(for:.seconds(2))
                        if !Task.isCancelled,store.feedback==message {store.feedback=""}
                    }
            }
        }.background(LibraryBounds(inspector:inspector)).contextMenu {
            Button("新建分组…") {editGroup()}
            Button("选择多张图片") {inspector.dismiss();selecting=true}
            Button("上传图片",action:chooseImages)
            Button("导出全部图片…") {chooseExport(all:true)}.disabled(store.items.isEmpty || store.isExporting)
            Button("打包导出 · "+exportName+"…") {chooseExport()}.disabled(exportIDs.isEmpty || store.isExporting)
            Button("粘贴图片链接") {if let raw=NSPasteboard.general.string(forType:.string) {store.add(raw)}}
            Button("输入图片链接") {enteringLink=true;requestKeyboard();editing=true}
            Button("清空审美收藏",action:store.clear)
        }.onChange(of:editing) {if editing {requestKeyboard()};updateInteraction()}
            .onChange(of:enteringGroup) {if !enteringGroup {editing=false;pendingGroupImages=[]};updateInteraction()}
            .onChange(of:command?.wrappedValue) {
                guard let action=command?.wrappedValue else {return}
                switch action {
                case .createGroup:editGroup()
                case .upload:chooseImages()
                case .select:inspector.dismiss();selecting=true
                case .export:chooseExport()
                case .exportAll:chooseExport(all:true)
                }
                command?.wrappedValue=nil
            }
            .onChange(of:inspector.activeID) {updateInteraction()}
            .onChange(of:filter) {inspector.dismiss();selected=[]}
            .onChange(of:store.grouping.groups) {
                if case .group(let id)=filter,!store.grouping.groups.contains(where:{$0.id==id}) {filter = .ungrouped}
            }
            .onChange(of:visible.map(\.id)) {_,ids in
                selected.formIntersection(Set(ids))
                if let id=inspector.activeID,!store.items.contains(where:{$0.id==id}) {inspector.dismiss()}
            }
            .onChange(of:active) {if !active {inspector.dismiss(immediately:true);editing=false;enteringGroup=false;dropTarget=nil;interacting=false}}
            .onDisappear {inspector.dismiss(immediately:true);interacting=false}
    }
}
