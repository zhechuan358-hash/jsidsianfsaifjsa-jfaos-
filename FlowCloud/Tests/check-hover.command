#!/bin/bash
set -eu
cd "$(dirname "$0")"
{ sed -n '/^struct NotchInteraction {/,/^}/p' ../main.swift; cat hover.swift; } | swift -module-cache-path /tmp/flowModules -
