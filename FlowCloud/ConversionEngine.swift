import Foundation
import ImageIO
import CoreImage
import PDFKit
@preconcurrency import AVFoundation
import UniformTypeIdentifiers
import CryptoKit
import CoreText

enum ConversionFormat: String, CaseIterable, Identifiable {
    case png, jpg, tiff, bmp, pdf, mov, mp4, m4a, wav, caf, txt, rtf, html, docx, xlsx, zip
    var id: String { rawValue }
    var label: String { rawValue.uppercased() }
    var imageType: CFString? {
        switch self {
        case .png: return UTType.png.identifier as CFString
        case .jpg: return UTType.jpeg.identifier as CFString
        case .tiff: return UTType.tiff.identifier as CFString
        case .bmp: return UTType.bmp.identifier as CFString
        default: return nil
        }
    }
}
enum ConversionKind {
    case image, pdf, video, audio, text, document, spreadsheet
    static func detect(_ url: URL) throws -> Self {
        let ext=url.pathExtension.lowercased()
        if ["png","jpg","jpeg","tif","tiff","bmp","gif","heic","heif","webp"].contains(ext) {return .image}
        if ext == "pdf" {return .pdf}
        if ["mov","mp4","m4v"].contains(ext) {return .video}
        if ["wav","caf","aif","aiff","mp3","m4a"].contains(ext) {return .audio}
        if ["docx","doc","odt","rtf"].contains(ext) {return .document}
        if ["xlsx","xls","ods"].contains(ext) {return .spreadsheet}
        if ["txt","html","htm"].contains(ext) {return .text}
        throw ConversionFailure("暂不支持此格式")
    }
    func targets(_ url: URL) -> [ConversionFormat] {
        switch self {
        case .image: return [.png,.jpg,.tiff,.bmp,.pdf]
        case .pdf: return [.docx,.xlsx,.png,.jpg]
        case .video: return [.mov,.mp4]
        case .audio: return [.wav,.caf,.m4a]
        case .text: return url.pathExtension.lowercased() == "txt" ? [.pdf,.rtf,.html,.docx] : [.pdf,.txt]
        case .document: return url.pathExtension.lowercased() == "docx" ? [.pdf,.xlsx,.txt] : [.pdf,.docx,.xlsx,.txt]
        case .spreadsheet: return [.pdf,.docx]
        }
    }
    func note(_ target: ConversionFormat) -> String {
        switch self {
        case .image: return target == .jpg ? "JPEG 有损 · 透明区域填白" : target == .bmp ? "透明区域填白 · 8 位 sRGB" : "保留全部静态页 · 8 位 sRGB"
        case .pdf:
            if target == .docx {return "可编辑 Word · 校验文字 · 复杂排版需复核"}
            if target == .xlsx {return "提取真实表格 · 保留来源页码 · 需复核表格结构"}
            return "逐页输出 · 144 dpi" + (target == .jpg ? " · JPEG 有损" : "")
        case .video: return "保留编码 · 仅换封装"
        case .audio: return target == .m4a ? "AAC 有损编码" : "保留解码采样 · Float32 PCM"
        case .text: return "保留文字 · 不保留原排版、图片和附件"
        case .document:
            if target == .pdf {return "保留 Office 排版 · 特殊字体和分页需复核"}
            if target == .xlsx {return "仅转换真实表格 · 正文和图片不转换"}
            return target == .txt ? "仅提取文字":"转为现代 Word 格式"
        case .spreadsheet: return target == .pdf ? "保留打印设置 · 校验公式和页面":"工作表转 Word 表格 · 公式保留计算值"
        }
    }
}
struct ConversionFailure: LocalizedError {
    let message: String
    init(_ message: String) {self.message=message}
    var errorDescription: String? {message}
}
final class ConversionCancellation: @unchecked Sendable {
    private let lock=NSLock()
    private var cancelled=false
    func cancel() {lock.lock();cancelled=true;lock.unlock()}
    func check() throws {
        lock.lock();let stopped=cancelled;lock.unlock()
        if stopped || Task.isCancelled {throw CancellationError()}
    }
}
private struct ExportCancellation: @unchecked Sendable {
    // AVFoundation allows cancelExport from a cancellation handler.
    let session: AVAssetExportSession
    func cancel() {session.cancelExport()}
}

