import Foundation

/// Bookmarks track the actual folder even when it is renamed in Finder.
final class DownloadShelf {
    private struct State:Codable {
        var folder:Data
        var references:[Data]
        var visible:Bool
        var processed:[String:String]
    }
    private let stateURL:URL
    private var state:State
    private let queue=DispatchQueue(label:"local.flowcloud.downloads",qos:.utility)
    private var reading=false
    private var baseline=false
    private var observed=[String:String]()
    private var lastDirectory:URL?
    var onDownload:((URL)->Void)?
    var onDirectory:((URL,URL?)->Void)?
    var onError:((String)->Void)?
    private var lastError=""
    init(stateURL:URL,desktop:URL) throws {
        self.stateURL=stateURL
        if let data=try? Data(contentsOf:stateURL),let saved=try? JSONDecoder().decode(State.self,from:data) {state=saved}
        else {
            let directory=desktop.appendingPathComponent("FlowCloud暂存",isDirectory:true)
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            state=State(folder:try directory.bookmarkData(),references:[],visible:true,processed:[:])
            try save()
        }
    }
    private static func resolve(_ data:Data)throws->URL {
        var stale=false
        let url=try URL(resolvingBookmarkData:data,options:[.withoutUI,.withoutMounting],relativeTo:nil,bookmarkDataIsStale:&stale)
        guard FileManager.default.fileExists(atPath:url.path) else {throw CocoaError(.fileNoSuchFile)}
        return url.standardizedFileURL
    }
    var directory:URL? {try? Self.resolve(state.folder)}
    var references:[URL] {
        let files=state.references.compactMap{try? Self.resolve($0)}
        guard state.visible,let directory else {return files}
        return [directory]+files.filter{$0 != directory}
    }
    func saveReferences(_ urls:[URL]) {
        // Serialise all writes with the download scan; removal never deletes a file.
        queue.async {
            guard let directory=self.directory else {return}
            self.state.visible=urls.contains(directory)
            self.state.references=urls.filter{$0 != directory}.compactMap{try? $0.bookmarkData()}
            do {try self.save()} catch {self.report("暂存记录保存失败")}
        }
    }
    private func save() throws {
        try FileManager.default.createDirectory(at:stateURL.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(state).write(to:stateURL,options:.atomic)
    }
    private func report(_ message:String) {
        guard lastError != message else {return};lastError=message
        DispatchQueue.main.async {self.onError?(message)}
    }
    static func downloadDirectories(home:URL=FileManager.default.homeDirectoryForCurrentUser)->[URL] {
        var urls=[home.appendingPathComponent("Downloads",isDirectory:true)]
        let safari=home.appendingPathComponent("Library/Preferences/com.apple.Safari.plist")
        if let data=try? Data(contentsOf:safari),let plist=try? PropertyListSerialization.propertyList(from:data,format:nil) as? [String:Any],let path=plist["DownloadsPath"] as? String,path.hasPrefix("/") {urls.append(URL(fileURLWithPath:path,isDirectory:true))}
        for app in ["Google/Chrome","Microsoft Edge","BraveSoftware/Brave-Browser","Chromium"] {
            let root=home.appendingPathComponent("Library/Application Support/"+app)
            for profile in (try? FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)) ?? [] where profile.lastPathComponent == "Default" || profile.lastPathComponent.hasPrefix("Profile ") {
                if let data=try? Data(contentsOf:profile.appendingPathComponent("Preferences")),let json=try? JSONSerialization.jsonObject(with:data) as? [String:Any],let download=json["download"] as? [String:Any],let path=download["default_directory"] as? String,path.hasPrefix("/") {urls.append(URL(fileURLWithPath:path,isDirectory:true))}
            }
        }
        return Array(Set(urls.map(\.standardizedFileURL)))
    }
    func refresh() {
        guard !reading else {return};reading=true
        queue.async {
            do {try self.scan(Self.downloadDirectories())} catch {self.report("暂存目录不可访问，请在 Finder 中检查目录")}
            DispatchQueue.main.async {self.reading=false}
        }
    }
    /// Requires two identical observations; existing downloads are only a baseline.
    func scan(_ directories:[URL]) throws {
        let processed=state.processed
        guard let target=directory else {throw CocoaError(.fileNoSuchFile)}
        if lastDirectory != target {
            let previous=lastDirectory;lastDirectory=target;state.folder=try target.bookmarkData();try save()
            if state.visible {DispatchQueue.main.async {self.onDirectory?(target,previous)}}
        }
        var next=[String:String]()
        for directory in directories where directory.standardizedFileURL != target {
            let files=(try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey],options:[.skipsHiddenFiles])) ?? []
            for file in files {
                let ext=file.pathExtension.lowercased()
                guard !["download","crdownload","part","partial","tmp"].contains(ext),!file.lastPathComponent.hasPrefix("Unconfirmed "),
                      let values=try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey]),values.isRegularFile==true,values.isSymbolicLink != true,
                      let size=values.fileSize,size>0,let date=values.contentModificationDate else {continue}
                let key=file.standardizedFileURL.path,fingerprint="\(size):\(date.timeIntervalSince1970)"
                next[key]=fingerprint
                if !baseline {state.processed[key]=fingerprint;continue}
                guard state.processed[key] != fingerprint,observed[key]==fingerprint,Date().timeIntervalSince(date)>1 else {continue}
                var number=0
                while true {
                    let name=number==0 ? file.lastPathComponent:file.deletingPathExtension().lastPathComponent+" (\(number))"+(ext.isEmpty ? "":"."+ext)
                    let destination=target.appendingPathComponent(name)
                    do {
                        try FileManager.default.copyItem(at:file,to:destination)
                        let after=try file.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey])
                        guard after.fileSize==size,after.contentModificationDate==date else {try? FileManager.default.removeItem(at:destination);break}
                        state.processed[key]=fingerprint;try save()
                        DispatchQueue.main.async {self.onDownload?(destination)}
                        break
                    } catch {
                        if (error as NSError).code==NSFileWriteFileExistsError {number+=1;continue}
                        throw error
                    }
                }
            }
        }
        observed=next;baseline=true
        if state.processed.count>4096 {state.processed=state.processed.filter{next[$0.key] != nil}}
        if processed != state.processed {try save()}
        lastError=""
    }
}
