#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
{
    sed -n '1,/^struct TaskIconStack:View/{ /^struct TaskIconStack:View/!p; }' ActivityGlyph.swift
    cat <<'SWIFT'
for count in 1...4 {
    for index in 0..<min(count,3) {
        let x=6+TaskIconLayout.center(index,count:count)
        let radius=TaskIconLayout.size/2
        precondition(x-radius>=9 && x+radius<=6+TaskIconLayout.width-3)
        for bar:CGFloat in [24,32] {
            for dx in [-radius,0,radius] {
                precondition(TaskIconLayout.index(point:CGPoint(x:x+dx,y:bar/2),bar:bar,count:count)==index)
            }
            precondition(TaskIconLayout.index(point:CGPoint(x:x+radius+1,y:bar/2),bar:bar,count:count)==nil)
            precondition(TaskIconLayout.index(point:CGPoint(x:x,y:0),bar:bar,count:count)==nil)
        }
    }
}
precondition(TaskIconLayout.index(point:CGPoint(x:42,y:16),bar:32,count:0)==nil)
print("Full icon bounds, individual targets and gaps passed")
SWIFT
} | swift -module-cache-path /tmp/flowModules -
