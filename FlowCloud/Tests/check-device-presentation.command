#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
{
    sed -n '1,/^final class DeviceWatcher:/{ /^final class DeviceWatcher:/!p; }' DeviceConnections.swift
    sed -n '1,/^struct DeviceConnectionView:/{ /^struct DeviceConnectionView:/!p; }' DevicePresentation.swift
    cat <<'SWIFT'
let presentation=DevicePresentation()
let earphones=ConnectedDevice(id:"earphones",name:"耳机",symbol:"airpodspro")
let phone=ConnectedDevice(id:"phone",name:"手机",symbol:"iphone")
let now=Date()
presentation.enqueue(earphones,connected:true)
presentation.enqueue(phone,connected:true)
presentation.update(now:now,available:false)
precondition(presentation.current==nil)
presentation.update(now:now,available:true)
precondition(presentation.current?.device.id==earphones.id)
presentation.update(now:now.addingTimeInterval(2.9),available:true)
precondition(presentation.current?.device.id==earphones.id)
presentation.update(now:now.addingTimeInterval(3),available:true)
precondition(presentation.current?.device.id==phone.id)
presentation.update(now:now.addingTimeInterval(6),available:true)
precondition(presentation.current==nil)
presentation.enqueue(earphones,connected:true)
presentation.enqueue(earphones,connected:false)
presentation.update(now:now.addingTimeInterval(7),available:true)
precondition(presentation.current?.connected==false)
print("Device queuing, three-second expiry and duplicate updates passed")
SWIFT
} | swift -module-cache-path /tmp/flowModules -
