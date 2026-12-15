from pathlib import Path
import subprocess, tempfile, json

root = Path(__file__).resolve().parent.parent
main = (root / 'main.swift').read_text()
# Compare the original synchronous image view with the current view in the same runtime.
with tempfile.TemporaryDirectory(prefix='flowcloud-tab-performance-') as temporary:
    directory = Path(temporary)
    fixtures = directory / 'fixtures'
    fixtures.mkdir()
    results = {}
    for version in ['before', 'after']:
        source = 'import SwiftUI\nimport ImageIO\n'
        source += main[main.index('enum Destination:'):main.index('final class Monitor:')]
        source += main[main.index('struct QuietButton:'):main.index('struct NotchSlide:')]
        source += '''
let fixtureDirectory=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let favoriteStore=MainActor.assumeIsolated {FavoriteStore(file:fixtureDirectory.appendingPathComponent("favorites.json"))}
'''
        source += (root / 'Favorites.swift').read_text().split('struct FavoritesView:')[0]
        if version == 'before':
            aesthetic = subprocess.check_output(['git', 'show', 'HEAD:FlowCloud/Aesthetics.swift'], cwd=root, text=True)
            tabs = subprocess.check_output(['git', 'show', 'HEAD:FlowCloud/FluidTabs.swift'], cwd=root, text=True)
        else:
            aesthetic = (root / 'Aesthetics.swift').read_text()
            tabs = (root / 'FluidTabs.swift').read_text()
        aesthetic = aesthetic.replace('AestheticStore()}', 'AestheticStore(directory:fixtureDirectory.appendingPathComponent("images"))}')
        source += aesthetic + tabs
        source += r'''
final class TabState:ObservableObject {@Published var selection:PanelSection = .shelf}
struct TabSample:View {
    @ObservedObject var state:TabState
    let owner:NSWindow
    var body:some View {
        VStack(spacing:16) {
            FluidTabs(selection:$state.selection)
            if state.selection == .aesthetics {
                AestheticsView(store:aestheticStore,owner:owner,requestKeyboard:{},interacting:.constant(false))
            } else {Color.clear.frame(height:250)}
        }.padding(24).frame(width:448)
    }
}
let state=TabState()
let window=NSWindow(contentRect:NSRect(x:0,y:0,width:448,height:500),styleMask:.borderless,backing:.buffered,defer:false)
let host=NSHostingView(rootView:TabSample(state:state,owner:window))
window.contentView=host;host.frame=window.contentRect(forFrameRect:window.frame)
MainActor.assumeIsolated {
    aestheticStore.clear()
    let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:3000,pixelsHigh:2000,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let context=NSGraphicsContext(bitmapImageRep:bitmap)!
    NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=context
    NSGradient(starting:NSColor.systemTeal,ending:NSColor.systemOrange)!.draw(in:NSRect(x:0,y:0,width:3000,height:2000),angle:45)
    NSGraphicsContext.restoreGraphicsState()
    let data=bitmap.representation(using:.png,properties:[:])!
    for i in 0..<4 {aestheticStore.importImage(data,title:"素材 \(i)")}
}
func draw() {
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until:Date().addingTimeInterval(0.002))
    host.layoutSubtreeIfNeeded()
    if let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds) {host.cacheDisplay(in:host.bounds,to:bitmap)}
}
var samples=[Double]()
for i in 0..<35 {
    state.selection = .shelf;draw()
    let start=ProcessInfo.processInfo.systemUptime
    if CommandLine.arguments[2]=="before" {
        withAnimation(.spring(response:0.42,dampingFraction:0.62)) {state.selection = .aesthetics}
    } else {state.selection = .aesthetics}
    draw()
    let elapsed=(ProcessInfo.processInfo.systemUptime-start)*1000
    if i>=5 {samples.append(elapsed)}
    RunLoop.main.run(until:Date().addingTimeInterval(0.025))
}
samples.sort()
let record:[String:Any] = ["median_ms":samples[samples.count/2],"p95_ms":samples[Int(Double(samples.count-1)*0.95)],"maximum_ms":samples.last!,"switches":samples.count,"images":4,"image_pixels":"3000x2000"]
print(String(data:try! JSONSerialization.data(withJSONObject:record,options:.sortedKeys),encoding:.utf8)!)
'''
        swift = directory / 'main.swift'
        swift.write_text(source)
        executable = directory / version
        files = ['BrowserCapture.swift', 'DropWell.swift', 'PanelTheme.swift', 'ThinScrollBar.swift']
        subprocess.run(['swiftc', '-module-cache-path', '/tmp/flowModules', '-O', str(swift), *[str(root / name) for name in files], '-o', str(executable)], check=True)
        completed = subprocess.run([str(executable), str(fixtures), version], check=True, capture_output=True, text=True)
        results[version] = json.loads(completed.stdout.strip().splitlines()[-1])
    print(json.dumps(results, ensure_ascii=False, indent=2))
