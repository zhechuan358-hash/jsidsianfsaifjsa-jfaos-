#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
{
    cat PanelTheme.swift DeviceConnections.swift DevicePresentation.swift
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
for connected in [true,false] {
    for frame in 0...180 {
        let motion=DeviceMotion(age:Double(frame)/60,connected:connected)
        precondition(motion.arrival.isFinite && motion.lid.isFinite && motion.buds.isFinite)
        precondition((0...1).contains(motion.lid) && (0...1).contains(motion.buds))
    }
}
precondition(DeviceMotion(age:2,connected:true).buds==1)
precondition(DeviceMotion(age:2,connected:false).buds==0)
print("Device queuing, expiry, duplicate updates and connection/disconnection motion passed")
SWIFT
} | swift -module-cache-path /tmp/flowModules -
