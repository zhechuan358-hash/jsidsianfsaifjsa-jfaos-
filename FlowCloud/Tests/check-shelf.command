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
let width=model.contentWidth
precondition(model.previewWidth<=model.triggerWidth)
let now=Date()
model.receivedContent(.favorites,now:now)
model.resetSection(now:now.addingTimeInterval(4.9))
precondition(model.section == .favorites)
model.resetSection(now:now.addingTimeInterval(5))
precondition(model.section == .notifications)
var refreshes=0
let observation=model.objectWillChange.sink { refreshes+=1 }
for _ in 0..<40 {model.resetSection(now:now.addingTimeInterval(6))}
precondition(refreshes==0,"Idle hover tracking must not redraw the panel")
model.section = .shelf
precondition(model.contentWidth==width)
model.section = .favorites
precondition(model.contentWidth==width)
model.preferredWidth=540
model.section = .notifications
precondition(model.contentWidth==540)
model.section = .favorites
precondition(model.contentWidth==540)
func fold() {model.expanded=false;model.banner=false}
func showTaskInfo(_ title:String,_ body:String) {}
let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
defer {try? FileManager.default.removeItem(at:directory)}
let first=directory.appendingPathComponent("文件 1.txt")
try "原文件".write(to:first,atomically:true,encoding:.utf8)
precondition(model.stash([first,directory]))
precondition(model.files==[first.standardizedFileURL,directory.standardizedFileURL])
precondition(!model.stash([first,directory]))
precondition(model.files.count==2)
precondition(!model.stash([URL(string:"https://example.org")!,directory.appendingPathComponent("missing")]))
for i in 2...10 {
    let file=directory.appendingPathComponent("\(i).txt")
    try "保留".write(to:file,atomically:true,encoding:.utf8)
    model.stash([file])
}
precondition(model.files.count==8)
let original=try String(contentsOf:first,encoding:.utf8)
precondition(original=="原文件")
model.files.removeAll()
precondition(FileManager.default.fileExists(atPath:first.path))
precondition(FileManager.default.fileExists(atPath:directory.appendingPathComponent("10.txt").path))
precondition(model.stash([first]))
print("File deduplication, folders, capacity, invalid URLs and original-file preservation passed")
SWIFT
} > "$d/main.swift"
swift -module-cache-path /tmp/flowModules "$d/main.swift"
