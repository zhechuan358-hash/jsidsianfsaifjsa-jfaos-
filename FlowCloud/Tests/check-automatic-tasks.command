#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
directory=$(mktemp -d /tmp/flowcloud-automatic-tasks.XXXXXX)
trap 'rm -r "$directory"' EXIT
{
    echo 'import AppKit'
    sed -n '/^enum Destination:/,/^enum PanelSection /{ /^enum PanelSection /!p; }' main.swift
    cat ClientTasks.swift
    cat <<'SWIFT'
func event(_ type:String,_ payload:[String:Any])->Data {
    try! JSONSerialization.data(withJSONObject:["type":type,"payload":payload],options:.sortedKeys)
}
func start(_ id:String)->Data {event("event_msg",["type":"task_started","turn_id":id])}
func finish(_ id:String)->Data {event("event_msg",["type":"task_complete","turn_id":id])}
func plan(_ steps:[[String:String]])->Data {
    let data=try! JSONSerialization.data(withJSONObject:["plan":steps])
    return event("response_item",["type":"function_call","name":"functions.update_plan","arguments":String(data:data,encoding:.utf8)!])
}
let stages=[["step":"实现","status":"completed"],["step":"验证","status":"in_progress"],["step":"构建","status":"pending"]]
var events=CodexTaskEvents()
events.consume(plan(stages));precondition(events.steps.isEmpty,"An earlier turn cannot supply the current plan")
events.consume(start("first"));events.consume(plan(stages))
precondition(events.status == .active && events.steps.map(\.status)==[.completed,.active,.waiting])
events.consume(finish("other"));precondition(events.status == .active,"An unrelated turn cannot finish this task")
events.consume(Data("partial JSON".utf8));precondition(events.steps.count==3)
events.consume(plan([["step":"invalid","status":"unsupported"]]));precondition(events.steps.count==3)
events.consume(plan(stages.map{["step":$0["step"]!,"status":"completed"]}))
precondition(events.status == .active,"A completed plan is not proof of a completed task")
events.consume(finish("first"));precondition(events.status == .completed)
events.consume(start("second"));precondition(events.steps.isEmpty && events.status == .active)
events.consume(event("event_msg",["type":"turn_aborted","turn_id":"other"]))
precondition(events.status == .active)
events.consume(event("event_msg",["type":"turn_aborted","turn_id":"second"]))
precondition(events.status == .interrupted)
events.consume(event("event_msg",["type":"task_started"]))
precondition(events.status == .interrupted,"A malformed start cannot create a running task")
events.consume(event("event_msg",["type":"task_started","turn_id":"child","root_turn_id":"root"]))
events.consume(plan(stages))
events.consume(event("event_msg",["type":"task_complete","turn_id":"unrelated","root_turn_id":"root"]))
precondition(events.status == .active,"An unrelated child cannot finish the root task")
events.consume(event("event_msg",["type":"task_complete","turn_id":"root","error":"execution failed"]))
precondition(events.status == .failed && events.steps.count==3)
events.consume(start("custom"))
let custom=try! JSONSerialization.data(withJSONObject:["plan":stages])
events.consume(event("response_item",["type":"custom_tool_call","name":"update_plan","input":String(data:custom,encoding:.utf8)!]))
precondition(events.steps.count==3)
precondition(ClientTaskReader.isTaskRow(["index-module__task-item___zOpfg"],role:"AXGroup",bundle:"cn.trae.app"))
precondition(!ClientTaskReader.isTaskRow(["index-module__task-item-actions-wrap___x"],role:"AXGroup",bundle:"cn.trae.app"))
precondition(!ClientTaskReader.isTaskRow(["sidebar-item","cursor-interaction"],role:"AXButton",bundle:"com.openai.codex"))
precondition(!ClientTaskReader.isPlan(["todo-progress-divider__label"]))
precondition(!ClientTaskReader.isPlan(["todoListBar-module__todo-list-bar___ZZPYq"]))
precondition(!ClientTaskReader.isPlan(["icd-tasks-list-card-content-collapse-in_progress"]))
precondition(ClientTaskReader.isPlan(["core-tasks-list-card__list"]))
precondition(ClientTaskReader.isPlan(["icd-tasks-list-card-content-expand"]))
precondition(ClientTaskReader.stepStatus(["core-tasks-list-card__task-icon--in_progress"]) == .active)
precondition(ClientTaskReader.stepStatus(["icd-tasks-list-item-icon","completed"]) == .completed)
precondition(ClientTaskReader.taskStatus(["index-module__task-status__interrupted___hDRSk"]) == .interrupted)
precondition(ClientTaskReader.excludes(["markdown"]))

let directory=URL(fileURLWithPath:CommandLine.arguments[1])
let missing=directory.appendingPathComponent("missing")
precondition(CodexTaskReader(directory:missing).read().isEmpty)
precondition(!FileManager.default.fileExists(atPath:missing.appendingPathComponent("state_5.sqlite").path))
let sessions=directory.appendingPathComponent("sessions")
try FileManager.default.createDirectory(at:sessions,withIntermediateDirectories:true)
let first="00000000-0000-0000-0000-000000000001",second="00000000-0000-0000-0000-000000000002"
let firstFile=sessions.appendingPathComponent(first+".jsonl"),secondFile=sessions.appendingPathComponent(second+".jsonl")
func write(_ file:URL,_ records:[Data]) throws {
    var bytes=Data();for record in records {bytes.append(record);bytes.append(10)}
    try bytes.write(to:file)
}
try write(firstFile,[start("one"),plan(stages)])
try write(secondFile,[start("two"),plan([["step":"另一项","status":"pending"]])])
var database:OpaquePointer?
precondition(sqlite3_open(directory.appendingPathComponent("state_5.sqlite").path,&database)==SQLITE_OK)
defer {sqlite3_close(database)}
func sql(_ text:String) {precondition(sqlite3_exec(database,text,nil,nil,nil)==SQLITE_OK)}
sql("CREATE TABLE threads(id TEXT, name TEXT, title TEXT, rollout_path TEXT, archived INTEGER, has_user_event INTEGER, updated_at INTEGER, source TEXT DEFAULT 'vscode')")
sql("INSERT INTO threads(id,name,title,rollout_path,archived,has_user_event,updated_at) VALUES ('\(first)',NULL,'同名任务','\(firstFile.path)',0,0,2),('\(second)',NULL,'同名任务','\(secondFile.path)',0,0,1)")
let reader=CodexTaskReader(directory:directory)
var tasks=reader.read()
precondition(tasks.count==2 && Set(tasks.map(\.id)).count==2,"Same-title tasks must remain independent")
precondition(tasks[0].steps.count==3 && tasks[1].steps.map(\.title)==["另一项"])
precondition(tasks[0].completedSteps==1 && tasks[0].currentStep=="验证")
let original=try Data(contentsOf:firstFile)
let unchanged=try Data(contentsOf:firstFile)
precondition(reader.read()==tasks && unchanged==original)
let handle=try FileHandle(forWritingTo:firstFile)
try handle.seekToEnd()
var appended=plan([["step":"构建","status":"in_progress"]]);appended.append(10)
try handle.write(contentsOf:appended)
tasks=reader.read();precondition(tasks[0].steps.map(\.title)==["构建"])
// A large later tool result must not erase a plan already read in this turn.
let noise=event("response_item",["type":"custom_tool_call_output","output":String(repeating:"x",count:400000)])
var noiseLine=noise;noiseLine.append(10);try handle.write(contentsOf:noiseLine)
tasks=reader.read();precondition(tasks[0].steps.map(\.title)==["构建"])
var newTurn=start("new");newTurn.append(10);try handle.write(contentsOf:newTurn)
tasks=reader.read();precondition(tasks[0].steps.isEmpty && tasks[0].status == .active)
var completed=finish("new");completed.append(10);try handle.write(contentsOf:completed)
tasks=reader.read();precondition(tasks[0].status == .completed && tasks[1].status == .active)
try handle.close()
// A rewritten, longer log must not inherit the previous file's cached turn or plan.
try write(firstFile,[event("response_item",["type":"custom_tool_call_output","output":String(repeating:"y",count:450000)]),start("replacement"),plan(stages)])
tasks=reader.read();precondition(tasks[0].status == .active && tasks[0].steps.map(\.title)==["实现","验证","构建"])
try write(firstFile,[start("truncated")])
tasks=reader.read();precondition(tasks[0].status == .active && tasks[0].steps.isEmpty)
let partial=try FileHandle(forWritingTo:firstFile)
try partial.seekToEnd()
let last=finish("truncated"),middle=last.count/2
try partial.write(contentsOf:last.prefix(middle))
precondition(reader.read()[0].status == .active,"A partial line must wait for its newline")
var remainder=Data(last.dropFirst(middle));remainder.append(10)
try partial.write(contentsOf:remainder);try partial.close()
precondition(reader.read()[0].status == .completed)
sql("UPDATE threads SET name='新标题' WHERE id='\(first)'")
tasks=reader.read();precondition(tasks[0].title=="新标题" && tasks[0].id=="codex:"+first)
sql("UPDATE threads SET archived=1 WHERE id='\(second)'")
precondition(reader.read().count==1)
sql("INSERT INTO threads(id,title,rollout_path,archived,updated_at,source) VALUES ('00000000-0000-0000-0000-000000000003','内部子任务','\(secondFile.path)',0,3,'subagent')")
precondition(reader.read().count==1,"Internal subagents must not become user tasks")
sql("UPDATE threads SET rollout_path='/tmp/outside-task.jsonl' WHERE id='\(first)'")
precondition(reader.read().isEmpty,"A source record cannot redirect reads outside the session directory")
sql("UPDATE threads SET rollout_path='\(firstFile.path)' WHERE id='\(first)'")
// A closed WAL database must remain readable without recreating its sidecar files.
let walDirectory=directory.appendingPathComponent("wal-client"),walSessions=walDirectory.appendingPathComponent("sessions")
try FileManager.default.createDirectory(at:walSessions,withIntermediateDirectories:true)
let walFile=walSessions.appendingPathComponent(first+".jsonl")
try write(walFile,[start("wal"),plan(stages),finish("wal")])
let walDatabase=walDirectory.appendingPathComponent("state_5.sqlite")
var walHandle:OpaquePointer?
precondition(sqlite3_open(walDatabase.path,&walHandle)==SQLITE_OK)
let schema="PRAGMA journal_mode=WAL; CREATE TABLE threads(id TEXT,title TEXT,rollout_path TEXT,archived INTEGER,updated_at INTEGER,source TEXT); INSERT INTO threads VALUES ('\(first)','WAL任务','\(walFile.path)',0,1,'vscode');"
precondition(sqlite3_exec(walHandle,schema,nil,nil,nil)==SQLITE_OK)
precondition(sqlite3_exec(walHandle,"PRAGMA wal_checkpoint(TRUNCATE)",nil,nil,nil)==SQLITE_OK)
precondition(sqlite3_close(walHandle)==SQLITE_OK);walHandle=nil
if FileManager.default.fileExists(atPath:walDatabase.path+"-wal") {
    let sidecar=URL(fileURLWithPath:walDatabase.path+"-wal")
    let sidecarSize=try sidecar.resourceValues(forKeys:[.fileSizeKey]).fileSize
    precondition(sidecarSize==0)
    try FileManager.default.removeItem(at:sidecar)
}
if FileManager.default.fileExists(atPath:walDatabase.path+"-shm") {try FileManager.default.removeItem(atPath:walDatabase.path+"-shm")}
let walReader=CodexTaskReader(directory:walDirectory)
precondition(!FileManager.default.fileExists(atPath:walDatabase.path+"-wal"))
precondition(walReader.read().first?.status == .completed && walReader.complete)
precondition(!FileManager.default.fileExists(atPath:walDatabase.path+"-wal") && !FileManager.default.fileExists(atPath:walDatabase.path+"-shm"))
precondition(sqlite3_open(walDatabase.path,&walHandle)==SQLITE_OK)
precondition(sqlite3_exec(walHandle,"UPDATE threads SET title='运行中的WAL任务'",nil,nil,nil)==SQLITE_OK)
precondition(walReader.read().first?.title=="运行中的WAL任务")
precondition(sqlite3_close(walHandle)==SQLITE_OK)
let offline=ClientTaskReader(codexDirectory:walDirectory).read("com.openai.codex",name:"Codex",pid:0,authorized:false)
precondition(offline.tasks.count==1 && offline.tasks[0].steps.count==3,"Local plans do not require accessibility permission")
let began=ProcessInfo.processInfo.systemUptime
for _ in 0..<100 {_ = reader.read()}
let elapsed=(ProcessInfo.processInfo.systemUptime-began)*1000
print("Automatic tasks: turn isolation, exact plans, incremental updates, duplicate titles, read-only sources and path bounds passed")
print(String(format:"Cached local reads: %.2f ms average",elapsed/100))
SWIFT
} > "$directory/main.swift"
swiftc -module-cache-path /tmp/flowModules "$directory/main.swift" -o "$directory/test"
"$directory/test" "$directory"