enum ConversionEngine {
    // All outputs stay private until every page/stream has passed its check.
    static func convert(_ source: URL, to target: ConversionFormat, directory: URL,
                        cancellation: ConversionCancellation = ConversionCancellation(),
                        checking: @escaping @Sendable () -> Void = {},
                        warning: @escaping @Sendable (String) -> Void = {_ in}) async throws -> [URL] {
        try cancellation.check()
        let values=try source.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
        guard values.isRegularFile == true, let size=values.fileSize, size>0 else {throw ConversionFailure("请选择非空的普通文件")}
        guard size<=2_000_000_000 else {throw ConversionFailure("单个文件上限为 2 GB")}
        let kind=try ConversionKind.detect(source)
        guard kind.targets(source).contains(target) else {throw ConversionFailure("此文件不支持该输出格式")}
        let fm=FileManager.default
        try fm.createDirectory(at:directory,withIntermediateDirectories:true)
        let staging=directory.appendingPathComponent(".flowcloud-"+UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:staging,withIntermediateDirectories:false)
        defer {try? fm.removeItem(at:staging)}
        let base=String(source.deletingPathExtension().lastPathComponent.prefix(100))
        let output=staging.appendingPathComponent(base+"."+target.rawValue)
        let files: [URL]
        switch kind {
        case .document where target == .txt:
            try text(source,target:target,output:output,cancellation:cancellation,checking:checking);files=[output]
        case .document, .spreadsheet:
            try office(source,target:target,output:output,cancellation:cancellation,checking:checking,warning:warning);files=[output]
        case .pdf where target == .docx || target == .xlsx:
            try office(source,target:target,output:output,cancellation:cancellation,checking:checking,warning:warning);files=[output]
        case .image: files=try images(source,target:target,output:output,cancellation:cancellation,checking:checking)
        case .pdf: files=try pdf(source,target:target,output:output,cancellation:cancellation,checking:checking)
        case .text: try text(source,target:target,output:output,cancellation:cancellation,checking:checking);files=[output]
        case .audio where target == .wav || target == .caf:
            try pcm(source,output:output,cancellation:cancellation,checking:checking);files=[output]
        case .audio, .video:
            try await media(source,target:target,output:output,kind:kind,cancellation:cancellation,checking:checking);files=[output]
        }
        try cancellation.check()
        var published=[URL]()
        do {
            for file in files {
                try cancellation.check()
                let stem=file.deletingPathExtension().lastPathComponent
                var number=0
                while true {
                    let dest=directory.appendingPathComponent(stem+(number==0 ? "":" (\(number))")+"."+target.rawValue)
                    do {try fm.copyItem(at:file,to:dest);published.append(dest);break}
                    catch {
                        if (error as NSError).code == NSFileWriteFileExistsError {number+=1;continue}
                        throw error
                    }
                }
            }
            try cancellation.check()
            return published
        } catch {
            for file in published {try? fm.removeItem(at:file)}
            throw error
        }
    }
    private static func office(_ source: URL,target: ConversionFormat,output: URL,cancellation: ConversionCancellation,checking: @Sendable () -> Void,warning: @Sendable (String) -> Void) throws {
        let resources=Bundle.main.resourceURL
        let script=resources?.appendingPathComponent("OfficeConversion.py")
            ?? URL(fileURLWithPath:"/nonexistent")
        let scriptURL=ProcessInfo.processInfo.environment["FLOWCLOUD_OFFICE_WORKER"].map{URL(fileURLWithPath:$0)} ?? script
        let modules=ProcessInfo.processInfo.environment["FLOWCLOUD_OFFICE_MODULES"]
            ?? resources?.appendingPathComponent("ConversionPython").path ?? ""
        guard FileManager.default.fileExists(atPath:scriptURL.path),FileManager.default.fileExists(atPath:modules+"/pdf2docx") else {throw ConversionFailure("文档转换组件缺失，请安装完整新版流体云")}
        let log=output.deletingLastPathComponent().appendingPathComponent(UUID().uuidString+".log")
        FileManager.default.createFile(atPath:log.path,contents:nil)
        let handle=try FileHandle(forWritingTo:log)
        defer {try? handle.close();try? FileManager.default.removeItem(at:log)}
        let process=Process();process.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
        process.arguments=[scriptURL.path,"--source",source.path,"--target",target.rawValue,"--output",output.path]
        var environment=ProcessInfo.processInfo.environment
        environment["PYTHONPATH"]=modules;environment["PYTHONNOUSERSITE"]="1";environment["PYTHONDONTWRITEBYTECODE"]="1"
        process.environment=environment;process.standardOutput=handle;process.standardError=handle
        try process.run()
        let deadline=Date().addingTimeInterval(240)
        do {
            while process.isRunning {
                try cancellation.check()
                if Date()>deadline {throw ConversionFailure("文档转换超时")}
                Thread.sleep(forTimeInterval:0.04)
            }
        } catch {process.terminate();process.waitUntilExit();throw error}
        process.waitUntilExit();try cancellation.check();checking()
        let data=try Data(contentsOf:log)
        let line=String(decoding:data,as:UTF8.self).split(separator:"\n").last.map(String.init) ?? ""
        guard let json=try? JSONSerialization.jsonObject(with:Data(line.utf8)) as? [String:Any] else {throw ConversionFailure("文档转换组件无法运行，请检查本机 Python 环境")}
        guard process.terminationStatus==0,json["ok"] as? Bool == true else {throw ConversionFailure(json["message"] as? String ?? "文档转换失败")}
        guard let size=try output.resourceValues(forKeys:[.fileSizeKey]).fileSize,size>0 else {throw ConversionFailure("文档输出为空")}
        if let warnings=json["warnings"] as? [String],!warnings.isEmpty {warning(warnings.joined(separator:"\n"))}
    }
    private static func checkSize(_ image: CGImage) throws {
        guard image.width>0,image.height>0,image.width<=20000,image.height<=20000,
              image.width*image.height<=40_000_000 else {throw ConversionFailure("单页图片上限为 4000 万像素")}
    }
    private static func normalized(_ image: CGImage, orientation: Int = 1, matte: Bool = false) throws -> CGImage {
        try checkSize(image)
        guard image.bitsPerComponent<=8 else {throw ConversionFailure("暂不支持高位深图片，避免丢失精度")}
        let ci=CIImage(cgImage:image).oriented(forExifOrientation:Int32(orientation))
        guard let rendered=CIContext(options:[.workingColorSpace:CGColorSpace(name:CGColorSpace.sRGB)!])
            .createCGImage(ci,from:ci.extent,format:.RGBA8,colorSpace:CGColorSpace(name:CGColorSpace.sRGB)) else {throw ConversionFailure("图片无法解码")}
        guard let ctx=CGContext(data:nil,width:rendered.width,height:rendered.height,bitsPerComponent:8,bytesPerRow:rendered.width*4,
                               space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {throw ConversionFailure("图片内存不足")}
        if matte {ctx.setFillColor(CGColor(gray:1,alpha:1));ctx.fill(CGRect(x:0,y:0,width:rendered.width,height:rendered.height))}
        ctx.draw(rendered,in:CGRect(x:0,y:0,width:rendered.width,height:rendered.height))
        guard let result=ctx.makeImage() else {throw ConversionFailure("图片渲染失败")}
        return result
    }
    private static func writeImage(_ image: CGImage, target: ConversionFormat, output: URL) throws {
        guard let type=target.imageType,let dest=CGImageDestinationCreateWithURL(output as CFURL,type,1,nil) else {throw ConversionFailure("系统不支持该图片输出")}
        CGImageDestinationAddImage(dest,image,[kCGImageDestinationLossyCompressionQuality:0.95] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {throw ConversionFailure("图片写入失败")}
    }
    private static func verifyImage(_ output: URL, expected: CGImage, target: ConversionFormat) throws {
        guard let src=CGImageSourceCreateWithURL(output as CFURL,nil),CGImageSourceGetCount(src)==1,
              CGImageSourceGetType(src) as String? == target.imageType as String?,
              let image=CGImageSourceCreateImageAtIndex(src,0,nil),image.width==expected.width,image.height==expected.height else {throw ConversionFailure("输出图片格式或尺寸校验失败")}
        if target != .jpg {
            let actual=try normalized(image)
            guard let a=actual.dataProvider?.data,let b=expected.dataProvider?.data,(a as Data)==(b as Data) else {throw ConversionFailure("输出像素校验失败")}
        }
    }
    private static func images(_ source: URL,target: ConversionFormat,output: URL,cancellation: ConversionCancellation,checking: @Sendable () -> Void) throws -> [URL] {
        guard let src=CGImageSourceCreateWithURL(source as CFURL,nil) else {throw ConversionFailure("图片损坏或无法读取")}
        let count=CGImageSourceGetCount(src)
        guard (1...100).contains(count) else {throw ConversionFailure("图片页数需为 1–100")}
        if source.pathExtension.lowercased() == "gif" && count>1 {throw ConversionFailure("动画 GIF 暂不转换，避免丢帧")}
        // HEIF sequences and auxiliary image collections are not static TIFF pages.
        if count>1 && !(CGImageSourceGetType(src) as String? == UTType.tiff.identifier) {throw ConversionFailure("暂不支持此多帧图片，避免丢帧")}
        let document=PDFDocument()
        var files=[URL](),expectedSizes=[CGSize]()
        for index in 0..<count {
            try cancellation.check()
            guard let raw=CGImageSourceCreateImageAtIndex(src,index,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary) else {throw ConversionFailure("第 \(index+1) 页无法解码")}
            let props=CGImageSourceCopyPropertiesAtIndex(src,index,nil) as? [CFString:Any]
            let image=try normalized(raw,orientation:props?[kCGImagePropertyOrientation] as? Int ?? 1,matte:target == .jpg || target == .bmp)
            if target == .pdf {
                guard let page=PDFPage(image:NSImage(cgImage:image,size:NSSize(width:image.width,height:image.height))) else {throw ConversionFailure("PDF 页面生成失败")}
                document.insert(page,at:index);expectedSizes.append(CGSize(width:image.width,height:image.height))
            } else {
                let file=count==1 ? output:output.deletingPathExtension().appendingPathExtension("\(String(format:"%03d",index+1))."+target.rawValue)
                try writeImage(image,target:target,output:file)
                checking();try verifyImage(file,expected:image,target:target);files.append(file)
            }
        }
        if target == .pdf {
            guard document.write(to:output) else {throw ConversionFailure("PDF 写入失败")}
            checking()
            guard let result=PDFDocument(url:output),result.pageCount==count else {throw ConversionFailure("PDF 页数校验失败")}
            for i in 0..<count {
                guard let page=result.page(at:i),page.bounds(for:.mediaBox).size==expectedSizes[i] else {throw ConversionFailure("PDF 页面尺寸校验失败")}
                // Decode the page to ensure it contains renderable image content.
                _=try renderPDF(page.pageRef,cancellation:cancellation)
            }
            files=[output]
        }
        return files
    }
    private static func renderPDF(_ page: CGPDFPage?,cancellation: ConversionCancellation) throws -> CGImage {
        try cancellation.check()
        guard let page else {throw ConversionFailure("PDF 页面损坏")}
        let bounds=page.getBoxRect(.cropBox)
        let rotated=abs(page.rotationAngle)%180 == 90
        let width=ceil((rotated ? bounds.height:bounds.width)*2),height=ceil((rotated ? bounds.width:bounds.height)*2)
        guard width.isFinite,height.isFinite,width>0,height>0,width<=20000,height<=20000,width*height<=40_000_000 else {throw ConversionFailure("PDF 页面过大，无法安全渲染")}
        let w=Int(width),h=Int(height),rect=CGRect(x:0,y:0,width:w,height:h)
        guard let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {throw ConversionFailure("PDF 渲染内存不足")}
        ctx.setFillColor(CGColor(gray:1,alpha:1));ctx.fill(rect)
        ctx.concatenate(page.getDrawingTransform(.cropBox,rect:rect,rotate:0,preserveAspectRatio:true))
        ctx.drawPDFPage(page)
        guard let image=ctx.makeImage() else {throw ConversionFailure("PDF 渲染失败")}
        return image
    }
    private static func pdf(_ source: URL,target: ConversionFormat,output: URL,cancellation: ConversionCancellation,checking: @Sendable () -> Void) throws -> [URL] {
        guard let doc=PDFDocument(url:source),!doc.isLocked,doc.pageCount>0,doc.pageCount<=100 else {throw ConversionFailure("PDF 损坏、加密或超过 100 页")}
        var files=[URL]()
        for i in 0..<doc.pageCount {
            try cancellation.check()
            let image=try renderPDF(doc.page(at:i)?.pageRef,cancellation:cancellation)
            let file=output.deletingPathExtension().appendingPathExtension("\(String(format:"%03d",i+1))."+target.rawValue)
            try writeImage(image,target:target,output:file);checking()
            try verifyImage(file,expected:image,target:target);files.append(file)
        }
        return files
    }
    private static func textutil(_ args: [String], directory: URL,cancellation: ConversionCancellation) throws -> Data {
        let log=directory.appendingPathComponent(UUID().uuidString+".log")
        FileManager.default.createFile(atPath:log.path,contents:nil)
        let handle=try FileHandle(forWritingTo:log)
        defer {try? handle.close();try? FileManager.default.removeItem(at:log)}
        let process=Process();process.executableURL=URL(fileURLWithPath:"/usr/bin/textutil")
        process.arguments=["-noload","-nostore","-timeout","5"]+args
        process.standardOutput=handle;process.standardError=FileHandle.nullDevice
        try process.run()
        let deadline=Date().addingTimeInterval(60)
        do {
            while process.isRunning {
                try cancellation.check()
                if Date()>deadline {throw ConversionFailure("文档转换超时")}
                Thread.sleep(forTimeInterval:0.04)
            }
        } catch {process.terminate();process.waitUntilExit();throw error}
        process.waitUntilExit()
        guard process.terminationStatus==0 else {throw ConversionFailure("文档损坏或系统无法转换")}
        return try Data(contentsOf:log)
    }
    private static func text(_ source: URL,target: ConversionFormat,output: URL,cancellation: ConversionCancellation,checking: @Sendable () -> Void) throws {
        let dir=output.deletingLastPathComponent()
        let expected=try textutil(["-convert","txt","-encoding","UTF-8","-stdout",source.path],directory:dir,cancellation:cancellation)
        if target == .pdf {
            guard let value=String(data:expected,encoding:.utf8),!value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,value.utf16.count<=250_000 else {throw ConversionFailure("文字为空或超过 25 万字")}
            try textPDF(value,output:output,cancellation:cancellation,checking:checking);return
        }
        if target == .html {
            guard let value=String(data:expected,encoding:.utf8) else {throw ConversionFailure("文字编码无法读取")}
            let escaped=value.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;")
            try ("<!doctype html><html><head><meta charset=\"utf-8\"><title></title></head><body><pre>"+escaped+"</pre></body></html>").write(to:output,atomically:true,encoding:.utf8)
        } else {
            _=try textutil(["-convert",target.rawValue,"-encoding","UTF-8","-output",output.path,source.path],directory:dir,cancellation:cancellation)
        }
        checking()
        let actual=try textutil(["-convert","txt","-encoding","UTF-8","-stdout",output.path],directory:dir,cancellation:cancellation)
        guard expected==actual else {throw ConversionFailure("文字校验失败，未发布输出")}
    }
    private static func textPDF(_ text:String,output:URL,cancellation:ConversionCancellation,checking:@Sendable ()->Void) throws {
        let paragraph=NSMutableParagraphStyle();paragraph.lineSpacing=4
        let attributed=NSAttributedString(string:text,attributes:[.font:NSFont.systemFont(ofSize:12),.paragraphStyle:paragraph,.foregroundColor:NSColor.black])
        let framesetter=CTFramesetterCreateWithAttributedString(attributed)
        var box=CGRect(x:0,y:0,width:595,height:842)
        guard let context=CGContext(output as CFURL,mediaBox:&box,nil) else {throw ConversionFailure("PDF 无法创建")}
        var offset=0,pages=0
        while offset<attributed.length {
            try cancellation.check();guard pages<100 else {context.closePDF();throw ConversionFailure("文本超过 100 页")}
            let path=CGPath(rect:box.insetBy(dx:44,dy:44),transform:nil)
            let frame=CTFramesetterCreateFrame(framesetter,CFRange(location:offset,length:0),path,nil)
            let range=CTFrameGetVisibleStringRange(frame)
            guard range.length>0 else {context.closePDF();throw ConversionFailure("文本无法分页")}
            context.beginPDFPage(nil);CTFrameDraw(frame,context);context.endPDFPage()
            offset+=range.length;pages+=1
        }
        context.closePDF();checking()
        guard let document=PDFDocument(url:output),document.pageCount==pages else {throw ConversionFailure("PDF 页数校验失败")}
        func clean(_ value:String)->String {value.precomposedStringWithCanonicalMapping.filter{!$0.isWhitespace}}
        guard clean(document.string ?? "")==clean(text) else {throw ConversionFailure("PDF 文字完整性校验失败")}
    }
    private static func pcm(_ source: URL,output: URL,cancellation: ConversionCancellation,checking: @Sendable () -> Void) throws {
        let input=try AVAudioFile(forReading:source,commonFormat:.pcmFormatFloat32,interleaved:false)
        let format=input.processingFormat
        guard input.length>0,let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:8192) else {throw ConversionFailure("音频无法解码")}
        do {
            var settings=format.settings
            settings[AVLinearPCMIsNonInterleaved]=false
            let writer=try AVAudioFile(forWriting:output,settings:settings,commonFormat:.pcmFormatFloat32,interleaved:false)
            while input.framePosition<input.length {
                try cancellation.check();try input.read(into:buffer)
                guard buffer.frameLength>0 else {throw ConversionFailure("音频读取提前结束")}
                try writer.write(from:buffer)
            }
        }
        checking()
        let result=try AVAudioFile(forReading:output,commonFormat:.pcmFormatFloat32,interleaved:false)
        guard result.length==input.length,result.processingFormat.sampleRate==format.sampleRate,result.processingFormat.channelCount==format.channelCount,
              let other=AVAudioPCMBuffer(pcmFormat:result.processingFormat,frameCapacity:8192) else {throw ConversionFailure("音频帧数或采样格式校验失败")}
        input.framePosition=0
        while input.framePosition<input.length {
            try cancellation.check();try input.read(into:buffer);try result.read(into:other)
            guard buffer.frameLength>0,buffer.frameLength==other.frameLength,let a=buffer.floatChannelData,let b=other.floatChannelData else {throw ConversionFailure("音频采样读取失败")}
            for channel in 0..<Int(format.channelCount) {
                for frame in 0..<Int(buffer.frameLength) {
                    guard a[channel][frame].isFinite,b[channel][frame].isFinite,abs(a[channel][frame]-b[channel][frame])<=0.000001 else {throw ConversionFailure("音频采样校验失败")}
                }
            }
        }
    }
    private static func streamDigest(_ asset: AVAsset,track: AVAssetTrack,cancellation: ConversionCancellation) throws -> (Data,Int) {
        let reader=try AVAssetReader(asset:asset),out=AVAssetReaderTrackOutput(track:track,outputSettings:nil)
        out.alwaysCopiesSampleData=false
        guard reader.canAdd(out) else {throw ConversionFailure("媒体轨道无法校验")}
        reader.add(out)
        guard reader.startReading() else {throw ConversionFailure("媒体无法读取")}
        defer {reader.cancelReading()}
        var hash=SHA256(),count=0
        while let sample=out.copyNextSampleBuffer() {
            try cancellation.check()
            if CMSampleBufferGetNumSamples(sample)==0 {continue}
            guard let block=CMSampleBufferGetDataBuffer(sample) else {throw ConversionFailure("媒体采样缺失")}
            var data=Data(count:CMBlockBufferGetDataLength(block))
            let result=data.withUnsafeMutableBytes {bytes in
                CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:bytes.count,destination:bytes.baseAddress!)
            }
            guard result==kCMBlockBufferNoErr else {throw ConversionFailure("媒体采样读取失败")}
            hash.update(data:data);count+=CMSampleBufferGetNumSamples(sample)
        }
        guard reader.status == .completed,count>0 else {throw ConversionFailure("媒体流损坏或不完整")}
        return (Data(hash.finalize()),count)
    }
    private static func media(_ source: URL,target: ConversionFormat,output: URL,kind: ConversionKind,cancellation: ConversionCancellation,checking: @Sendable () -> Void) async throws {
        let original=AVURLAsset(url:source)
        let tracks=try await original.load(.tracks)
        let expected=tracks.filter{$0.mediaType == .video || $0.mediaType == .audio}
        guard !expected.isEmpty,kind != .video || expected.contains(where:{$0.mediaType == .video}) else {throw ConversionFailure("未找到有效媒体轨道")}
        if kind == .audio && tracks.contains(where:{$0.mediaType != .audio}) {throw ConversionFailure("包含额外轨道，暂不转换以避免丢失")}
        if kind == .video && tracks.count != expected.count {throw ConversionFailure("包含字幕或额外轨道，暂不转换以避免丢失")}
        let preset=target == .m4a ? AVAssetExportPresetAppleM4A:AVAssetExportPresetPassthrough
        guard let exporter=AVAssetExportSession(asset:original,presetName:preset) else {throw ConversionFailure("编码与目标格式不兼容")}
        let type: AVFileType=target == .mov ? .mov:target == .mp4 ? .mp4:.m4a
        guard exporter.supportedFileTypes.contains(type) else {throw ConversionFailure("编码与目标封装不兼容，未强制重编码")}
        try cancellation.check()
        let exportCancellation=ExportCancellation(session:exporter)
        try await withTaskCancellationHandler {try await exporter.export(to:output,as:type)} onCancel: {exportCancellation.cancel()}
        try cancellation.check();checking()
        let result=AVURLAsset(url:output),actual=try await result.load(.tracks)
        let d1=try await original.load(.duration).seconds,d2=try await result.load(.duration).seconds
        guard d1.isFinite,d2.isFinite,d1>0,abs(d1-d2)<=0.1,expected.count==actual.count else {throw ConversionFailure("媒体时长或轨道数量校验失败")}
        for (a,b) in zip(expected,actual) {
            try cancellation.check()
            guard a.mediaType==b.mediaType else {throw ConversionFailure("媒体轨道类型校验失败")}
            if a.mediaType == .video {
                let s1=try await a.load(.naturalSize),s2=try await b.load(.naturalSize)
                let t1=try await a.load(.preferredTransform),t2=try await b.load(.preferredTransform)
                guard s1==s2,t1==t2 else {throw ConversionFailure("视频尺寸或方向校验失败")}
            }
            if target != .m4a {
                let outputDigest=try streamDigest(result,track:b,cancellation:cancellation)
                let inputDigest=try streamDigest(original,track:a,cancellation:cancellation)
                guard inputDigest.0==outputDigest.0,inputDigest.1==outputDigest.1 else {throw ConversionFailure("媒体流内容校验失败")}
            }
        }
        if target == .m4a {
            let input=try AVAudioFile(forReading:source),file=try AVAudioFile(forReading:output)
            guard input.processingFormat.channelCount==file.processingFormat.channelCount,
                  input.processingFormat.sampleRate==file.processingFormat.sampleRate,
                  abs(Double(input.length-file.length)/input.processingFormat.sampleRate)<=0.1 else {throw ConversionFailure("音频声道或采样时长校验失败")}
            for decoded in [input,file] {
                guard decoded.length>0,let buffer=AVAudioPCMBuffer(pcmFormat:decoded.processingFormat,frameCapacity:8192) else {throw ConversionFailure("音频无法解码")}
                while decoded.framePosition<decoded.length {
                    try cancellation.check();try decoded.read(into:buffer)
                    guard buffer.frameLength>0 else {throw ConversionFailure("音频不完整")}
                }
            }
        }
    }
}
