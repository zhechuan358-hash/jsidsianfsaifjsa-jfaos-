#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
{
    sed -n '1,/^private struct ThinScrollBar:/{ /^private struct ThinScrollBar:/!p; }' ThinScrollBar.swift
    cat <<'SWIFT'
let short=ScrollMetrics(viewport:100,content:50,offset:0)
precondition(!short.scrollable && short.thumbOffset==0)
let top=ScrollMetrics(viewport:100,content:400,offset:0)
precondition(top.scrollable && top.thumbHeight==25 && top.thumbOffset==0)
let middle=ScrollMetrics(viewport:100,content:400,offset:150)
precondition(middle.thumbOffset==37.5)
precondition(middle.offset(start:150,translation:37.5)==300)
precondition(middle.offset(start:150,translation:1000)==300)
precondition(middle.offset(start:150,translation:-1000)==0)
precondition(ScrollMetrics(viewport:100,content:400,offset:-30).thumbOffset==0)
precondition(ScrollMetrics(viewport:100,content:400,offset:500).thumbOffset==75)
precondition(ScrollMetrics(viewport:100,content:10000,offset:0).thumbHeight==18)
precondition(!ScrollMetrics().scrollable)
print("Thin scroll thumb sizing, drag movement, overscroll and content shrink bounds passed")
SWIFT
} | swift -module-cache-path /tmp/flowModules -
