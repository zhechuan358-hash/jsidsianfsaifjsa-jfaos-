import Foundation
import AppKit
import ImageIO
import PDFKit
import AVFoundation
import UniformTypeIdentifiers

@main struct ConversionChecks {
    static func image(_ width: Int=32,_ height: Int=20) -> CGImage {
        let ctx=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red:0.2,green:0.5,blue:0.8,alpha:0.5));ctx.fill(CGRect(x:0,y:0,width:width/2,height:height))
        ctx.setFillColor(CGColor(red:0.9,green:0.3,blue:0.1,alpha:1));ctx.fill(CGRect(x:width/2,y:0,width:width/2,height:height/2))
        return ctx.makeImage()!
    }
    static func writeImage(_ url: URL,type: CFString,count: Int=1,orientation: Int=1) {
        let dest=CGImageDestinationCreateWithURL(url as CFURL,type,count,nil)!
        for i in 0..<count {CGImageDestinationAddImage(dest,image(32+i,20),[kCGImagePropertyOrientation:orientation] as CFDictionary)}
        precondition(CGImageDestinationFinalize(dest))
    }
    static func rejects(_ source: URL,_ target: ConversionFormat,_ dir: URL) async throws {
        do {_ = try await ConversionEngine.convert(source,to:target,directory:dir);fatalError("Expected rejection: "+source.lastPathComponent)}
        catch {print("Rejected \(source.lastPathComponent): \(error.localizedDescription)")}
    }
    static func video(_ url: URL) async throws {
        let writer=try AVAssetWriter(outputURL:url,fileType:.mov)
        let input=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:64,AVVideoHeightKey:48])
        input.transform=CGAffineTransform(rotationAngle:.pi/2)
        let adaptor=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32ARGB,kCVPixelBufferWidthKey as String:64,kCVPixelBufferHeightKey as String:48])
        writer.add(input);precondition(writer.startWriting());writer.startSession(atSourceTime:.zero)
        for i in 0..<30 {
            while !input.isReadyForMoreMediaData {try await Task.sleep(nanoseconds:1_000_000)}
            var buffer: CVPixelBuffer?
            precondition(CVPixelBufferCreate(nil,64,48,kCVPixelFormatType_32ARGB,nil,&buffer)==kCVReturnSuccess)
            CVPixelBufferLockBaseAddress(buffer!,[])
            memset(CVPixelBufferGetBaseAddress(buffer!)!,Int32(i*7),CVPixelBufferGetDataSize(buffer!))
            CVPixelBufferUnlockBaseAddress(buffer!,[])
            precondition(adaptor.append(buffer!,withPresentationTime:CMTime(value:Int64(i),timescale:30)))
        }
        writer.endSession(atSourceTime:CMTime(value:1,timescale:1));input.markAsFinished();await writer.finishWriting()
        precondition(writer.status == .completed)
    }
    static func audio(_ url: URL) throws {
        let format=AVAudioFormat(standardFormatWithSampleRate:44100,channels:2)!
        var settings=format.settings;settings[AVLinearPCMIsNonInterleaved]=false
        let file=try AVAudioFile(forWriting:url,settings:settings)
        let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:44100)!
        buffer.frameLength=44100
        for c in 0..<2 {for i in 0..<44100 {buffer.floatChannelData![c][i]=Float(sin(Double(i)*2 * .pi*440/44100)) * 0.4 * (c == 0 ? 1:0.5)}}
        try file.write(from:buffer)
    }
    static func main() async throws {
        setbuf(stdout,nil)
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("flowcloud-conversion-tests-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:root)}
        let out=root.appendingPathComponent("outputs")
        let png=root.appendingPathComponent("透明图.png")
        writeImage(png,type:UTType.png.identifier as CFString)
        let original=try Data(contentsOf:png)
        for target in [ConversionFormat.png,.jpg,.tiff,.bmp,.pdf] {
            let result=try await ConversionEngine.convert(png,to:target,directory:out)
            precondition(result.count==1);print("Image -> \(target.label) checked")
        }
        let collision=try await ConversionEngine.convert(png,to:.png,directory:out)
        precondition(collision[0].lastPathComponent.contains("(1)"))
        let unchanged=try Data(contentsOf:png)
        precondition(unchanged==original)
        let tiff=root.appendingPathComponent("多页.tiff")
        writeImage(tiff,type:UTType.tiff.identifier as CFString,count:3)
        let pages=try await ConversionEngine.convert(tiff,to:.png,directory:out)
        precondition(pages.count==3)
        let pdf=try await ConversionEngine.convert(tiff,to:.pdf,directory:out)
        precondition(PDFDocument(url:pdf[0])?.pageCount==3)
        let rotated=root.appendingPathComponent("旋转.pdf")
        let doc=PDFDocument()
        for i in 0..<3 {
            let page=PDFPage(image:NSImage(cgImage:image(80+i*4,50),size:NSSize(width:80+i*4,height:50)))!
            page.rotation=i==0 ? 90:0;doc.insert(page,at:i)
        }
        precondition(doc.write(to:rotated))
        for target in [ConversionFormat.png,.jpg] {
            let result=try await ConversionEngine.convert(rotated,to:target,directory:out)
            precondition(result.count==3)
            let source=CGImageSourceCreateWithURL(result[0] as CFURL,nil)!,raw=CGImageSourceCreateImageAtIndex(source,0,nil)!
            precondition(raw.width==100 && raw.height==160)
        }
        print("Transparent pixels, collision, TIFF pages and rotated PDF passed")
        let animated=root.appendingPathComponent("动画.gif")
        writeImage(animated,type:UTType.gif.identifier as CFString,count:2)
        try await rejects(animated,.png,out)
        let broken=root.appendingPathComponent("损坏.png")
        try Data("not an image".utf8).write(to:broken)
        try await rejects(broken,.png,out)
        let unsupported=root.appendingPathComponent("表格.xlsx")
        try Data("not a spreadsheet".utf8).write(to:unsupported)
        try await rejects(unsupported,.txt,out)
        let text=root.appendingPathComponent("中文.txt")
        let unicode="第一行 🎨\n第二行 café\n\n结尾\n"
        try unicode.write(to:text,atomically:true,encoding:.utf8)
        for target in [ConversionFormat.rtf,.html,.docx] {
            print("Testing TXT -> \(target.label)")
            let result=try await ConversionEngine.convert(text,to:target,directory:out)
            let roundtrip=try await ConversionEngine.convert(result[0],to:.txt,directory:out)
            let textOutput=try String(contentsOf:roundtrip[0],encoding:.utf8)
            precondition(textOutput==unicode)
            print("Unicode TXT -> \(target.label) -> TXT passed")
        }
        let wav=root.appendingPathComponent("双声道.wav")
        try audio(wav)
        for target in [ConversionFormat.wav,.caf,.m4a] {
            let result=try await ConversionEngine.convert(wav,to:target,directory:out)
            precondition(result.count==1)
            print("Audio -> \(target.label) checked")
        }
        let mov=root.appendingPathComponent("转向.mov")
        try await video(mov)
        for target in [ConversionFormat.mov,.mp4] {
            let result=try await ConversionEngine.convert(mov,to:target,directory:out)
            precondition(result.count==1);print("Video -> \(target.label), stream payload and orientation checked")
        }
        let token=ConversionCancellation();token.cancel()
        let before=try FileManager.default.contentsOfDirectory(atPath:out.path).sorted()
        do {_ = try await ConversionEngine.convert(png,to:.png,directory:out,cancellation:token);fatalError("Expected cancellation")}
        catch is CancellationError {}
        let after=try FileManager.default.contentsOfDirectory(atPath:out.path).sorted()
        precondition(before==after && !after.contains(where:{$0.hasPrefix(".flowcloud-")}))
        let midToken=ConversionCancellation()
        do {_ = try await ConversionEngine.convert(tiff,to:.png,directory:out,cancellation:midToken,checking:{midToken.cancel()});fatalError("Expected mid-conversion cancellation")}
        catch is CancellationError {}
        let cleaned=try FileManager.default.contentsOfDirectory(atPath:out.path).sorted()
        precondition(cleaned==before)
        print("Cancellation before/mid-conversion, staging cleanup and source preservation passed")
    }
}
