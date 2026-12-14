from pathlib import Path
import subprocess, tempfile

root=Path(__file__).resolve().parent.parent
with tempfile.TemporaryDirectory(prefix='flowcloud-ui-') as temporary:
    directory=Path(temporary)
    source=(root/'main.swift').read_text().split('let status = NSStatusBar.system.statusItem')[0]
    source=source.replace('let instanceFD=prepareLaunch()','let instanceFD:Int32 = -1')
    source=source.replace('let store=FavoriteStore()','let store=FavoriteStore(file:fixtureDirectory.appendingPathComponent("favorites.json"))')
    source=source.replace('let browserInbox = BrowserInbox {','let browserInbox = BrowserInbox(directory:fixtureDirectory.appendingPathComponent("inbox")) {')
    source=source.replace('NSApp.activate(ignoringOtherApps:true);flowPanel.makeKeyAndOrderFront(nil)','')
    source='let fixtureDirectory=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)\n'+source
    source+=r'''
func positionPanel() {}
model.expanded=true;model.linked=false;model.gap=180;model.noticeHealth="辅助功能待授权"
let output=URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
struct Snapshot: View {
    var section: PanelSection
    var light: Bool
    var body: some View {
        VStack(spacing:8) {
            Wing(m:model).frame(width:model.triggerWidth,height:32)
            Cloud(m:model).content.frame(width:model.contentWidth).fixedSize(horizontal:false,vertical:true)
                .modifier(LiquidSurface(neckWidth:model.neckWidth)).foregroundStyle(.primary).environment(\.colorScheme,light ? .light:.dark)
        }.padding(.horizontal,24).padding(.bottom,24).frame(width:520,alignment:.top).background(light ? Color(white:0.88):Color(white:0.12))
    }
}
for (name,section,light) in [("转换-暗",PanelSection.conversion,false),("转换-亮",.conversion,true),("审美-暗",.aesthetics,false),("审美-亮",.aesthetics,true),("通知-暗",.notifications,false),("最小宽度-暗",.conversion,false),("拖入-暗",.conversion,false),("审美有图-暗",.aesthetics,false),("转换有文件-暗",.conversion,false),("任务步骤-暗",.notifications,false),("通知设备-亮",.notifications,true),("通知设备-暗",.notifications,false)] {
    model.preferredWidth=name.hasPrefix("最小宽度") ? 340:nil
    model.paused=nil
    model.reportedTasks=[]
    deviceWatcher.connected=[]
    if name.hasPrefix("最小宽度") {model.paused=1500}
    UserDefaults.standard.set(light,forKey:"lightAppearance")
    model.section=section
    model.dragTarget=name.hasPrefix("拖入")
    if name.hasPrefix("审美有图") {
        let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:180,pixelsHigh:120,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        for y in 0..<120 {for x in 0..<180 {bitmap.setColor(NSColor(calibratedRed:Double(x)/180,green:0.65,blue:Double(y)/120,alpha:1),atX:x,y:y)}}
        MainActor.assumeIsolated {aestheticStore.importImage(bitmap.representation(using:.png,properties:[:])!,title:"透明色彩素材")}
    }
    if name.hasPrefix("转换有文件") {
        let file=fixtureDirectory.appendingPathComponent("方案说明.txt")
        try "设计说明".write(to:file,atomically:true,encoding:.utf8)
        conversionStore.add([file])
    }
    if name.hasPrefix("任务步骤") {
        model.reportedTasks=[ReportedTask(id:"preview",client:"TRAE",plan:StagePlan("FlowCloud 体验优化\n2\n界面与层级\n验证拖入和拖出\n构建与同步\n")!,file:fixtureDirectory.appendingPathComponent("preview.task"))]
    }
    if name.hasPrefix("通知设备") {deviceWatcher.connected=[ConnectedDevice(id:"fixture-mouse",name:"LOGI M240 B",symbol:"computermouse.fill")]}
    let host=NSHostingView(rootView:Snapshot(section:section,light:light))
    host.frame=NSRect(x:0,y:0,width:520,height:420)
    let window=NSWindow(contentRect:host.frame,styleMask:.borderless,backing:.buffered,defer:false)
    window.appearance=NSAppearance(named:light ? .aqua:.darkAqua)
    window.contentView=host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until:Date().addingTimeInterval(0.7))
    host.layoutSubtreeIfNeeded()
    let fitting=host.fittingSize
    host.frame=NSRect(x:0,y:0,width:520,height:fitting.height)
    host.layoutSubtreeIfNeeded()
    guard let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds) else {fatalError("Snapshot unavailable")}
    host.cacheDisplay(in:host.bounds,to:bitmap)
    try bitmap.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("FlowCloud-"+name+".png"))
    print(name+": "+String(format:"%.0f × %.0f pt",fitting.width,fitting.height))
    precondition(fitting.width<=521 && fitting.height<520,"Panel exceeds canvas")
}
UserDefaults.standard.removeObject(forKey:"lightAppearance")
'''
    swift=directory/'main.swift';swift.write_text(source)
    files=['ConversionEngine.swift','Conversion.swift','Favorites.swift','Aesthetics.swift','DropWell.swift','LiveActivities.swift','PanelTheme.swift','TaskReports.swift','BrowserCapture.swift','BrowserInbox.swift','LiquidSurface.swift','DeviceConnections.swift','DevicePresentation.swift','ActivityGlyph.swift','ThinScrollBar.swift','FluidTabs.swift','HoverContext.swift']
    # All collection data and background callbacks stay in this temporary fixture.
    aesthetic=directory/'Aesthetics.swift'
    aesthetic.write_text((root/'Aesthetics.swift').read_text().replace('AestheticStore()}','AestheticStore(directory:fixtureDirectory.appendingPathComponent("images"))}'))
    files.remove('Aesthetics.swift')
    devices=directory/'DeviceConnections.swift'
    devices.write_text((root/'DeviceConnections.swift').read_text().replace('@Published private(set) var connected:', '@Published var connected:').replace('@State private var arrived = false','@State private var arrived = true'))
    files.remove('DeviceConnections.swift')
    frozen=[]
    for name in files:
        file=directory/name
        file.write_bytes((root/name).read_bytes())
        frozen.append(str(file))
    executable=directory/'render'
    subprocess.run(['swiftc','-module-cache-path','/tmp/flowModules','-Onone',str(swift),str(aesthetic),str(devices),*frozen,'-o',str(executable)],check=True)
    subprocess.run([str(executable),str(directory),str(root.parent)],check=True)
