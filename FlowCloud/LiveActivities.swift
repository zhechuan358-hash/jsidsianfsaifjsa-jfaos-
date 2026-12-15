import SwiftUI
import ApplicationServices
import Carbon

struct MusicActivity: Equatable {
    let bundle: String
    let title: String
    let artist: String
    let position: Double
    let duration: Double
    let playing: Bool
    var fraction: Double? {duration>0 ? min(1,max(0,position/duration)):nil}
    static func seconds(_ value:Double)->String {
        let time=Int(max(0,value.isFinite ? value:0))
        return String(format:"%d:%02d",time/60,time%60)
    }
}

struct MeetingActivity: Identifiable, Equatable {
    let id: String
    let name: String
    let microphone: Bool?
    let camera: Bool?
    static func confirmsCall(_ label:String)->Bool {
        ["离开会议","结束会议","离开通话","结束通话","挂断","leave meeting","end meeting","leave call","end call","hang up"]
            .contains(label.trimmingCharacters(in:.whitespacesAndNewlines).lowercased())
    }
    static func microphoneState(_ label:String)->Bool? {
        switch label.trimmingCharacters(in:.whitespacesAndNewlines).lowercased() {
        case "静音","关闭麦克风","mute","mute microphone":return true
        case "取消静音","开启麦克风","unmute","unmute microphone":return false
        default:return nil
        }
    }
    static func cameraState(_ label:String)->Bool? {
        switch label.trimmingCharacters(in:.whitespacesAndNewlines).lowercased() {
        case "关闭摄像头","停止视频","stop video","turn camera off":return true
        case "开启摄像头","开始视频","start video","turn camera on":return false
        default:return nil
        }
    }
}

final class LiveActivityWatcher: ObservableObject {
    @Published private(set) var music: MusicActivity?
    @Published private(set) var meetings=[MeetingActivity]()
    @Published private(set) var musicHealth=""
    @Published private(set) var meetingHealth=""
    private let queue=DispatchQueue(label:"local.flowcloud.live-activities",qos:.utility)
    private var reading=false
    private var generation=0
    static let players=["com.apple.Music","com.spotify.client"]
    private static let meetingApps=["us.zoom.xos":"Zoom","com.microsoft.teams2":"Teams","com.microsoft.teams":"Teams","com.bytedance.Lark":"飞书","com.electron.lark":"飞书","com.larksuite.lark":"Lark","com.tencent.meeting":"腾讯会议","com.apple.FaceTime":"FaceTime"]
    private static func permission(_ id:String,ask:Bool)->Bool {
        guard let target=NSAppleEventDescriptor(descriptorType:typeApplicationBundleID,data:Data(id.utf8)) else {return false}
        return AEDeterminePermissionToAutomateTarget(target.aeDesc,AEEventClass(kCoreEventClass),AEEventID(kAEGetData),ask)==noErr
    }
    func connectMusic() {
        let running=Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        generation+=1
        queue.async {
            for id in Self.players where running.contains(id) {_ = Self.permission(id,ask:true)}
            DispatchQueue.main.async {self.refresh()}
        }
    }
    private static func readMusic(_ id:String)->(MusicActivity?,Bool) {
        let spotify=id=="com.spotify.client"
        let script="""
        with timeout of 1 seconds
            tell application id "\(id)"
                if player state is stopped then return {}
                return {name of current track, artist of current track, player position, duration of current track, player state as string}
            end tell
        end timeout
        """
        var error:NSDictionary?
        guard let result=NSAppleScript(source:script)?.executeAndReturnError(&error),error==nil else {return (nil,false)}
        if result.numberOfItems==0 {return (nil,true)}
        guard result.numberOfItems==5,
              let title=result.atIndex(1)?.stringValue,!title.isEmpty,
              let position=result.atIndex(3)?.doubleValue,let rawDuration=result.atIndex(4)?.doubleValue,
              position.isFinite,rawDuration.isFinite,let state=result.atIndex(5)?.stringValue,["playing","paused"].contains(state) else {return (nil,false)}
        return (MusicActivity(bundle:id,title:String(title.prefix(240)),artist:String((result.atIndex(2)?.stringValue ?? "").prefix(120)),position:max(0,position),duration:max(0,rawDuration/(spotify ? 1000:1)),playing:state=="playing"),true)
    }
    private static func readMeeting(_ app:NSRunningApplication,name:String)->MeetingActivity? {
        let root=AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root,0.04)
        func value(_ node:AXUIElement,_ key:String)->CFTypeRef? {
            var result:CFTypeRef?;AXUIElementCopyAttributeValue(node,key as CFString,&result);return result
        }
        guard let windows=value(root,"AXWindows") as? [AXUIElement] else {return nil}
        var stack=Array(windows.prefix(6)),visited=0,confirmed=false,microphone:Bool?,camera:Bool?
        let deadline=ProcessInfo.processInfo.systemUptime+0.25
        while let node=stack.popLast(),visited<180,ProcessInfo.processInfo.systemUptime<deadline {
            visited+=1
            let role=value(node,"AXRole") as? String ?? ""
            if ["AXButton","AXCheckBox","AXMenuButton"].contains(role),value(node,"AXEnabled") as? Bool != false {
                for key in ["AXTitle","AXDescription","AXHelp"] {
                    guard let label=value(node,key) as? String else {continue}
                    confirmed=confirmed || MeetingActivity.confirmsCall(label)
                    if let state=MeetingActivity.microphoneState(label) {microphone=state}
                    if let state=MeetingActivity.cameraState(label) {camera=state}
                }
            }
            if let children=value(node,"AXChildren") as? [AXUIElement] {stack.append(contentsOf:children.prefix(180))}
        }
        guard confirmed,let id=app.bundleIdentifier else {return nil}
        return MeetingActivity(id:id,name:name,microphone:microphone,camera:camera)
    }
    func refresh() {
        guard !reading else {return};reading=true
        let revision=generation
        let running=NSWorkspace.shared.runningApplications
        let trusted=AXIsProcessTrusted()
        queue.async {
            var music:MusicActivity?,musicHealth=""
            for id in Self.players where running.contains(where:{$0.bundleIdentifier==id}) {
                guard Self.permission(id,ask:false) else {musicHealth="连接音乐状态";continue}
                let (current,read)=Self.readMusic(id)
                if !read && musicHealth.isEmpty {musicHealth="音乐状态暂时无法读取"}
                if let current,music==nil || current.playing {music=current;if current.playing {break}}
            }
            let apps=running.filter{Self.meetingApps[$0.bundleIdentifier ?? ""] != nil}
            let meetings=trusted ? apps.compactMap{Self.readMeeting($0,name:Self.meetingApps[$0.bundleIdentifier ?? ""]!)}:[]
            DispatchQueue.main.async {
                self.reading=false
                guard self.generation==revision else {self.refresh();return}
                if self.music != music {self.music=music}
                if self.meetings != meetings {self.meetings=meetings}
                let health=music==nil ? musicHealth:""
                if self.musicHealth != health {self.musicHealth=health}
                let meetingHealth=(!trusted && !apps.isEmpty) ? "会议状态待辅助功能授权":""
                if self.meetingHealth != meetingHealth {self.meetingHealth=meetingHealth}
            }
        }
    }
}

