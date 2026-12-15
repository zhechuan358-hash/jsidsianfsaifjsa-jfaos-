#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
{
    sed -n '1,/^final class DeviceWatcher:/{ /^final class DeviceWatcher:/!p; }' DeviceConnections.swift
    cat <<'SWIFT'
let headphones=ConnectedDevice(id:"a",name:"AirPods",symbol:"airpodspro")
let phone=ConnectedDevice(id:"b",name:"iPhone",symbol:"iphone")
let batteries=DeviceBattery.parse(["devices":[["device_address":"AA:BB:CC:DD:EE:FF","device_batteryLevelLeft":"81%","device_batteryLevelRight":"77%","device_batteryLevelCase":"54%"],["device_address":"11:22:33:44:55:66","device_batteryLevelMain":"101%"]]])
precondition(batteries["aabbccddeeff"]?.parts==["左":81,"右":77,"盒":54])
precondition(batteries["112233445566"]==nil && phone.batteryLabel=="电量未提供")
var stream=DeviceChanges()
precondition(stream.receive([headphones]).isEmpty)
precondition(stream.receive([headphones,headphones]).isEmpty)
let joined=stream.receive([headphones,phone])
precondition(joined.count==1 && joined[0].0==phone && joined[0].1)
precondition(stream.receive([phone,headphones]).isEmpty)
let left=stream.receive([phone])
precondition(left.count==1 && left[0].0==headphones && !left[0].1)
precondition(stream.receive([phone]).isEmpty)
let rejoined=stream.receive([headphones,phone])
precondition(rejoined.count==1 && rejoined[0].0==headphones && rejoined[0].1)
precondition(ConnectedDevice.symbol(name:"AirPods Pro",major:4,minor:6)=="airpodspro")
precondition(ConnectedDevice.symbol(name:"Phone",major:2,minor:0)=="iphone")
precondition(ConnectedDevice.symbol(name:"Headset",major:4,minor:1)=="headphones")
precondition(ConnectedDevice.symbol(name:"Speaker",major:4,minor:5)=="hifispeaker.fill")
precondition(ConnectedDevice.symbol(name:"Mouse",major:5,minor:0x20)=="computermouse.fill")
precondition(ConnectedDevice.symbol(name:"Keyboard",major:5,minor:0x10)=="keyboard.fill")
precondition(ConnectedDevice.symbol(name:"LOGI M240 B",major:0,minor:0)=="computermouse.fill")
print("Bluetooth baseline, deduplication, disconnect, reconnect and device classification passed")
SWIFT
} | swift -module-cache-path /tmp/flowModules -
