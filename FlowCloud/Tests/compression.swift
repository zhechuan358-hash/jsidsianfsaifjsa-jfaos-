import Foundation
import PDFKit

@main struct EngineChecks {
    static func main() async throws {
        let fm=FileManager.default,directory=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:directory,withIntermediateDirectories:true)
        defer {try? fm.removeItem(at:directory)}
        let source=directory.appendingPathComponent("完整文字.txt")
        let text=String(repeating:"完整中文内容，保留文字。 English text 12345.\n",count:300)
        try text.write(to:source,atomically:true,encoding:.utf8)
        let pdf=try await ConversionEngine.convert(source,to:.pdf,directory:directory)
        precondition(pdf.count==1 && (PDFDocument(url:pdf[0])?.pageCount ?? 0)>1)
        let archive=try CompressionEngine.compress(source,image:false,directory:directory,cancellation:ConversionCancellation(),checking:{})
        let size=try archive[0].resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        precondition(size>0 && size<text.utf8.count)
        let token=ConversionCancellation();token.cancel()
        do {_=try CompressionEngine.compress(source,image:false,directory:directory,cancellation:token,checking:{});preconditionFailure("Cancelled compression succeeded")}
        catch is CancellationError {}
        let unchanged=try String(contentsOf:source,encoding:.utf8)
        precondition(unchanged==text)
        print("Native multi-page Chinese/English PDF, compression publication, original preservation and cancellation passed")
    }
}
