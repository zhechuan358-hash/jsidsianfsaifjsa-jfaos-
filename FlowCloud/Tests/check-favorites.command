#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
d=$(mktemp -d)
trap 'rm -r "$d"' EXIT
{
    cat BrowserCapture.swift BrowserInbox.swift
    sed -n '1,/^struct FavoritesView: View/{ /^struct FavoritesView: View/!p; }' Favorites.swift
    cat <<'SWIFT'
let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
defer {try? FileManager.default.removeItem(at:directory)}
let file=directory.appendingPathComponent("favorites.json")
let capture=BrowserCapture(id:UUID(),url:"https://www.xiaohongshu.com/explore/507f1f77bcf86cd799439011",title:"已登录网页的标题",summary:"从当前网页保留的完整摘要",author:"作者")
let store=MainActor.assumeIsolated {FavoriteStore(file:file)}
var callbacks=0
MainActor.assumeIsolated {
    store.onAdd={_ in callbacks+=1}
    let start=Date()
    precondition(store.add(capture) != nil)
    precondition(Date().timeIntervalSince(start)<0.5)
    precondition(store.items.count==1 && store.items[0].state == .saved)
    precondition(store.items[0].title==capture.title && store.items[0].summary==capture.summary)
    precondition(store.feedback=="已收藏" && callbacks==1)
    let duplicate=BrowserCapture(id:UUID(),url:capture.url+"#details",title:"重复",summary:"",author:"")
    precondition(store.add(duplicate)==store.items[0].id && store.items.count==1 && callbacks==2)
    precondition(store.feedback=="这条内容已收藏")
    precondition(FavoriteStore(file:file).items==store.items)
    precondition(store.items[0].summary==capture.summary,"A bookmark without a summary must preserve captured content")
    let invalid=BrowserCapture(id:UUID(),url:"file:///etc/passwd",title:"",summary:"",author:"")
    precondition(!invalid.valid && store.add(invalid)==nil && callbacks==2)
    let parent=directory.appendingPathComponent("not-a-folder")
    try! "file".write(to:parent,atomically:true,encoding:.utf8)
    let failed=FavoriteStore(file:parent.appendingPathComponent("favorites.json"))
    failed.onAdd={_ in preconditionFailure("Failed writes must not report saved")}
    precondition(failed.add(capture)==nil && failed.items.isEmpty)
}
let inbox=directory.appendingPathComponent("inbox")
let bridge=BrowserInbox(directory:inbox) { item in
    MainActor.assumeIsolated { BrowserReply(ok:store.add(item) != nil) }
}
let request=inbox.appendingPathComponent(capture.id.uuidString).appendingPathExtension("json")
try JSONEncoder().encode(capture).write(to:request,options:.atomic)
bridge.scan() // Arriving during a scan must be picked up on the next pass.
let reply=request.deletingPathExtension().appendingPathExtension("reply")
let deadline=Date().addingTimeInterval(2)
while !FileManager.default.fileExists(atPath:reply.path) && Date()<deadline {
    RunLoop.current.run(until:Date().addingTimeInterval(0.01))
}
let receipt=try JSONDecoder().decode(BrowserReply.self,from:Data(contentsOf:reply))
precondition(receipt.ok && !FileManager.default.fileExists(atPath:request.path))
precondition(callbacks==3)
print("Immediate favorites, content persistence, deduplication, write failure and asynchronous bridge acknowledgment passed")
SWIFT
} > "$d/main.swift"
swift -module-cache-path /tmp/flowModules "$d/main.swift"
python3 - <<'PYTHON'
import hashlib, base64, json, struct, subprocess
from pathlib import Path
manifest=json.loads(Path('BrowserExtension/manifest.json').read_text())
digest=hashlib.sha256(base64.b64decode(manifest['key'])).hexdigest()[:32]
extension_id=''.join(chr(ord('a')+int(c,16)) for c in digest)
assert extension_id == 'pieioakfdegcfjchliobnckgjbemahji'
host='Release/FlowCloud.app/Contents/Resources/FlowCloudBrowserHost'
for message, expected in [({'command':'ping'},True),({'id':'00000000-0000-0000-0000-000000000001','url':'file:///etc/passwd','title':'','summary':'','author':''},False),({},False)]:
    data=json.dumps(message).encode()
    result=subprocess.run([host],input=struct.pack('<I',len(data))+data,capture_output=True,timeout=5,check=True)
    assert len(result.stdout)>=4
    size=struct.unpack('<I',result.stdout[:4])[0]
    assert size==len(result.stdout)-4
    assert json.loads(result.stdout[4:])['ok'] is expected
print('Native messaging framing, stable extension identity and invalid input rejection passed')
PYTHON
