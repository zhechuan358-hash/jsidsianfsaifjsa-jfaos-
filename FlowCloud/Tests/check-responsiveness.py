"""Exercise the real refresh method without touching application data or permissions."""
from pathlib import Path
import json
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parent.parent
main = Path(sys.argv[1]).read_text() if len(sys.argv) > 1 else (root / "main.swift").read_text()
checking = len(sys.argv) == 1
with tempfile.TemporaryDirectory(prefix="flowcloud-responsiveness-") as temporary:
    directory = Path(temporary)
    source = '''import SwiftUI
import UniformTypeIdentifiers
var batteryLevel="75%"
func battery()->(String,Bool) {(batteryLevel,false)}
func ticks()->[UInt32]? {[1,1,98,0]}
let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let input=folder.appendingPathComponent("progress")
'''
    source += main[main.index("enum Destination:"):main.index("import Carbon.HIToolbox")]
    source = source.replace('FileManager.default.temporaryDirectory.appendingPathComponent("local.flowcloud-task.txt")', 'folder.appendingPathComponent("plan.txt")')
    source += main[main.index("struct Entry:Identifiable"):main.index("func showTaskInfo(")]
    source += '''
let model=Monitor(historyURL:folder.appendingPathComponent("history.json"))
func fold() {model.expanded=false;model.banner=false}
func showTaskInfo(_ title:String,_ body:String) {}
model.expanded=true
model.messages=(0..<120).map {Entry(text:"通知 \($0)",source:Source(),details:"")}
try "40 转换任务".write(to:input,atomically:true,encoding:.utf8)
model.refresh()
var publications=0
var progress=[Double?]()
let receipt=model.objectWillChange.sink {publications+=1}
let fractions=model.$fraction.dropFirst().sink {progress.append($0)}
let started=ProcessInfo.processInfo.systemUptime
for _ in 0..<500 {model.refresh()}
let elapsed=(ProcessInfo.processInfo.systemUptime-started)*1000
let stablePublications=publications
let stableProgress=progress.count
precondition(model.messages.count==120 && model.title=="转换任务" && model.fraction==0.4)
try "60 转换任务".write(to:input,atomically:true,encoding:.utf8)
progress.removeAll();model.refresh()
let transition=progress
precondition(model.fraction==0.6 && model.detail=="60%")
try "clear".write(to:input,atomically:true,encoding:.utf8)
model.refresh()
precondition(model.fraction==nil && model.title=="电池" && model.detail=="75%")
model.paused=750;model.refresh()
precondition(model.title=="已暂停" && model.detail=="12:30" && model.fraction==0.5)
publications=0;progress.removeAll();model.refresh()
let pausedPublications=publications
model.paused=nil;batteryLevel="74%";model.refresh()
precondition(model.power=="74%" && model.detail=="74%" && model.fraction==nil)
let recent=model.messages[0].id
model.messages.append(Entry(time:Date().addingTimeInterval(-8*86400),text:"过期",source:Source(),details:""))
model.pruneHistory()
precondition(model.messages.count==120 && model.messages[0].id==recent)
precondition(Monitor(historyURL:folder.appendingPathComponent("history.json")).messages.count==120)
'''
    if checking:
        source += '''
precondition(stablePublications==0 && stableProgress==0,"Unchanged refresh invalidated the panel")
precondition(transition.count==1 && transition[0]==0.6,"Progress cleared before applying its new value")
precondition(pausedPublications==0,"Paused focus kept refreshing without a state change")
'''
    source += '''
let result:[String:Any]=["refreshes":500,"history_entries":120,"unchanged_publications":stablePublications,"unchanged_progress_publications":stableProgress,"paused_publications":pausedPublications,"refresh_total_ms":elapsed,"progress_transition":transition.map {$0.map {String($0)} ?? "nil"}]
print(String(data:try JSONSerialization.data(withJSONObject:result,options:.sortedKeys),encoding:.utf8)!)
'''
    swift = directory / "main.swift"
    swift.write_text(source)
    executable = directory / "check"
    subprocess.run(["swiftc", "-module-cache-path", "/tmp/flowModules", "-O", str(swift), "-o", str(executable)], check=True)
    completed = subprocess.run([str(executable), str(directory)], check=True, capture_output=True, text=True)
    print(json.dumps(json.loads(completed.stdout.strip().splitlines()[-1]), ensure_ascii=False, indent=2))
