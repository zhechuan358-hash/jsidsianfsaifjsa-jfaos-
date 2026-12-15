#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
d=$(mktemp -d)
trap 'rm -r "$d"' EXIT
{
    sed -n '1,/^import Carbon.HIToolbox/{ /^import Carbon.HIToolbox/!p; }' main.swift
    sed -n '/^struct Entry:Identifiable {/,/^func showTaskInfo(/{ /^func showTaskInfo(/!p; }' main.swift
    sed -n '1,/^final class ConversionCancellation:/{ /^final class ConversionCancellation:/!p; }' ConversionEngine.swift
    sed -n '1,/^struct ConversionJob:/{ /^struct ConversionJob:/!p; }' Conversion.swift
    sed -n '/^struct NoticeSummary {/,/^private struct NoticeIcon:/{ /^private struct NoticeIcon:/!p; }' main.swift
    cat <<'SWIFT'
let history=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("history.json")
defer {try? FileManager.default.removeItem(at:history.deletingLastPathComponent())}
let model=Monitor(historyURL:history)
func fold() {model.expanded=false;model.banner=false}
func showTaskInfo(_ title:String,_ body:String) {}
let wechat=NotificationSource(bundleIdentifier:"com.tencent.xinWeChat",name:"微信",aliases:["微信","wechat","weixin"])
let lark=NotificationSource(bundleIdentifier:"com.electron.lark",name:"飞书",aliases:["飞书","feishu","lark"])
let sources=[wechat,lark]
let slack=NotificationSource(bundleIdentifier:"com.tinyspeck.slackmacgap",name:"Slack",aliases:["slack"])
precondition(NotificationSource.resolve(metadata:["app:com.tinyspeck.slackmacgap"],headers:["Project"],sources:sources+[slack])==slack)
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
precondition(model.visibleMessages.count==2 && model.preview?.notificationKey==wx.key)
model.selectNotification()
model.expanded=true
model.alert(wx.text,Source(.application(wechat.bundleIdentifier)),notificationKey:wx.key)
precondition(model.visibleMessages.count==2 && model.visibleMessages.allSatisfy{$0.notificationKey==wx.key})
let visit=model.beginVisit(lark.bundleIdentifier)
model.finishVisit(wechat.bundleIdentifier)
precondition(model.pendingVisit?.id==visit.id && model.messages.count==3 && model.expanded)
// A failed launch retains all unread entries. New arrivals after the click must also survive.
model.pendingVisit=nil
precondition(model.messages.count==3)
_ = model.beginVisit(lark.bundleIdentifier)
model.alert("飞书 · 后来的消息",Source(.application(lark.bundleIdentifier)),notificationKey:NotificationKey(bundleIdentifier:lark.bundleIdentifier,text:"后来"))
model.finishVisit(lark.bundleIdentifier)
precondition(model.messages.count==4 && !model.expanded && !model.banner)
precondition(model.messages.filter{$0.notificationKey?.bundleIdentifier==wechat.bundleIdentifier}.count==2)
precondition(model.messages.filter{$0.notificationKey?.bundleIdentifier==lark.bundleIdentifier}.count==2)
precondition(model.messages.filter(\.read).count==1)
precondition(Monitor(historyURL:history).messages.count==4)
model.notificationFocus=lark.bundleIdentifier
model.clearVisibleNotifications()
precondition(model.messages.count==2 && model.messages.allSatisfy{$0.notificationKey?.bundleIdentifier==wechat.bundleIdentifier})
model.clearNotifications()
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
precondition(!model.banner && model.transient==nil && model.messages.count==2)
model.alert("第一条")
model.alert("第二条")
model.alert("第三条")
precondition(model.preview?.text=="第一条")
model.expireBanner(now:model.until)
precondition(model.preview?.text=="第二条" && model.banner)
model.expireBanner(now:model.until)
precondition(model.preview?.text=="第三条" && model.banner)
model.expireBanner(now:model.until)
precondition(!model.banner)
let now=Date()
model.messages=[Entry(time:now.addingTimeInterval(-3*3600),text:"三小时",source:Source(),details:"",snapshot:nil),Entry(time:now.addingTimeInterval(-3*86400),text:"三天",source:Source(),details:"",snapshot:nil),Entry(time:now.addingTimeInterval(-8*86400),text:"过期",source:Source(),details:"",snapshot:nil)]
precondition(model.messages[0].age(now:now)=="3小时前" && model.messages[1].age(now:now)=="3天前")
model.pruneHistory(now:now)
precondition(model.messages.count==2 && Monitor(historyURL:history).messages.count==2)
model.clearNotifications()
precondition(Monitor(historyURL:history).messages.isEmpty)
model.task="导出"
model.paused=90
precondition(model.focusDetail=="01:30")
model.clearNotifications()
var automatic=AutomaticTask(id:"lifecycle",bundleIdentifier:"cn.trae.app",client:"TRAE",title:"真实任务",status:.unknown,destination:.detail)
model.receiveTasks([automatic]);automatic.status = .completed;model.receiveTasks([automatic])
precondition(model.messages.isEmpty,"Initial unknown-to-known resolution must not notify")
automatic.status = .unknown;model.receiveTasks([automatic]);automatic.status = .completed;model.receiveTasks([automatic])
precondition(model.messages.isEmpty,"Temporary unknown snapshots must not replay completion")
automatic.status = .active;model.receiveTasks([automatic]);automatic.status = .completed;model.receiveTasks([automatic])
precondition(model.messages.count==2,"Actual restart and completion must notify")
let updates=Monitor()
var taskA=AutomaticTask(id:"steps-a",bundleIdentifier:"cn.trae.app",client:"TRAE",title:"同名任务",status:.active,steps:[AutomaticTaskStep(title:"整理",status:.active),AutomaticTaskStep(title:"验证",status:.waiting)],destination:.detail)
var taskB=taskA;taskB=AutomaticTask(id:"steps-b",bundleIdentifier:taskA.bundleIdentifier,client:taskA.client,title:taskA.title,status:.active,steps:taskA.steps,destination:.detail)
updates.receiveTasks([taskA,taskB])
precondition(updates.messages.isEmpty)
updates.expanded=true
taskA.steps=[AutomaticTaskStep(title:"整理",status:.completed),AutomaticTaskStep(title:"验证",status:.active)]
updates.receiveTasks([taskA,taskB])
precondition(updates.messages.count==1 && updates.feedback?.text.contains("验证")==true && !updates.banner,"Expanded panel must keep an animated receipt")
updates.receiveTasks([taskA,taskB])
precondition(updates.messages.count==1,"Identical polling must not replay steps")
let known=taskA.steps;taskA.steps=[];updates.receiveTasks([taskA,taskB]);taskA.steps=known;updates.receiveTasks([taskA,taskB])
precondition(updates.messages.count==1,"A briefly unavailable step list must not replay progress")
taskB.steps=known;updates.receiveTasks([taskA,taskB])
precondition(updates.messages.count==2,"Same-title tasks must retain independent lifecycles")
updates.expireBanner(now:Date().addingTimeInterval(4))
precondition(updates.feedback==nil && updates.messages.count==2,"Receipt expires while history remains")
let stashFile=history.deletingLastPathComponent().appendingPathComponent("manual-stash.txt")
try FileManager.default.createDirectory(at:stashFile.deletingLastPathComponent(),withIntermediateDirectories:true)
try "fixture".write(to:stashFile,atomically:true,encoding:.utf8)
precondition(updates.stash([stashFile]) && updates.feedback?.text=="已暂存 1 项")
let count=updates.messages.count
precondition(!updates.stash([stashFile]) && updates.messages.count==count,"Duplicate stash must not notify")
updates.clearNotifications();updates.expanded=false;updates.toggle()
precondition(updates.banner && updates.feedback != nil,"Starting focus must not expire its own feedback")
updates.clearNotifications()
precondition(updates.feedback==nil)
let reports=Monitor()
var report=ReportedTask(id:"report",client:"TRAE",plan:StagePlan("步骤上报\n1\n整理\n验证\n")!,file:stashFile)
reports.receiveReports([report],completed:[])
precondition(reports.messages.isEmpty)
report=ReportedTask(id:report.id,client:report.client,plan:StagePlan("步骤上报\n2\n整理\n验证\n")!,file:report.file)
reports.receiveReports([report],completed:[]);reports.receiveReports([report],completed:[])
precondition(reports.messages.count==1 && reports.feedback?.text.contains("验证")==true,"Reported steps must notify once")
let archived=Monitor()
archived.automaticTasks=[AutomaticTask(id:"archive",bundleIdentifier:"cn.trae.app",client:"TRAE",title:"已完成任务",status:.completed,destination:.detail)]
precondition(archived.hasActivity && !archived.hasOngoingActivity,"History must not hide new-message actions")
func summary(_ text:String,_ symbol:String="bell.fill",details:String="",notification:Bool=false)->NoticeSummary {
    NoticeSummary(Entry(text:text,source:Source(.detail,symbol),details:details,notificationKey:notification ? NotificationKey(bundleIdentifier:wechat.bundleIdentifier,text:text):nil))
}
let thirdParty=summary("微信 · 设计讨论 · 这版方案 已完成",notification:true)
precondition(thirdParty.title=="设计讨论" && thirdParty.detail=="这版方案 已完成" && thirdParty.context=="微信" && thirdParty.status==nil)
let thirdPartyTitle=summary("微信 · 这版方案 已完成",notification:true)
precondition(thirdPartyTitle.title=="这版方案 已完成" && thirdPartyTitle.status==nil)
let disk=summary("已连接磁盘 设计资料 · 2026","externaldrive.fill")
precondition(disk.title=="设计资料 · 2026" && disk.status=="已连接")
let compression=summary("图片压缩 · 作品集 · 终稿.png · 已完成","photo")
precondition(compression.title=="作品集 · 终稿.png" && compression.context=="图片压缩" && compression.status=="已完成")
let failure=summary("文件压缩 · 资料.zip · 失败","doc.zipper")
precondition(failure.title=="资料.zip" && failure.status=="失败")
let step=summary("TRAE · 核对设计 · 已完成","list.bullet")
precondition(step.title=="核对设计" && step.detail=="已完成" && step.context=="TRAE" && step.status==nil,"Step titles must not be inferred as task completion")
let completed=summary("TRAE · 核对设计 已完成","checkmark.circle")
precondition(completed.title=="核对设计" && completed.status=="已完成" && completed.context=="TRAE")
let download=summary("已暂存下载 · 设计稿 · 终版.zip","tray.and.arrow.down")
precondition(download.title=="设计稿 · 终版.zip" && download.status=="已暂存")
let favorite=summary("已收藏","bookmark.fill",details:"设计参考 · 长标题")
precondition(favorite.title=="设计参考 · 长标题" && favorite.status=="已收藏")
let unknown=summary("未识别内容 · 保留原文")
precondition(unknown.title=="未识别内容 · 保留原文" && unknown.status==nil)
print("Generic sources, deduplication, read history, persistence, seven-day expiry, clear and 3-second FIFO capsules passed")
print("Step progression, same-title tasks, expanded receipts, manual stash and focus feedback passed")
print("Notice hierarchy: third-party text, long file names, local states, step titles and unknown text passed")
let upload=Monitor()
let received=Date(timeIntervalSince1970:100)
upload.receivedContent(.conversion,now:received)
precondition(upload.section == .conversion && upload.contentUntil==received.addingTimeInterval(5))
upload.expanded=false
upload.resetSection(now:received.addingTimeInterval(8))
precondition(upload.section == .conversion,"Collapsing must retain the uploaded conversion workspace")
for section in [PanelSection.shelf,.favorites,.aesthetics] {
    upload.receivedContent(section,now:received)
    upload.resetSection(now:received.addingTimeInterval(3))
    precondition(upload.section==section,"Existing content grace period changed")
    upload.resetSection(now:received.addingTimeInterval(8))
    precondition(upload.section == .notifications,"Other sections must keep their existing reset behavior")
}
print("Conversion upload grace and workspace retention passed; other section resets unchanged")
SWIFT
} > "$d/main.swift"
swift -module-cache-path /tmp/flowModules "$d/main.swift"
