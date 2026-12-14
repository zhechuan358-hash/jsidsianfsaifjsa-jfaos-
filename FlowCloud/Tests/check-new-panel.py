from pathlib import Path
import subprocess, tempfile

root=Path(__file__).resolve().parent.parent
with tempfile.TemporaryDirectory(prefix='flowcloud-new-panel-') as temporary:
    directory=Path(temporary)
    main=(root/'main.swift').read_text()
    source=main[main.index('enum Destination:'):main.index('final class Monitor:')]
    parts=['import SwiftUI\n', source]
    for name, end in [('BrowserCapture.swift',None),('Favorites.swift','struct FavoritesView:'),('Aesthetics.swift','let aestheticStore='),('Conversion.swift','let conversionStore='),('TaskReports.swift',None)]:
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
let jpeg=try ImageCollection.jpeg(png)
precondition(CGImageSourceCreateWithData(jpeg as CFData,nil) != nil)
do {_ = try ImageCollection.jpeg(Data("invalid image".utf8));preconditionFailure("Invalid image accepted")} catch {}
let reports=directory.appendingPathComponent("reports")
try FileManager.default.createDirectory(at:reports,withIntermediateDirectories:true)
for client in ["trae","codex"] {
    let file=reports.appendingPathComponent(client+"--00000000-0000-0000-0000-000000000001.task")
    try (client+"项目\n2\n实现\n验证\n").write(to:file,atomically:true,encoding:.utf8)
}
try "wrong".write(to:reports.appendingPathComponent("codex--bad.task"),atomically:true,encoding:.utf8)
precondition(TaskReports.read(reports).count==2)
precondition(Set(TaskReports.read(reports).map(\.client))==Set(["TRAE","Codex"]))
RunLoop.main.run(until:Date().addingTimeInterval(0.6))
MainActor.assumeIsolated {precondition(images.items.isEmpty && conversion.jobs.isEmpty)}
let preserved=try String(contentsOf:raw,encoding:.utf8)
precondition(preserved=="文件保持原样")
print("Image validation, isolated collections, persisted clear, cancellation, no resurrection and parallel client reports passed")
''')
    swift=directory/'main.swift';swift.write_text('\n'.join(parts))
    executable=directory/'check'
    subprocess.run(['swiftc','-module-cache-path','/tmp/flowModules','-O',str(swift),str(root/'ConversionEngine.swift'),'-o',str(executable)],check=True)
    subprocess.run([str(executable),str(directory)],check=True)
