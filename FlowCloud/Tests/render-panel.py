from pathlib import Path
import subprocess, tempfile, sys

root=Path(__file__).resolve().parent.parent
with tempfile.TemporaryDirectory(prefix='flowcloud-ui-') as temporary:
    directory=Path(temporary)
    source=(root/'main.swift').read_text().split('let status = NSStatusBar.system.statusItem')[0]
    source=source.replace('let instanceFD=prepareLaunch()','let instanceFD:Int32 = -1')
    source=source.replace('Monitor(historyURL:folder.appendingPathComponent("notification-history.json"))','Monitor(historyURL:fixtureDirectory.appendingPathComponent("history.json"))')
    source=source.replace('stateURL:folder.appendingPathComponent("download-shelf.json"),desktop:FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")','stateURL:fixtureDirectory.appendingPathComponent("shelf.json"),desktop:fixtureDirectory.appendingPathComponent("Desktop")')
    source=source.replace('let store=FavoriteStore()','let store=FavoriteStore(file:fixtureDirectory.appendingPathComponent("favorites.json"))')
    source=source.replace('let browserInbox = BrowserInbox {','let browserInbox = BrowserInbox(directory:fixtureDirectory.appendingPathComponent("inbox")) {')
    source=source.replace('NSApp.activate(ignoringOtherApps:true);flowPanel.makeKeyAndOrderFront(nil)','')
    source='let fixtureDirectory=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)\n'+source
    source+=r'''
func positionPanel() {}
model.expanded=true;model.linked=true;model.trusted=true;model.gap=180;model.noticeHealth="已连接"
let output=URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
struct Snapshot: View {
    @ObservedObject var m=model
    var section: PanelSection
    var light: Bool
    var body: some View {
        VStack(spacing:8) {
            Wing(m:m).frame(width:m.triggerWidth,height:32)
            Cloud(m:m).content.frame(width:m.contentWidth).fixedSize(horizontal:false,vertical:true)
                .modifier(LiquidSurface(neckWidth:m.neckWidth)).foregroundStyle(.primary).environment(\.colorScheme,light ? .light:.dark)
        }.padding(.horizontal,24).padding(.bottom,24).frame(width:520,alignment:.top).background(light ? Color(white:0.88):Color(white:0.12))
    }
}
for (name,section,light) in [("本轮层级-亮",PanelSection.notifications,true),("本轮层级-暗",.notifications,false),("本轮多任务-亮",.notifications,true),("本轮多任务-暗",.notifications,false),("本轮窄版-亮",.notifications,true),("本轮来源筛选-暗",.notifications,false),("本轮多任务动效",.notifications,false)] {
    model.preferredWidth=name.hasPrefix("本轮窄版") ? 340:nil
    model.paused=nil
    model.reportedTasks=[]
    model.automaticTasks=[];model.messages=[];model.notificationFocus=nil
    model.feedback=nil;model.automaticBaseline=false;model.automaticStates=[:]
    conversionStore.jobs=[];conversionStore.tool=nil
    deviceWatcher.connected=[]
    MainActor.assumeIsolated {aestheticStore.clear()}
    if name.hasPrefix("最小宽度") {model.paused=1500}
    UserDefaults.standard.setVolatileDomain(["lightAppearance":light],forName:UserDefaults.argumentDomain)
    model.section=section
    model.dragTarget=name.hasPrefix("拖入")
    if name.hasPrefix("图片压缩") {conversionStore.tool = .images}
    if name.hasPrefix("文件压缩") {conversionStore.tool = .archive}
    if name.hasPrefix("最近七天") {
        for (days,title) in [(0.125,"示例 · 设计文件已转为 PDF"),(1.0,"示例 · 下载已进入暂存目录"),(7.0,"示例 · 项目资料压缩完成")] {
            model.messages.append(Entry(time:Date().addingTimeInterval(-days*86400),text:title,source:Source(.detail,"checkmark.circle"),details:"界面示例，非真实通知",snapshot:nil))
        }
    }
    if name.hasPrefix("多任务") {
        model.automaticTasks=[AutomaticTask(id:"a",bundleIdentifier:"cn.trae.app",client:"TRAE",title:"示例 · 优化通知交互",status:.active,steps:[AutomaticTaskStep(title:"实现历史时间线",status:.completed),AutomaticTaskStep(title:"验证交互",status:.active)],destination:.detail),AutomaticTask(id:"b",bundleIdentifier:"com.openai.codex",client:"Codex",title:"示例 · 文件转换测试",status:.active,steps:[AutomaticTaskStep(title:"校验转换结果",status:.active)],destination:.detail)]
        model.taskHealth="界面示例 · 状态来自演示数据"
    }
    if name.hasPrefix("审美") {
        for i in 0..<4 {
            let width=i%2==0 ? 480:320,height=i%2==0 ? 320:480
            let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width,pixelsHigh:height,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
            let context=NSGraphicsContext(bitmapImageRep:bitmap)!
            NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=context
            NSColor(calibratedRed:0.92,green:0.88-Double(i)*0.08,blue:0.77,alpha:1).setFill();NSRect(x:0,y:0,width:width,height:height).fill()
            NSColor(calibratedRed:0.18,green:0.28+Double(i)*0.06,blue:0.28,alpha:1).setFill();NSBezierPath(roundedRect:NSRect(x:40,y:40,width:width-80,height:height-80),xRadius:32,yRadius:32).fill()
            NSColor(calibratedRed:0.95,green:0.52+Double(i)*0.08,blue:0.32,alpha:1).setFill();NSBezierPath(ovalIn:NSRect(x:80,y:90,width:width-160,height:width-160)).fill()
            NSGraphicsContext.restoreGraphicsState()
            MainActor.assumeIsolated {aestheticStore.importImage(bitmap.representation(using:.png,properties:[:])!,title:["示例 · 截屏2026-12-14 13.22.55 界面与视觉参考","示例 · 留白与排版","示例 · 图片构图","示例 · 材质与配色"][i])}
        }
    }
    if name.hasPrefix("任务分组") {
        model.automaticTasks=[
            AutomaticTask(id:"a",bundleIdentifier:"cn.trae.app",client:"TRAE",title:"示例 · 完善任务进度展示",status:.active,steps:[AutomaticTaskStep(title:"整理信息层级",status:.completed),AutomaticTaskStep(title:"验证进度与删除",status:.active),AutomaticTaskStep(title:"构建与自检",status:.waiting)],destination:.application("cn.trae.app")),
            AutomaticTask(id:"b",bundleIdentifier:"cn.trae.app",client:"TRAE",title:"示例 · 处理图片拖放",status:.active,destination:.application("cn.trae.app")),
            AutomaticTask(id:"c",bundleIdentifier:"com.openai.codex",client:"Codex",title:"示例 · 优化切换性能",status:.active,steps:[AutomaticTaskStep(title:"缩略图缓存",status:.completed),AutomaticTaskStep(title:"检查切换延迟",status:.active)],destination:.application("com.openai.codex"))]
    }
    if name.hasPrefix("同源通知") {
        for (app,title,seconds) in [("com.electron.lark","示例 · 设计评审会议开始",60.0),("com.electron.lark","示例 · 新文件已更新",3600.0),("com.tencent.xinWeChat","示例 · 收到一条新消息",86400.0)] {
            model.messages.append(Entry(time:Date().addingTimeInterval(-seconds),text:title,source:Source(.application(app)),details:"界面示例，非真实通知",snapshot:nil))
        }
    }
    if name.hasPrefix("转换有文件") {
        let file=fixtureDirectory.appendingPathComponent("方案说明.txt")
        try "设计说明".write(to:file,atomically:true,encoding:.utf8)
        conversionStore.add([file])
    }
    if name.hasPrefix("任务步骤") {
        model.reportedTasks=[ReportedTask(id:"preview",client:"TRAE",plan:StagePlan("FlowCloud 体验优化\n2\n界面与层级\n验证拖入和拖出\n构建与同步\n")!,file:fixtureDirectory.appendingPathComponent("preview.task"))]
    }
    if name.hasPrefix("通知设备") {deviceWatcher.connected=[ConnectedDevice(id:"fixture-mouse",name:"示例 · 蓝牙鼠标",symbol:"computermouse.fill",battery:DeviceBattery(parts:["":76]))]}
    if name.hasPrefix("本轮") {
        let tasks=[
            AutomaticTask(id:"current-a",bundleIdentifier:"cn.trae.app",client:"TRAE",title:"示例 · 完善任务进度展示",status:.active,steps:[AutomaticTaskStep(title:"整理信息层级",status:.completed),AutomaticTaskStep(title:"验证通知和动效",status:.active),AutomaticTaskStep(title:"构建与自检",status:.waiting)],destination:.application("cn.trae.app")),
            AutomaticTask(id:"current-b",bundleIdentifier:"cn.trae.app",client:"TRAE",title:"示例 · 处理图片拖放",status:.active,destination:.application("cn.trae.app")),
            AutomaticTask(id:"current-c",bundleIdentifier:"com.openai.codex",client:"Codex",title:"示例 · 优化切换性能",status:.active,steps:[AutomaticTaskStep(title:"缩略图缓存",status:.completed),AutomaticTaskStep(title:"检查切换延迟",status:.active)],destination:.application("com.openai.codex"))]
        model.receiveTasks(name.contains("多任务") ? tasks:[tasks[0],AutomaticTask(id:"archive",bundleIdentifier:"cn.trae.app",client:"TRAE",title:"示例 · 已完成任务",status:.completed,destination:.application("cn.trae.app"))])
        if !name.contains("多任务") {
            deviceWatcher.connected=[ConnectedDevice(id:"fixture-mouse",name:"示例 · 蓝牙鼠标",symbol:"computermouse.fill",battery:DeviceBattery(parts:["":76]))]
            for (app,title,seconds) in [("cn.trae.app","示例 · 任务已完成",60.0),("cn.trae.app","示例 · 步骤已更新",3600.0),("local.flowcloud","示例 · 图片压缩完成",180.0),("local.flowcloud","示例 · 已暂存 2 项",7200.0)] {
                model.messages.append(Entry(time:Date().addingTimeInterval(-seconds),text:title,source:Source(.application(app)),details:"界面示例，非真实通知",snapshot:nil))
            }
        }
        if name.contains("来源筛选") {model.notificationFocus="cn.trae.app"}
    }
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
    // Snapshot adds a 32 pt Wing, 8 pt gap and 24 pt export margin.
    // Cloud itself uses 18 pt top padding inside its 520 pt canvas.
    precondition(fitting.width<=521 && fitting.height-64+18<520,"Cloud exceeds its 520 pt canvas: \(fitting.height-64+18)")
    if name=="本轮多任务动效" {
        let frames=output.appendingPathComponent("FlowCloud-本轮动效帧",isDirectory:true)
        try FileManager.default.createDirectory(at:frames,withIntermediateDirectories:true)
        model.alert("示例 · 素材已收集",Source(.detail,"photo"),record:false)
        let started=Date()
        var advanced=false
        for index in 0..<80 {
            RunLoop.main.run(until:started.addingTimeInterval(Double(index+1)/20))
            if index>=35 && !advanced {
                var updated=model.automaticTasks
                updated[0].steps=[AutomaticTaskStep(title:"整理信息层级",status:.completed),AutomaticTaskStep(title:"验证通知和动效",status:.completed),AutomaticTaskStep(title:"构建与自检",status:.active)]
                // Keep the movie on the task view; history/queue are tested separately.
                model.automaticTasks=updated
                model.alert("示例 · 步骤推进",Source(.application("cn.trae.app"),"list.bullet"),record:false)
                advanced=true
            }
            model.expireBanner()
            host.layoutSubtreeIfNeeded()
            let frame=host.bitmapImageRepForCachingDisplay(in:host.bounds)!
            host.cacheDisplay(in:host.bounds,to:frame)
            try frame.representation(using:.png,properties:[:])!.write(to:frames.appendingPathComponent(String(format:"%03d.png",index)))
        }
        print("Captured 80 native SwiftUI frames at 20 fps")
    }
}
UserDefaults.standard.removeVolatileDomain(forName:UserDefaults.argumentDomain)
'''
    check_drag="--check-library-drag" in sys.argv
    if check_drag:
        # Keep the real panel and its event handling, but never order it on screen.
        source=source[:source.index('struct Snapshot: View')] + r"""
model.section = .aesthetics
let host=PanelHostingView(rootView:Cloud(m:model))
host.sizingOptions=[]
flowPanel.setContentSize(NSSize(width:650,height:520))
flowPanel.contentView=host
MainActor.assumeIsolated {
    let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:24,pixelsHigh:12,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    for i in 0..<4 {aestheticStore.importImage(bitmap.representation(using:.png,properties:[:])!,title:"Image \(i)")}
}
host.layoutSubtreeIfNeeded()
RunLoop.main.run(until:Date().addingTimeInterval(0.6))
host.layoutSubtreeIfNeeded()
MainActor.assumeIsolated {checkLibraryDrag(flowPanel)}
"""
        source=source[:source.index("func track() {")] + "func track() {}\n" + source[source.index("func showPanel() {"):]
    swift=directory/'main.swift';swift.write_text(source)
    files=['ScreenRecorder.swift','ConversionEngine.swift','CompressionEngine.swift','Conversion.swift','DownloadShelf.swift','ClientTasks.swift','Favorites.swift','Aesthetics.swift','DropWell.swift','LiveActivities.swift','PanelTheme.swift','TaskReports.swift','BrowserCapture.swift','BrowserInbox.swift','LiquidSurface.swift','DeviceConnections.swift','DevicePresentation.swift','ActivityGlyph.swift','ThinScrollBar.swift','FluidTabs.swift','HoverContext.swift']
    # All collection data and background callbacks stay in this temporary fixture.
    aesthetic=directory/'Aesthetics.swift'
    aesthetic.write_text((root/'Aesthetics.swift').read_text().replace('AestheticStore()}','AestheticStore(directory:fixtureDirectory.appendingPathComponent("images"))}'))
    if check_drag:
        # Capture the naming request instead of presenting a popover.
        original=aesthetic.read_text()
        callback="receive:{editGroup(moving:$0)}"
        assert original.count(callback)==1
        aesthetic.write_text(original.replace(callback,"receive:{droppedForTest=$0}") +
            (root/"Tests/LibraryDragCheck.swift").read_text())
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
