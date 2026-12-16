
// Compiled in the temporary Aesthetics.swift by render-panel.py --check-library-drag.
@MainActor private var droppedForTest=Set<UUID>()

@MainActor func checkLibraryDrag(_ panel:NSPanel) {
    precondition(!panel.isVisible)
    let sources=LibraryDrag.Source.live.allObjects.filter {$0.window === panel}
    let targets=LibraryTarget.Target.live.allObjects.filter {$0.window === panel}
    precondition(sources.count==4 && targets.count==2)
    let ids=Set(sources.compactMap { $0.config?.item.id })
    let subset=Set(ids.prefix(2))
    precondition(AestheticsView.toggleAll([],in:ids)==ids)
    precondition(AestheticsView.toggleAll(subset,in:ids)==ids)
    precondition(AestheticsView.toggleAll(ids,in:ids).isEmpty)
    precondition(AestheticsView.toggleAll([],in:subset)==subset)
    let target=targets.max {$0.convert($0.bounds,to:nil).midX < $1.convert($1.bounds,to:nil).midX}!
    let end=target.convert(target.bounds,to:nil)
    let destination=NSPoint(x:end.midX,y:end.midY)
    for source in sources {
        let frame=source.convert(source.bounds,to:nil)
        for y in [frame.maxY-46,frame.minY+12] {
            let start=NSPoint(x:frame.midX,y:y)
            droppedForTest=[]
            func send(_ type:NSEvent.EventType,_ point:NSPoint) {
                let event=NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
                panel.sendEvent(event)
            }
            send(.leftMouseDown,start)
            precondition(LibraryPointer.tracking)
            send(.leftMouseDragged,NSPoint(x:start.x,y:start.y+10))
            send(.leftMouseDragged,destination)
            send(.leftMouseUp,destination)
            precondition(!LibraryPointer.tracking && droppedForTest == [source.config!.item.id])
        }
    }
    precondition(!panel.isVisible)
    print("PASS: hidden panel routed thumbnail and title drags to new group on all four cards")
}
