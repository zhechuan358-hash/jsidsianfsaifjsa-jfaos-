#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
d=$(mktemp -d)
trap 'rm -r "$d"' EXIT
sed 's|^d=$(getconf DARWIN_USER_TEMP_DIR)|d=$(dirname "$0")|' task > "$d/task"
chmod +x "$d/task"
touch "$d/main.swift" "$d/build.command"
"$d/task" '任务界面' 1 '编译' '验证'
test "$(sed -n '2p' "$d/local.flowcloud-task.txt")" = 1
if "$d/task" '错误' 3 '仅一步' 2>/dev/null; then exit 1; fi
test "$(sed -n '1p' "$d/local.flowcloud-task.txt")" = 任务界面
"$d/task" '任务界面' 2 '编译' '验证'
test "$(sed -n '2p' "$d/local.flowcloud-task.txt")" = 2
"$d/task" done
test "$(sed -n '2p' "$d/local.flowcloud-task.txt")" = done
"$d/task" --open 'https://example.org/note?x=1#p' '任务' 1 '验证'
test "$(sed -n '3p' "$d/local.flowcloud-task.txt")" = '@open https://example.org/note?x=1#p'
"$d/task" done
test "$(sed -n '3p' "$d/local.flowcloud-task.txt")" = '@open https://example.org/note?x=1#p'
"$d/task" --open '/tmp/report 1.pdf' done
test "$(sed -n '3p' "$d/local.flowcloud-task.txt")" = '@open /tmp/report 1.pdf'
test "$(sed -n '4p' "$d/local.flowcloud-task.txt")" = '验证'
CODEX_THREAD_ID='00000000-0000-0000-0000-000000000001' "$d/task" '会话' 1 '回复'
grep -qx '@open codex://threads/00000000-0000-0000-0000-000000000001' "$d/local.flowcloud-task.txt"
if "$d/task" --open 'javascript:foo' '错误' 1 '验证' 2>/dev/null; then exit 1; fi
"$d/task" clear
test ! -e "$d/local.flowcloud-task.txt"
report_id=00000000-0000-0000-0000-000000000001
"$d/task" --client trae --id "$report_id" 'TRAE任务' 1 '实现' '验证'
"$d/task" --client codex --id "$report_id" 'Codex任务' 2 '实现' '验证'
test "$(sed -n '2p' "$d/local.flowcloud-tasks/trae--$report_id.task")" = 1
test "$(sed -n '2p' "$d/local.flowcloud-tasks/codex--$report_id.task")" = 2
"$d/task" --client trae --id "$report_id" done
test "$(sed -n '2p' "$d/local.flowcloud-tasks/trae--$report_id.task")" = done
"$d/task" --client trae --id "$report_id" clear
test ! -e "$d/local.flowcloud-tasks/trae--$report_id.task"
test -e "$d/local.flowcloud-tasks/codex--$report_id.task"
{
echo 'import Foundation'
sed -n '/^enum Destination:/,/^final class Monitor:/{ /^final class Monitor:/!p; }' main.swift
cat <<'SWIFT'
let thread="codex://threads/00000000-0000-0000-0000-000000000001"
let pending=StagePlan("会话\n1\n@open "+thread+"\n验证\n")!
let completed=StagePlan("会话\ndone\n@open "+thread+"\n验证\n")!
precondition(pending.destination.link?.absoluteString==thread && completed.destination==pending.destination)
precondition(pending.steps==["验证"] && completed.finished)
precondition(Destination.parse("/tmp/本地 文件.pdf").link?.lastPathComponent=="本地 文件.pdf")
precondition(Destination.parse("https://example.org/page#item").link?.fragment=="item")
for unsafe in ["javascript:bad", "codex://threads/bad","https://user:pw@example.com","file://remote/etc", "https://host\nbad"] {
    precondition(Destination.parse(unsafe) == .detail)
}
let p=StagePlan("流体云\n2\n编译\n验证\n打包\n")!
precondition(p.countLabel=="2/3" && p.steps[p.current]=="验证")
precondition(StagePlan("流体云\ndone\n验证")!.finished)
precondition(StagePlan("流体云\n2\n验证")==nil)
precondition(StagePlan("流体云\n0\n验证")==nil)
precondition(ClientSignal.isStop("停止生成（Esc）"))
precondition(ClientSignal.isStop("Stop generating (Esc)"))
precondition(!ClientSignal.isStop("停止录音"))
print("Stage changes, completion, validation and client labels passed")
SWIFT
} | swift -module-cache-path /tmp/flowModules -
