"""Verify original-byte ZIP export and internal/external group drops with isolated data."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
with tempfile.TemporaryDirectory(prefix="flowcloud-aesthetics-check-") as temporary:
    directory = Path(temporary)
    parser = (root / "Favorites.swift").read_text().split("@MainActor final class FavoriteStore:")[0]
    store = (root / "Aesthetics.swift").read_text().split("let aestheticStore=")[0]
    source = parser + "\n" + store + r'''
let directory=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let bounds=CGRect(x:0,y:0,width:88,height:30)
let viewport=CGRect(x:-500,y:-252,width:600,height:342)
precondition(!AestheticArchive.containsDrop(CGPoint(x:-340,y:13),bounds:bounds,visible:viewport))
precondition(AestheticArchive.containsDrop(CGPoint(x:42,y:13),bounds:bounds,visible:viewport))
precondition(!AestheticArchive.containsDrop(CGPoint(x:4,y:13),bounds:bounds,visible:CGRect(x:20,y:0,width:68,height:30)))
let store=MainActor.assumeIsolated {AestheticStore(directory:directory.appendingPathComponent("library"))}
let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:24,pixelsHigh:12,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
let data=bitmap.representation(using:.png,properties:[:])!
let original=directory.appendingPathComponent("原图.png")
try data.write(to:original)
var first=UUID(),second=UUID(),ids=Set<UUID>(),provider=NSItemProvider()
MainActor.assumeIsolated {
    first=store.createGroup("重复/组名")!;second=store.createGroup("重复/组名")!
    store.importImage(data,title:"同名/图片")
    store.importImage(data,title:"同名/图片")
    ids=Set(store.items.map(\.id))
    provider=store.dragProvider(store.items[0],ids:ids)
    precondition(provider.hasItemConformingToTypeIdentifier(AestheticArchive.dragType.identifier))
    precondition(provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier))
    precondition(store.receiveGroupDrop([provider],to:first))
}
func wait(_ condition:()->Bool) {
    let deadline=Date().addingTimeInterval(10)
    while !condition(),Date()<deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.02))}
    precondition(condition(),"Asynchronous operation timed out")
}
wait {MainActor.assumeIsolated {store.grouping.assignments.count==2}}
MainActor.assumeIsolated {
    precondition(store.items.count==2,"Internal drag duplicated images")
    precondition(store.grouping.assignments.values.allSatisfy{$0==first},"Multi-drag missed selected images")
    precondition(store.receiveGroupDrop([provider],to:nil))
}
wait {MainActor.assumeIsolated {store.grouping.assignments.isEmpty}}
var dropped=Set<UUID>()
MainActor.assumeIsolated {store.loadDraggedImages(provider) {dropped=$0}}
wait {dropped==ids}
MainActor.assumeIsolated {
    let before=store.grouping
    precondition(before.groups.count==2 && before.assignments.isEmpty,"Dropping before confirmation modified the library")
    precondition(store.createGroup("  ",moving:dropped)==nil && store.grouping==before)
    precondition(store.createGroup("过期",moving:[UUID()])==nil && store.grouping==before)
    let created=store.createGroup("  新组  ",moving:dropped)!
    let saved=AestheticStore(directory:directory.appendingPathComponent("library"))
    precondition(saved.grouping.groups.last?.name=="新组" && saved.items.count==2)
    precondition(dropped.allSatisfy{saved.grouping.group(for:$0)==created})
    store.dissolveGroup(created)
}
let external=NSItemProvider()
external.registerDataRepresentation(forTypeIdentifier:UTType.fileURL.identifier,visibility:.all) {done in done(original.dataRepresentation,nil);return nil}
MainActor.assumeIsolated {precondition(store.receiveGroupDrop([external],to:second))}
wait {MainActor.assumeIsolated {store.items.count==3}}
var snapshots=[AestheticArchive.Image]()
var indexBefore=Data(),groupsBefore=Data()
MainActor.assumeIsolated {
    precondition(store.grouping.group(for:store.items[0].id)==second,"File drop ignored its target group")
    store.moveImages(Set([store.items[1].id]),to:first)
    snapshots=store.items.map{item in AestheticArchive.Image(item:item,local:store.localURL(item),group:store.grouping.groups.first{group in group.id==store.grouping.group(for:item.id)})}
    indexBefore=try! Data(contentsOf:directory.appendingPathComponent("library/aesthetics.json"))
    groupsBefore=try! Data(contentsOf:directory.appendingPathComponent("library/groups.json"))
}
let pending=Aesthetic(id:UUID(),title:"抓取中",author:"作者",source:URL(string:"https://example.org/pin/1")!)
snapshots.append(AestheticArchive.Image(item:pending,local:nil,group:nil))
let zip=directory.appendingPathComponent("导出.zip")
precondition(try! AestheticArchive.write(snapshots,to:zip)==3)
let unzip=Process();unzip.executableURL=URL(fileURLWithPath:"/usr/bin/ditto")
let expanded=directory.appendingPathComponent("expanded")
unzip.arguments=["-x","-k",zip.path,expanded.path];try unzip.run();unzip.waitUntilExit()
precondition(unzip.terminationStatus==0)
let folder=expanded.appendingPathComponent("审美图片")
let entries=try JSONSerialization.jsonObject(with:Data(contentsOf:folder.appendingPathComponent("来源信息.json"))) as! [[String:Any]]
precondition(entries.count==4 && entries.last!["status"] as? String=="原图尚未获取")
let paths=entries.compactMap{$0["file"] as? String}
precondition(paths.count==3 && Set(paths).count==3,"Duplicate titles overwrote images")
precondition(Set(paths.compactMap{$0.split(separator:"/").first}).count==3,"Duplicate groups merged")
for path in paths {precondition(try! Data(contentsOf:folder.appendingPathComponent(path))==data,"Export changed original bytes")}
precondition(try! Data(contentsOf:directory.appendingPathComponent("library/aesthetics.json"))==indexBefore)
precondition(try! Data(contentsOf:directory.appendingPathComponent("library/groups.json"))==groupsBefore)
precondition(try! Data(contentsOf:original)==data)
let saved=try Data(contentsOf:zip)
do {_ = try AestheticArchive.write([snapshots.last!],to:zip);preconditionFailure("Empty originals exported")} catch {}
precondition(try! Data(contentsOf:zip)==saved,"Failed export damaged an existing ZIP")
precondition(try! AestheticArchive.write([snapshots[0]],to:zip)==1,"Existing ZIP was not replaceable")
let blocked=directory.appendingPathComponent("blocked.zip")
try FileManager.default.createDirectory(at:blocked,withIntermediateDirectories:true)
do {_ = try AestheticArchive.write(snapshots,to:blocked);preconditionFailure("Directory overwritten")} catch {}
let remnants=try FileManager.default.contentsOfDirectory(atPath:directory.path).filter{$0.hasPrefix(".flowcloud-")}
precondition(remnants.isEmpty,"Failed export left partial archives")
var finished=false
Task { @MainActor in
    await store.exportImages(Set([store.items[0].id]),to:directory.appendingPathComponent("async.zip"))
    precondition(!store.isExporting && store.feedback=="已导出 1 张原图")
    let all=directory.appendingPathComponent("all.zip")
    await store.exportImages(store.allImageIDs,to:all)
    precondition(store.feedback=="已导出 3 张原图" && !store.isExporting)
    let unpack=Process()
    unpack.executableURL=URL(fileURLWithPath:"/usr/bin/ditto")
    let dest=directory.appendingPathComponent("all")
    unpack.arguments=["-x","-k",all.path,dest.path]
    try! unpack.run();unpack.waitUntilExit()
    let content=dest.appendingPathComponent("审美图片")
    let manifest=try! JSONSerialization.jsonObject(with:Data(contentsOf:content.appendingPathComponent("来源信息.json"))) as! [[String:Any]]
    precondition(manifest.count==3 && Set(manifest.compactMap{($0["file"] as? String)?.split(separator:"/").first}).count==3)
    for entry in manifest {precondition(try! Data(contentsOf:content.appendingPathComponent(entry["file"] as! String))==data)}
    finished=true
}
wait {finished}
print("PASS: whole library ZIP, deferred group creation, persisted multi-image group drag, ungrouping, direct file import, ZIP original bytes, duplicate names, source manifest, missing originals, safe replacement, failed-output cleanup and async export")
'''
    swift = directory / "main.swift"
    swift.write_text(source)
    executable = directory / "check"
    subprocess.run(["swiftc", "-module-cache-path", "/tmp/flowModules", "-O", str(swift), "-o", str(executable)], check=True)
    subprocess.run([str(executable), str(directory)], check=True)
