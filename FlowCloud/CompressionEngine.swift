import Foundation

enum CompressionEngine {
    static func compress(_ source:URL,image:Bool,directory:URL,cancellation:ConversionCancellation,checking:@escaping @Sendable ()->Void) throws -> [URL] {
        try cancellation.check()
        let values=try source.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard values.isRegularFile==true,values.isSymbolicLink != true,let size=values.fileSize,size>0,size<=2_000_000_000 else {throw ConversionFailure("请选择 2 GB 以内的非空普通文件")}
        let fm=FileManager.default,work=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:work,withIntermediateDirectories:true)
        defer {try? fm.removeItem(at:work)}
        let ext=image ? (source.pathExtension.lowercased()=="jpeg" ? "jpg":source.pathExtension.lowercased()):"zip"
        let output=work.appendingPathComponent("output."+ext)
        let resources=Bundle.main.resourceURL
        let script=ProcessInfo.processInfo.environment["FLOWCLOUD_COMPRESSION_WORKER"] ?? resources?.appendingPathComponent("Compression.py").path ?? ""
        let modules=ProcessInfo.processInfo.environment["FLOWCLOUD_OFFICE_MODULES"] ?? resources?.appendingPathComponent("ConversionPython").path ?? ""
        guard fm.fileExists(atPath:script),fm.fileExists(atPath:modules+"/PIL") else {throw ConversionFailure("压缩组件缺失，请安装完整新版流体云")}
        let log=work.appendingPathComponent("result.log");fm.createFile(atPath:log.path,contents:nil)
        let handle=try FileHandle(forWritingTo:log);defer {try? handle.close()}
        let process=Process();process.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
        process.arguments=[script,"--source",source.path,"--output",output.path,"--mode",image ? "image":"archive"]
        var env=ProcessInfo.processInfo.environment;env["PYTHONPATH"]=modules;env["PYTHONNOUSERSITE"]="1";env["PYTHONDONTWRITEBYTECODE"]="1"
        process.environment=env;process.standardOutput=handle;process.standardError=handle
        try process.run()
        let deadline=Date().addingTimeInterval(180)
        do {
            while process.isRunning {try cancellation.check();if Date()>deadline {throw ConversionFailure("压缩超时")};Thread.sleep(forTimeInterval:0.05)}
        } catch {process.terminate();process.waitUntilExit();throw error}
        process.waitUntilExit();try cancellation.check();checking()
        let line=String(decoding:try Data(contentsOf:log),as:UTF8.self).split(separator:"\n").last.map(String.init) ?? ""
        guard let json=try? JSONSerialization.jsonObject(with:Data(line.utf8)) as? [String:Any] else {throw ConversionFailure("压缩组件无法运行")}
        guard process.terminationStatus==0,json["ok"] as? Bool==true else {throw ConversionFailure(json["message"] as? String ?? "压缩校验失败")}
        guard let compressed=try output.resourceValues(forKeys:[.fileSizeKey]).fileSize,compressed>0,compressed<size else {throw ConversionFailure("在当前质量要求下无法进一步缩小，原文件已保留")}
        try fm.createDirectory(at:directory,withIntermediateDirectories:true)
        var index=0
        while true {
            try cancellation.check()
            let destination=directory.appendingPathComponent(source.deletingPathExtension().lastPathComponent+"-压缩"+(index==0 ? "":" (\(index))")+"."+ext)
            do {try fm.copyItem(at:output,to:destination)} catch {
                if (error as NSError).code==NSFileWriteFileExistsError {index+=1;continue};throw error
            }
            do {try cancellation.check();return [destination]} catch {try? fm.removeItem(at:destination);throw error}
        }
    }
}
