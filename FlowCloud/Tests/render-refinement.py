"""Render the real panel with isolated data; compare the previous and current UI."""
from pathlib import Path
import json, os, subprocess, tempfile

root = Path(__file__).resolve().parent.parent
previous = Path('/tmp/flowcloud-before-refinement')
output = Path(os.environ.get('FLOWCLOUD_OUTPUT', '/tmp/flowcloud-refinement-preview'))
output.mkdir(parents=True, exist_ok=True)
files = ['ScreenRecorder.swift', 'ConversionEngine.swift', 'CompressionEngine.swift', 'Conversion.swift', 'DownloadShelf.swift',
         'ClientTasks.swift', 'Favorites.swift', 'Aesthetics.swift', 'DropWell.swift', 'LiveActivities.swift',
         'PanelTheme.swift', 'TaskReports.swift', 'BrowserCapture.swift', 'BrowserInbox.swift', 'LiquidSurface.swift',
         'DeviceConnections.swift', 'DevicePresentation.swift', 'ActivityGlyph.swift', 'ThinScrollBar.swift',
         'FluidTabs.swift', 'HoverContext.swift']
results = {}
for version in ['before', 'after']:
    with tempfile.TemporaryDirectory(prefix='flowcloud-refinement-render-') as temporary:
        directory = Path(temporary)
        def read(name):
            return ((previous / name) if version == 'before' and (previous / name).exists() else root / name).read_text()
        source = read('main.swift').split('let status = NSStatusBar.system.statusItem')[0]
        source = source.replace('let instanceFD=prepareLaunch()', 'let instanceFD:Int32 = -1')
        source = source.replace('Monitor(historyURL:folder.appendingPathComponent("notification-history.json"))', 'Monitor(historyURL:fixtureDirectory.appendingPathComponent("history.json"))')
        source = source.replace('stateURL:folder.appendingPathComponent("download-shelf.json"),desktop:FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")', 'stateURL:fixtureDirectory.appendingPathComponent("shelf.json"),desktop:fixtureDirectory.appendingPathComponent("Desktop")')
        source = source.replace('let store=FavoriteStore()', 'let store=FavoriteStore(file:fixtureDirectory.appendingPathComponent("favorites.json"))')
        source = source.replace('let browserInbox = BrowserInbox {', 'let browserInbox = BrowserInbox(directory:fixtureDirectory.appendingPathComponent("inbox")) {')
        source = source.replace('NSApp.activate(ignoringOtherApps:true);flowPanel.makeKeyAndOrderFront(nil)', '')
        source = 'let fixtureDirectory=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)\n' + source
        source = '''import SwiftUI
final class MotionSample:ObservableObject {
    @Published var progress:CGFloat=0
    var enabled=false
    var date=Date()
}
let motionSample=MotionSample()
''' + source
        if version == 'after':
            source = source.replace('struct Cloud:View {', 'struct Cloud:View {\n    @ObservedObject private var sample=motionSample')
            replacements = {
                'progress:reduce || m.expanded ? 1:0': 'progress:sample.enabled ? sample.progress:(reduce || m.expanded ? 1:0)',
                '.opacity(m.expanded ? 1:0)': '.opacity(sample.enabled ? min(1,max(0,sample.progress)):(m.expanded ? 1:0))',
                'let width=m.expanded ? m.contentWidth:(showing ? m.previewWidth:m.triggerWidth)': 'let width=sample.enabled ? m.triggerWidth+(m.contentWidth-m.triggerWidth)*sample.progress:(m.expanded ? m.contentWidth:(showing ? m.previewWidth:m.triggerWidth))',
                'let height=m.expanded ? expandedHeight:(showingDevice ? DevicePresentation.height:(m.banner ? 44:m.bar))': 'let height=sample.enabled ? m.bar+(expandedHeight-m.bar)*sample.progress:(m.expanded ? expandedHeight:(showingDevice ? DevicePresentation.height:(m.banner ? 44:m.bar)))',
                'progress:reduce ? 1:(showing ? 1:0)': 'progress:sample.enabled ? sample.progress:(reduce ? 1:(showing ? 1:0))',
            }
            for old, new in replacements.items():
                assert old in source, old
                source = source.replace(old, new)
        source += r'''
func positionPanel() {}
let output=URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
model.gap=180;model.bar=32;model.linked=true;model.trusted=true
model.messages=[];model.feedback=nil;model.banner=false
model.automaticTasks=[
    AutomaticTask(id:"a",bundleIdentifier:"cn.trae.app",client:"TRAE",title:"示例 · 完善任务进度展示",status:.active,steps:[AutomaticTaskStep(title:"整理信息层级",status:.completed),AutomaticTaskStep(title:"验证通知和动效",status:.active),AutomaticTaskStep(title:"构建与自检",status:.waiting)],destination:.application("cn.trae.app")),
    AutomaticTask(id:"b",bundleIdentifier:"cn.trae.app",client:"TRAE",title:"示例 · 处理图片拖放",status:.active,destination:.application("cn.trae.app")),
    AutomaticTask(id:"c",bundleIdentifier:"com.openai.codex",client:"Codex",title:"示例 · 优化切换性能",status:.active,steps:[AutomaticTaskStep(title:"缩略图缓存",status:.completed),AutomaticTaskStep(title:"检查切换延迟",status:.active)],destination:.application("com.openai.codex")),
    AutomaticTask(id:"d",bundleIdentifier:"com.google.Chrome",client:"Chrome",title:"示例 · 检查连续采集",status:.active,steps:[AutomaticTaskStep(title:"匹配图片",status:.completed),AutomaticTaskStep(title:"检查保存回执",status:.active)],destination:.application("com.google.Chrome"))]
struct Scene:View {
    @ObservedObject var m=model
    var body:some View {
        VStack(spacing:0) {
            Wing(m:m).frame(width:m.triggerWidth,height:m.bar)
            Cloud(m:m).padding(.top,-10)
        }.frame(width:m.windowWidth,height:580,alignment:.top).background(Color(white:0.15)).clipped()
    }
}
let host=NSHostingView(rootView:Scene())
host.frame=NSRect(x:0,y:0,width:model.windowWidth,height:580)
let window=NSWindow(contentRect:host.frame,styleMask:.borderless,backing:.buffered,defer:false)
window.appearance=NSAppearance(named:.darkAqua);window.contentView=host
func draw()->NSBitmapImageRep {
    host.layoutSubtreeIfNeeded()
    let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds)!
    host.cacheDisplay(in:host.bounds,to:bitmap)
    return bitmap
}
func wait(_ seconds:Double) {RunLoop.main.run(until:Date().addingTimeInterval(seconds))}
func toggle(_ expanded:Bool) {withAnimation(.spring(response:0.52,dampingFraction:0.64,blendDuration:0.08)) {model.expanded=expanded}}
func updateView() {host.layoutSubtreeIfNeeded();host.displayIfNeeded();CATransaction.flush()}
wait(0.3)
var samples=[Double]()
for index in 0..<26 {
    toggle(false);wait(0.02);updateView()
    let started=ProcessInfo.processInfo.systemUptime
    toggle(true);wait(0.005);updateView()
    if index>=6 {samples.append((ProcessInfo.processInfo.systemUptime-started)*1000)}
}
samples.sort()
// Bitmap export forces CPU rasterization; the app does not use it to expand.
var record:[String:Any]=["median_ms":samples[samples.count/2],"p95_ms":samples[Int(Double(samples.count-1)*0.95)],"maximum_ms":samples.last!,"reversals":samples.count,"measurement":"main-thread update, layout and display; bitmap export excluded"]
toggle(true);wait(0.8)
let snapshotStart=ProcessInfo.processInfo.systemUptime
try draw().representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("panel.png"))
record["bitmap_export_ms"]=(ProcessInfo.processInfo.systemUptime-snapshotStart)*1000
if CommandLine.arguments[3]=="after" {
    // Explicit spring samples avoid skipping frames during slow bitmap export.
    // The production components and paths are rendered at each sampled phase.
    motionSample.enabled=true
    model.expanded=true
    motionSample.progress=0
    wait(0.03)
    let frames=output.appendingPathComponent("frames",isDirectory:true)
    try FileManager.default.createDirectory(at:frames,withIntermediateDirectories:true)
    let start=Date()
    let omega=2*Double.pi/0.52,dt=0.005
    var position=0.0,velocity=0.0,target=0.0
    for index in 0..<90 {
        if index==7 || index==38 {target=1}
        if index==32 || index==76 {target=0}
        for _ in 0..<10 {
            velocity+=(omega*omega*(target-position)-2*0.64*omega*velocity)*dt
            position+=velocity*dt
        }
        motionSample.date=start.addingTimeInterval(Double(index)/20)
        withTransaction(Transaction(animation:nil)) {motionSample.progress=CGFloat(position)}
        wait(0.002)
        if index==54 {
            model.automaticTasks[0].steps[1]=AutomaticTaskStep(title:"验证通知和动效",status:.completed)
            model.automaticTasks[0].steps[2]=AutomaticTaskStep(title:"构建与自检",status:.active)
        }
        try draw().representation(using:.png,properties:[:])!.write(to:frames.appendingPathComponent(String(format:"%03d.png",index)))
    }
    record["preview"]="native SwiftUI components with sampled spring phases; not a screen recording"
}
print(String(data:try! JSONSerialization.data(withJSONObject:record,options:.sortedKeys),encoding:.utf8)!)
'''
        swift = directory / 'main.swift'
        swift.write_text(source)
        frozen = []
        for name in files:
            content = read(name)
            if name == 'ActivityGlyph.swift' and version == 'after':
                content = content.replace('timeline.date.timeIntervalSinceReferenceDate', '(motionSample.enabled ? motionSample.date.timeIntervalSinceReferenceDate:timeline.date.timeIntervalSinceReferenceDate)')
                for view in ['TaskIconStack', 'ActivityGlyph', 'ActivityTrack', 'ActivityOrbit']:
                    for declaration in [f'struct {view}:View {{', f'struct {view}: View {{']:
                        content = content.replace(declaration, declaration + '\n    @ObservedObject private var sample=motionSample')
            if name == 'Aesthetics.swift':
                content = content.replace('AestheticStore()}', 'AestheticStore(directory:fixtureDirectory.appendingPathComponent("images"))}')
            target = directory / name
            target.write_text(content)
            frozen.append(str(target))
        executable = directory / 'render'
        subprocess.run(['swiftc', '-module-cache-path', '/tmp/flowModules', '-O', str(swift), *frozen, '-o', str(executable)], check=True)
        destination = output / version
        destination.mkdir(exist_ok=True)
        run = subprocess.run([str(executable), str(directory), str(destination), version], check=True, capture_output=True, text=True)
        results[version] = json.loads(run.stdout.strip().splitlines()[-1])
(output / 'performance.json').write_text(json.dumps(results, ensure_ascii=False, indent=2))
print(json.dumps(results, ensure_ascii=False, indent=2))
