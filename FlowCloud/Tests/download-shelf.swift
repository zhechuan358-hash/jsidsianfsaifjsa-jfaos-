import Foundation

@main struct DownloadShelfChecks {
    static func main() throws {
        let fm=FileManager.default,root=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        defer {try? fm.removeItem(at:root)}
        let desktop=root.appendingPathComponent("Desktop"),downloads=root.appendingPathComponent("Downloads")
        try fm.createDirectory(at:desktop,withIntermediateDirectories:true);try fm.createDirectory(at:downloads,withIntermediateDirectories:true)
        let saved=root.appendingPathComponent("state.json")
        let shelf=try DownloadShelf(stateURL:saved,desktop:desktop)
        let first=shelf.directory!
        try "既有下载".write(to:downloads.appendingPathComponent("old.txt"),atomically:true,encoding:.utf8)
        try shelf.scan([downloads]);try shelf.scan([downloads])
        let initial=try fm.contentsOfDirectory(atPath:first.path)
        precondition(initial.isEmpty)
        let pending=downloads.appendingPathComponent("working.crdownload")
        try "未完成".write(to:pending,atomically:true,encoding:.utf8)
        let file=downloads.appendingPathComponent("new.txt")
        try "完整内容".write(to:file,atomically:true,encoding:.utf8)
        try fm.setAttributes([.modificationDate:Date().addingTimeInterval(-5)],ofItemAtPath:file.path)
        try shelf.scan([downloads]);try shelf.scan([downloads])
        let copied=try String(contentsOf:first.appendingPathComponent("new.txt"),encoding:.utf8)
        precondition(copied=="完整内容")
        precondition(!fm.fileExists(atPath:first.appendingPathComponent("working.crdownload").path))
        let renamed=desktop.appendingPathComponent("我的资料")
        try fm.moveItem(at:first,to:renamed)
        precondition(shelf.directory?.path==renamed.path,"Resolved: \(String(describing:shelf.directory)), renamed: \(renamed)")
        let second=downloads.appendingPathComponent("next.txt")
        try "新的下载".write(to:second,atomically:true,encoding:.utf8)
        try fm.setAttributes([.modificationDate:Date().addingTimeInterval(-5)],ofItemAtPath:second.path)
        try shelf.scan([downloads]);try shelf.scan([downloads])
        precondition(!fm.fileExists(atPath:first.path))
        precondition(fm.fileExists(atPath:renamed.appendingPathComponent("new.txt").path))
        let next=try String(contentsOf:renamed.appendingPathComponent("next.txt"),encoding:.utf8)
        precondition(next=="新的下载")
        let reopened=try DownloadShelf(stateURL:saved,desktop:desktop)
        precondition(reopened.directory?.path==renamed.path && reopened.references.map(\.path)==[renamed.path])
        let original=try String(contentsOf:file,encoding:.utf8)
        precondition(original=="完整内容")
        shelf.saveReferences([])
        var hidden=false
        for _ in 0..<100 {
            Thread.sleep(forTimeInterval:0.01)
            let check=try DownloadShelf(stateURL:saved,desktop:desktop)
            if check.references.isEmpty {hidden=true;break}
        }
        precondition(hidden && fm.fileExists(atPath:renamed.appendingPathComponent("new.txt").path))
        print("Stable downloads, partial exclusion, originals, folder rename and bookmark restart passed")
    }
}