let liveActivities=LiveActivityWatcher()

struct LiveActivityView: View {
    @ObservedObject var watcher:LiveActivityWatcher
    var showsHealth=true
    var body:some View {
        VStack(spacing:8) {
            if let music=watcher.music {
                Button {Source(.application(music.bundle)).open(music.title)} label: {
                    HStack(alignment:.top,spacing:8) {
                        Image(systemName:music.playing ? "waveform":"pause.fill").font(.system(size:18,weight:.regular)).foregroundStyle(.secondary).frame(width:24,height:18)
                        VStack(alignment:.leading,spacing:4) {
                            HStack {Text(music.title).font(.system(size:13,weight:.semibold)).lineLimit(1);Spacer(minLength:8);Text(music.playing ? "播放中":"已暂停").font(RowTypography.status).foregroundStyle(music.playing ? Color.primary:Color.secondary).frame(width:64,alignment:.trailing)}
                            Text(music.artist).font(RowTypography.caption).foregroundStyle(.secondary).lineLimit(1)
                            if let fraction=music.fraction {
                                GeometryReader {g in
                                    Capsule().fill(Color.primary.opacity(0.09)).overlay(alignment:.leading) {Capsule().fill(Color.cloudAccent).frame(width:g.size.width*fraction)}
                                }.frame(height:2)
                                HStack {Text(MusicActivity.seconds(music.position)).foregroundStyle(.primary);Spacer();Text(MusicActivity.seconds(music.duration)).foregroundStyle(.secondary)}.font(RowTypography.metric).monospacedDigit()
                            }
                        }
                    }.contentShape(Rectangle())
                }.buttonStyle(QuietButton()).padding(.horizontal,12).padding(.vertical,8)
                    .background(Color.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:PanelGeometry.cardRadius,style:.continuous))
            }
            ForEach(watcher.meetings) {meeting in
                Button {Source(.application(meeting.id)).open(meeting.name)} label: {
                    HStack(spacing:8) {
                        Image(systemName:"video").font(.system(size:18,weight:.regular)).foregroundStyle(.secondary).frame(width:24)
                        VStack(alignment:.leading,spacing:4) {
                            HStack {Text(meeting.name).font(.system(size:13,weight:.semibold)).lineLimit(1);Spacer(minLength:8);Text("通话中").font(RowTypography.status).foregroundStyle(.primary).frame(width:64,alignment:.trailing)}
                            HStack(spacing:12) {
                                if let mic=meeting.microphone {Label(mic ? "麦克风开":"已静音",systemImage:mic ? "mic":"mic.slash")}
                                if let camera=meeting.camera {Label(camera ? "摄像头开":"摄像头关",systemImage:camera ? "video":"video.slash")}
                            }.font(RowTypography.detail).foregroundStyle(.secondary)
                        }
                        Spacer(minLength:0)
                    }.contentShape(Rectangle())
                }.buttonStyle(QuietButton()).padding(.horizontal,12).padding(.vertical,8)
                    .background(Color.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:PanelGeometry.cardRadius,style:.continuous))
            }
            if showsHealth && !watcher.musicHealth.isEmpty {
                Button(watcher.musicHealth) {if watcher.musicHealth=="连接音乐状态" {watcher.connectMusic()} else {watcher.refresh()}}.font(.system(size:10)).foregroundStyle(.secondary).buttonStyle(QuietButton()).frame(maxWidth:.infinity,alignment:.leading)
            }
            if showsHealth && !watcher.meetingHealth.isEmpty {Text(watcher.meetingHealth).font(.system(size:10)).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)}
        }
    }
}
