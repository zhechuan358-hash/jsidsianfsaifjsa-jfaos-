#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
d=$(mktemp -d)
trap 'rm -r "$d"' EXIT
{
    sed -n '1,/^import Carbon.HIToolbox/{ /^import Carbon.HIToolbox/!p; }' main.swift
    sed -n '/^struct Entry:Identifiable {/,/^func showTaskInfo(/{ /^func showTaskInfo(/!p; }' main.swift
    cat <<'SWIFT'
let model=Monitor()
func fold() {model.expanded=false;model.banner=false}
func showTaskInfo(_ title:String,_ body:String) {}
let wechat=NotificationSource(bundleIdentifier:"com.tencent.xinWeChat",name:"微信",aliases:["微信","wechat","weixin"])
let lark=NotificationSource(bundleIdentifier:"com.electron.lark",name:"飞书",aliases:["飞书","feishu","lark"])
let sources=[wechat,lark]
precondition(NotificationSource.resolve(metadata:["notification:com.tencent.xinWeChat"],headers:["同事","你好"],sources:sources)==wechat)
precondition(NotificationSource.resolve(metadata:["飞书"],headers:["同事","新消息"],sources:sources)==lark)
precondition(NotificationSource.resolve(metadata:[],headers:["Lark","新消息"],sources:sources)==lark)
precondition(NotificationSource.resolve(metadata:[],headers:["同事","微信"],sources:sources)==nil)
precondition(NotificationSource.resolve(metadata:[],headers:["未知应用","飞书"],sources:sources)==nil)
let wx=SystemNotice(source:wechat,text:"微信 · 测试消息")
let fs=SystemNotice(source:lark,text:"飞书 · 测试消息")
var stream=NotificationStream()
precondition(stream.receive([wx,wx,fs],now:0)==[wx,fs])
precondition(stream.receive([wx,fs],now:1).isEmpty)
precondition(stream.receive([],now:2).isEmpty)
precondition(stream.receive([wx],now:3).isEmpty) // Brief AX disappearance cannot duplicate a banner.
precondition(stream.receive([wx],now:20).isEmpty) // A still-visible banner is never new again.
precondition(stream.receive([],now:21).isEmpty)
precondition(stream.receive([wx],now:32)==[wx]) // A later identical message may be new.
model.alert(wx.text,Source(.application(wechat.bundleIdentifier)),notificationKey:wx.key)
model.alert(fs.text,Source(.application(lark.bundleIdentifier)),notificationKey:fs.key)
precondition(model.visibleMessages.count==1 && model.visibleMessages[0].notificationKey==fs.key)
model.selectNotification()
model.expanded=true
model.alert(wx.text,Source(.application(wechat.bundleIdentifier)),notificationKey:wx.key)
precondition(model.visibleMessages.count==1 && model.visibleMessages[0].notificationKey==fs.key)
let visit=model.beginVisit(lark.bundleIdentifier)
model.finishVisit(wechat.bundleIdentifier)
precondition(model.pendingVisit?.id==visit.id && model.messages.count==3 && model.expanded)
// A failed launch retains all unread entries. New arrivals after the click must also survive.
model.pendingVisit=nil
precondition(model.messages.count==3)
_ = model.beginVisit(lark.bundleIdentifier)
model.alert("飞书 · 后来的消息",Source(.application(lark.bundleIdentifier)),notificationKey:NotificationKey(bundleIdentifier:lark.bundleIdentifier,text:"后来"))
model.finishVisit(lark.bundleIdentifier)
precondition(model.messages.count==3 && !model.expanded && !model.banner)
precondition(model.messages.filter{$0.notificationKey?.bundleIdentifier==wechat.bundleIdentifier}.count==2)
precondition(model.messages.filter{$0.notificationKey?.bundleIdentifier==lark.bundleIdentifier}.count==1)
model.clearVisibleNotifications()
precondition(model.messages.count==2 && model.messages.allSatisfy{$0.notificationKey?.bundleIdentifier==wechat.bundleIdentifier})
model.clearVisibleNotifications()
precondition(model.messages.isEmpty && model.preview==nil && !model.banner)
model.alert("任务完成")
precondition((2.8...3.1).contains(model.until.timeIntervalSinceNow))
model.expireBanner(now:model.until.addingTimeInterval(-0.001))
precondition(model.banner)
model.expireBanner(now:model.until)
precondition(!model.banner && model.messages.count==1)
model.alert("蓝牙已连接",ephemeral:true)
precondition((2.8...3.1).contains(model.until.timeIntervalSinceNow) && model.transient != nil)
model.expireBanner(now:model.until)
precondition(!model.banner && model.transient==nil && model.messages.count==1)
model.task="导出"
model.paused=90
precondition(model.focusDetail=="01:30")
print("Source resolution, deduplication, per-app display, activation acknowledgment and idle state passed")
SWIFT
} > "$d/main.swift"
swift -module-cache-path /tmp/flowModules "$d/main.swift"
