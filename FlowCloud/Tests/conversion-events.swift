import Foundation

@main struct ConversionEventsCheck {
    @MainActor static func main() async throws {
        let directory=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let source=directory.appendingPathComponent("fixture.txt")
        try String(repeating:"FlowCloud conversion lifecycle fixture\n",count:20000).write(to:source,atomically:true,encoding:.utf8)
        let store=ConversionStore()
        store.tool = .archive;store.directory=directory.appendingPathComponent("outputs")
        var events=[ConversionStatus]()
        store.onChange={events.append($0.status)}
        store.add([source]);store.start()
        let deadline=Date().addingTimeInterval(15)
        while store.busy && Date()<deadline {try await Task.sleep(for:.milliseconds(20))}
        precondition(events == [.ready,.queued,.running,.checking,.done],"Expected complete lifecycle, got \(events)")
        precondition(store.jobs.first?.outputs.count==1)
        let original=try Data(contentsOf:source)
        precondition(!original.isEmpty,"Original source must remain")
        let completed=store.jobs[0]
        precondition(completed.sourceSize==Int64(original.count))
        let output=try Data(contentsOf:completed.outputs[0])
        precondition(completed.outputSize==Int64(output.count) && output.count<original.count)
        precondition(completed.savings.contains(" → ") && completed.savings.contains("缩小"))
        let summary=completed.savings
        try FileManager.default.moveItem(at:source,to:directory.appendingPathComponent("moved.txt"))
        precondition(completed.savings==summary,"Displaying cached compression metrics must not read the source again")
        print("Real archive lifecycle: ready → queued → running → checking → done; one callback per state")
        print("Source/output bytes and savings match the real archive; display survives a moved source")
    }
}
