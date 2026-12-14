#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
{
    sed -n '1,/^final class HoverContext/{ /^final class HoverContext/!p; }' HoverContext.swift
    cat <<'SWIFT'
for browser in ["com.google.Chrome","com.apple.Safari","org.mozilla.firefox","com.microsoft.edgemac","company.thebrowser.Browser","com.google.Chrome.app.site"] {
    precondition(HoverPolicy.browser(browser))
}
precondition(!HoverPolicy.browser("cn.trae.app") && !HoverPolicy.browser(nil))
let screen=CGSize(width:1512,height:982)
precondition(HoverPolicy.overview(layer:18,width:1512,height:982,screen:screen))
precondition(!HoverPolicy.overview(layer:20,width:1512,height:982,screen:screen))
precondition(!HoverPolicy.overview(layer:-2147483624,width:1512,height:982,screen:screen))
precondition(!HoverPolicy.overview(layer:20,width:600,height:80,screen:screen))
print("Browser hover suppression, overview overlay and desktop exclusion passed")
SWIFT
} | swift -module-cache-path /tmp/flowModules -
