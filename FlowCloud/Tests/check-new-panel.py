from pathlib import Path
import subprocess, tempfile

root=Path(__file__).resolve().parent.parent
with tempfile.TemporaryDirectory(prefix='flowcloud-new-panel-') as temporary:
    directory=Path(temporary)
    main=(root/'main.swift').read_text()
    source=main[main.index('enum Destination:'):main.index('final class Monitor:')]
    parts=['import SwiftUI\n', source]
    parts.append(main[main.index('struct QuietButton:'):main.index('struct NotchSlide:')])
    for name, end in [('BrowserCapture.swift',None),('Favorites.swift','struct FavoritesView:'),('Aesthetics.swift','let aestheticStore='),('Conversion.swift','let conversionStore='),('TaskReports.swift',None),('LiveActivities.swift','let liveActivities='),('DropWell.swift',None),('PanelTheme.swift',None)]:
        text=(root/name).read_text()
        parts.append(text.split(end)[0] if end else text)
    parts.append(r'''
let directory=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let capture=BrowserCapture(id:UUID(),url:"https://www.pinterest.com/pin/123/",title:"作品",summary:"",author:"设计师",kind:"image",image:"https://i.pinimg.com/originals/example.jpg")
precondition(capture.valid)
var bad=capture;bad.kind="video";precondition(!bad.valid)
bad=capture;bad.image="javascript:bad";precondition(!bad.valid)
let old=Data("{\"id\":\"00000000-0000-0000-0000-000000000001\",\"url\":\"https://example.org\",\"title\":\"网页\",\"summary\":\"\",\"author\":\"\"}".utf8)
precondition(try! JSONDecoder().decode(BrowserCapture.self,from:old).valid)
let favorites=MainActor.assumeIsolated {FavoriteStore(file:directory.appendingPathComponent("favorites.json"))}
let images=MainActor.assumeIsolated {AestheticStore(directory:directory.appendingPathComponent("images"))}
let conversion=ConversionStore()
let hub=ConversionStore()
hub.add([directory.appendingPathComponent("file.txt")])
precondition(hub.jobs.isEmpty && !hub.feedback.isEmpty)
precondition(ConversionTool.pdf.targets(directory.appendingPathComponent("a.txt"),kind:.text)==[.pdf])
precondition(ConversionTool.images.targets(directory.appendingPathComponent("a.pdf"),kind:.pdf).isEmpty)
precondition(ConversionTool.archive.targets(directory.appendingPathComponent("a.bin"),kind:nil)==[.zip])
conversion.tool = .formats
let raw=directory.appendingPathComponent("原文.txt")
try "文件保持原样".write(to:raw,atomically:true,encoding:.utf8)
MainActor.assumeIsolated {
    _ = favorites.add("https://example.org",fetch:false)
    precondition(images.items.isEmpty && favorites.items.count==1)
    let id=images.add(url:URL(string:capture.url)!,image:URL(string:capture.image!)!,title:capture.title)!
    precondition(images.items.count==1 && favorites.items.count==1)
    images.remove(id)
    precondition(images.items.isEmpty && favorites.items.count==1)
    images.add(url:URL(string:capture.url)!,image:URL(string:capture.image!)!)
    images.clear()
    precondition(AestheticStore(directory:directory.appendingPathComponent("images")).items.isEmpty)
    favorites.clear();precondition(favorites.items.isEmpty)
    conversion.directory=directory.appendingPathComponent("output")
    conversion.add([raw]);conversion.start();conversion.clear()
    precondition(conversion.jobs.isEmpty)
    conversion.add([raw]);conversion.jobs[0].status = .queued
    conversion.remove(conversion.jobs[0].id);precondition(conversion.jobs.isEmpty)
}
let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:20,pixelsHigh:10,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
let png=bitmap.representation(using:.png,properties:[:])!
precondition(try! ImageCollection.validated(png)==UTType.png)
do {_ = try ImageCollection.validated(Data("invalid image".utf8));preconditionFailure("Invalid image accepted")} catch {}
let localImage=directory.appendingPathComponent("透明素材.png")
try png.write(to:localImage)
var exported:NSItemProvider!
MainActor.assumeIsolated {
    images.importFile(localImage)
    let item=images.items[0]
    precondition(try! Data(contentsOf:images.localURL(item)!)==png,"Original image bytes changed")
    let imagesFile=directory.appendingPathComponent("images/aesthetics.json")
    let originalIndex=try! Data(contentsOf:imagesFile)
    let first=images.createGroup("  视觉参考  ")!
    let second=images.createGroup("动效参考")!
    images.moveImages(Set([item.id,UUID()]),to:first)
    images.renameGroup(first,name:"界面参考")
    images.moveGroup(second,by:-1)
    let grouped=AestheticStore(directory:directory.appendingPathComponent("images"))
    precondition(grouped.grouping.groups.map(\.name)==["动效参考","界面参考"])
    precondition(grouped.grouping.group(for:item.id)==first && grouped.grouping.assignments.count==1)
    images.dissolveGroup(first)
    precondition(images.grouping.group(for:item.id)==nil && images.items.count==1)
    precondition(try! Data(contentsOf:imagesFile)==originalIndex,"Grouping changed the image index")
    precondition(try! Data(contentsOf:images.localURL(item)!)==png,"Grouping changed or deleted original image bytes")
    images.importFile(localImage)
    let ids=Set(images.items.map(\.id))
    images.moveImages(ids,to:second)
    precondition(images.grouping.assignments.count==2,"Multi-selection did not move every image")
    let removed=images.items[0],remaining=images.items[1]
    let removedFile=images.localURL(removed)!
    images.remove(removed.id)
    precondition(images.items.map(\.id)==[remaining.id],"Single deletion removed another image")
    precondition(!FileManager.default.fileExists(atPath:removedFile.path),"Deleted collection copy survived")
    precondition(try! Data(contentsOf:images.localURL(remaining)!)==png,"Single deletion changed another image")
    precondition(try! Data(contentsOf:localImage)==png,"Single deletion deleted the original source file")
    precondition(images.grouping.assignments.count==1,"Deleting an image left its grouping behind")
    let brokenDirectory=directory.appendingPathComponent("broken-groups")
    try! FileManager.default.createDirectory(at:brokenDirectory,withIntermediateDirectories:true)
    let brokenFile=brokenDirectory.appendingPathComponent("groups.json")
    let brokenData=Data("invalid grouping".utf8)
    try! brokenData.write(to:brokenFile)
    let broken=AestheticStore(directory:brokenDirectory)
    precondition(broken.createGroup("测试")==nil && broken.grouping.groups.isEmpty)
    precondition(try! Data(contentsOf:brokenFile)==brokenData,"Malformed grouping was overwritten")
    let unwritableDirectory=directory.appendingPathComponent("failed-group-write")
    try! FileManager.default.createDirectory(at:unwritableDirectory.appendingPathComponent("groups.json"),withIntermediateDirectories:true)
    let failedGroups=AestheticStore(directory:unwritableDirectory)
    precondition(failedGroups.createGroup("测试")==nil && failedGroups.grouping.groups.isEmpty,"Failed grouping write was published as saved")
    let reloaded=AestheticStore(directory:directory.appendingPathComponent("images"))
    precondition(reloaded.items.count==1 && reloaded.localURL(reloaded.items[0]) != nil)
    exported=images.dragProvider(item)
    precondition(exported.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier))
    precondition(exported.hasItemConformingToTypeIdentifier(UTType.png.identifier))
    images.clear()
    images.importFile(raw)
    precondition(images.items.isEmpty && !images.feedback.isEmpty)
}
let responses=DispatchGroup()
for type in [UTType.fileURL.identifier,UTType.png.identifier] {
    responses.enter()
    exported.loadDataRepresentation(forTypeIdentifier:type) {data,error in
        precondition(error==nil)
        if type==UTType.png.identifier {precondition(data==png)}
        else {
            let url=URL(dataRepresentation:data!,relativeTo:nil)!
            precondition(url.lastPathComponent=="透明素材.png" && (try! Data(contentsOf:url))==png,"Deleting collection invalidated exported image")
        }
        responses.leave()
    }
}
responses.enter()
exported.loadFileRepresentation(forTypeIdentifier:UTType.png.identifier) {url,error in
    precondition(error==nil && url != nil && (try! Data(contentsOf:url!))==png)
    responses.leave()
}
while responses.wait(timeout:.now()) != .success {RunLoop.main.run(until:Date().addingTimeInterval(0.02))}
precondition(DropRouting.destination(.aesthetics,file:true)==PanelSection.aesthetics)
precondition(DropRouting.destination(.conversion,file:true)==PanelSection.conversion)
precondition(DropRouting.destination(.notifications,file:true)==PanelSection.shelf)
precondition(DropRouting.destination(.notifications,file:false,image:true)==PanelSection.aesthetics)
precondition(ImageCollection.isImageURL(URL(string:"https://i.pinimg.com/originals/key")!))
precondition(ImageCollection.isImageURL(URL(string:"https://gd-hbimg.huaban.com/image-key")!))
precondition(ImageCollection.isImagePage(URL(string:"https://www.pinterest.com/pin/123/")!))
precondition(!ImageCollection.isImagePage(URL(string:"https://pinterest.com.example.org/pin/123/")!))
let dragHTML="<a href='https://www.pinterest.com/pin/123/'><img data-src='https://example.org/old.jpg' src='https://i.pinimg.com/pin.jpg?x=1&amp;y=2'></a>"
precondition(ImageCollection.droppedImage(dragHTML)?.absoluteString=="https://i.pinimg.com/pin.jpg?x=1&y=2")
precondition(ImageCollection.droppedImage("<img src='javascript:bad'>")==nil)
let pinterest="<script type='application/json'>{\"props\":{\"pins\":{\"456\":{\"images\":{\"orig\":{\"url\":\"https://i.pinimg.com/related.jpg\"}}},\"123\":{\"images\":{\"orig\":{\"url\":\"https://i.pinimg.com/requested.jpg\"}}}}}}</script>"
precondition(ImageCollection.pinImage(pinterest,url:URL(string:"https://www.pinterest.com/pin/123/")!)?.lastPathComponent=="requested.jpg")
precondition(ImageCollection.pinImage(pinterest,url:URL(string:"https://www.pinterest.com/pin/999/")!)==nil)
let huaban="<script>window.__INITIAL_STATE__={\"pin\":{\"pin_id\":123,\"file\":{\"key\":\"actual_image-key\"}},\"user\":{\"avatar\":\"https://example.org/avatar.jpg\"}};</script>"
precondition(ImageCollection.pinImage(huaban,url:URL(string:"https://huaban.com/pins/123/")!)?.absoluteString=="https://gd-hbimg.huaban.com/actual_image-key")
MainActor.assumeIsolated {
    images.importFile(localImage)
    let local=images.localURL(images.items[0])!
    precondition(ImageCollection.thumbnail(local) === ImageCollection.thumbnail(local),"Repeated tab visits decoded the image again")
    let before=favorites.items.count
    images.add("https://www.pinterest.com/pin/123/")
    precondition(favorites.items.count==before,"Image links leaked into web favorites")
    images.clear()
}
precondition(!MeetingActivity.confirmsCall("Zoom"))
precondition(!MeetingActivity.confirmsCall("加入会议"))
precondition(MeetingActivity.confirmsCall("Leave meeting"))
precondition(MeetingActivity.microphoneState("Unmute")==false && MeetingActivity.cameraState("Stop video")==true)
precondition(MusicActivity(bundle:"test",title:"",artist:"",position:120,duration:60,playing:false).fraction==1)
precondition(MusicActivity.seconds(61)=="1:01")
let reports=directory.appendingPathComponent("reports")
try FileManager.default.createDirectory(at:reports,withIntermediateDirectories:true)
for client in ["trae","codex"] {
    let file=reports.appendingPathComponent(client+"--00000000-0000-0000-0000-000000000001.task")
    try (client+"项目\n2\n实现\n验证\n").write(to:file,atomically:true,encoding:.utf8)
}
try "wrong".write(to:reports.appendingPathComponent("codex--bad.task"),atomically:true,encoding:.utf8)
precondition(TaskReports.read(reports).count==2)
precondition(Set(TaskReports.read(reports).map(\.client))==Set(["TRAE","Codex"]))
let task=TaskReports.read(reports)[0]
var received=[ReportedTask]()
let scanner=TaskReports(directory:reports) {pending,_ in received=pending}
scanner.scan();scanner.dismiss(task)
RunLoop.main.run(until:Date().addingTimeInterval(0.6))
precondition(!received.contains{$0.id==task.id},"Dismissed in-flight report resurrected")
try FileManager.default.setAttributes([.modificationDate:task.revision.addingTimeInterval(1)],ofItemAtPath:task.file.path)
scanner.scan();RunLoop.main.run(until:Date().addingTimeInterval(0.3))
precondition(received.contains{$0.id==task.id},"New revision suppressed")
MainActor.assumeIsolated {precondition(images.items.isEmpty && conversion.jobs.isEmpty)}
let preserved=try String(contentsOf:raw,encoding:.utf8)
precondition(preserved=="文件保持原样")
print("Original/alpha preservation, persistent image import, file/data drag export after deletion, drop routing, real-state predicates, task revision races and conversion cancellation passed")
''')
    swift=directory/'main.swift';swift.write_text('\n'.join(parts))
    executable=directory/'check'
    subprocess.run(['swiftc','-module-cache-path','/tmp/flowModules','-O',str(swift),str(root/'ConversionEngine.swift'),str(root/'CompressionEngine.swift'),'-o',str(executable)],check=True)
    subprocess.run([str(executable),str(directory)],check=True)
