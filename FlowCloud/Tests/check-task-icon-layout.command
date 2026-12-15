#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
{
    sed -n '1,/^struct TaskIconStack:View/{ /^struct TaskIconStack:View/!p; }' ActivityGlyph.swift
    cat <<'SWIFT'
for count in 1...3 {
    for index in 0..<count {
        let x=6+TaskIconLayout.center(index,count:count)-9
        precondition(TaskIconLayout.index(point:CGPoint(x:x,y:16),bar:32,count:count)==index)
    }
}
precondition(TaskIconLayout.index(point:CGPoint(x:19,y:16),bar:32,count:3)==1)
precondition(TaskIconLayout.index(point:CGPoint(x:31,y:16),bar:32,count:3)==2)
precondition(TaskIconLayout.index(point:CGPoint(x:3,y:16),bar:32,count:3)==nil)
precondition(TaskIconLayout.index(point:CGPoint(x:51,y:16),bar:32,count:3)==nil)
precondition(TaskIconLayout.index(point:CGPoint(x:19,y:0),bar:32,count:3)==nil)
precondition(TaskIconLayout.index(point:CGPoint(x:19,y:16),bar:32,count:0)==nil)
print("Painted icon overlap, independent click regions and empty-space exclusion passed")
SWIFT
} | swift -module-cache-path /tmp/flowModules -
