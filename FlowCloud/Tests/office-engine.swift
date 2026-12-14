import Foundation

final class WarningCapture: @unchecked Sendable {
    private let lock=NSLock()
    private var message=""
    func set(_ value:String) {lock.lock();message=value;lock.unlock()}
    var value:String {lock.lock();defer{lock.unlock()};return message}
}
@main struct OfficeEngineChecks {
    static func main() async throws {
        let root=URL(fileURLWithPath:CommandLine.arguments[1]),out=root.appendingPathComponent("native-outputs")
        let cases:[(String,ConversionFormat)]=[("原始PDF.pdf",.docx),("原始PDF.pdf",.xlsx),("原始Word.docx",.pdf),("原始Word.docx",.xlsx),("原始Excel.xlsx",.pdf),("原始Excel.xlsx",.docx)]
        for (name,target) in cases {
            let source=root.appendingPathComponent(name),original=try Data(contentsOf:source),warnings=WarningCapture()
            let result=try await ConversionEngine.convert(source,to:target,directory:out,warning:{warnings.set($0)})
            let after=try Data(contentsOf:source)
            precondition(result.count==1 && result[0].pathExtension==target.rawValue && !warnings.value.isEmpty && original==after)
            print("Native engine \(name) -> \(target.label) checked")
        }
        let repeated=try await ConversionEngine.convert(root.appendingPathComponent("原始PDF.pdf"),to:.docx,directory:out)
        precondition(repeated[0].lastPathComponent.contains("(1)"))
        let before=try FileManager.default.contentsOfDirectory(atPath:out.path).sorted()
        let token=ConversionCancellation()
        let running=Task.detached {
            try await ConversionEngine.convert(root.appendingPathComponent("原始PDF.pdf"),to:.docx,directory:out,cancellation:token)
        }
        try await Task.sleep(nanoseconds:150_000_000)
        token.cancel();running.cancel()
        do {_=try await running.value;fatalError("Expected cancellation")}
        catch is CancellationError {}
        let after=try FileManager.default.contentsOfDirectory(atPath:out.path).sorted()
        precondition(before==after && !after.contains(where:{$0.hasPrefix(".flowcloud-")}))
        print("Office subprocess cancellation, collision and staging cleanup passed")
    }
}
