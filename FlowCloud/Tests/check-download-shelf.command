#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
directory=$(mktemp -d)
trap 'rm -r "$directory"' EXIT
swiftc -module-cache-path /tmp/flowModules DownloadShelf.swift Tests/download-shelf.swift -o "$directory/check"
"$directory/check"
