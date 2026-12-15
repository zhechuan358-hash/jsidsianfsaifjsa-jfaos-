import SwiftUI
import ScreenCaptureKit
import AVFoundation

final class ScreenRecorder:NSObject,ObservableObject,SCRecordingOutputDelegate,SCStreamDelegate,NSApplicationDelegate {
    enum Phase {case idle,starting,recording,stopping}
    @Published private(set) var phase=Phase.idle
    var onFinish:((Result<URL,Error>)->Void)?
    private var session:UUID?
    private var stream:SCStream?
    private var output:SCRecordingOutput?
    private var file:URL?
    private var captureStarted=false
    private var stopInFlight=false
    private var quitting=false
    var active:Bool {phase != .idle}
    var clock:String {
        if phase == .starting {return "准备中"}
        if phase == .stopping {return "保存中"}
        let duration=output.map {CMTimeGetSeconds($0.recordedDuration)} ?? 0
        let seconds=duration.isFinite ? max(0,Int(duration)):0
        return String(format:"%02d:%02d",seconds/60,seconds%60)
    }
    func start(displayID:CGDirectDisplayID,directory:URL=FileManager.default.urls(for:.moviesDirectory,in:.userDomainMask)[0]) {
        guard !active else {return}
        let id=UUID();session=id;phase = .starting
        Task { @MainActor in
            do {
                let content=try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)
                guard session==id else {return}
                guard phase != .stopping else {complete(.failure(CancellationError()),id:id);return}
                guard let display=content.displays.first(where:{$0.displayID==displayID}) else {throw RecordingError("当前屏幕不可用，请重新开始录屏")}
                let excluded=content.applications.filter{$0.processID==ProcessInfo.processInfo.processIdentifier}
                let filter=SCContentFilter(display:display,excludingApplications:excluded,exceptingWindows:[])
                let configuration=SCStreamConfiguration()
                let scale=CGFloat(filter.pointPixelScale)
                configuration.width=max(2,Int(filter.contentRect.width*scale)/2*2)
                configuration.height=max(2,Int(filter.contentRect.height*scale)/2*2)
                configuration.minimumFrameInterval=CMTime(value:1,timescale:30)
                configuration.showsCursor=true
                configuration.capturesAudio=false
                try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
                let destination=directory.appendingPathComponent("FlowCloud-\(Int(Date().timeIntervalSince1970*1000)).mov")
                let recording=SCRecordingOutputConfiguration()
                recording.outputURL=destination;recording.outputFileType = .mov;recording.videoCodecType = .h264
                let writer=SCRecordingOutput(configuration:recording,delegate:self)
                let capture=SCStream(filter:filter,configuration:configuration,delegate:self)
                try capture.addRecordingOutput(writer)
                file=destination;output=writer;stream=capture
                try await capture.startCapture()
                guard session==id else {return}
                captureStarted=true
                if phase == .stopping {stopStream()}
            } catch {complete(.failure(error),id:id)}
        }
    }
    func stop() {
        guard active,phase != .stopping else {return}
        phase = .stopping
        if captureStarted {stopStream()}
    }
    private func stopStream() {
        guard !stopInFlight,let stream,let id=session else {return}
        stopInFlight=true
        Task { @MainActor in
            do {try await stream.stopCapture()}
            catch {complete(.failure(error),id:id)}
        }
    }
    private func complete(_ result:Result<URL,Error>,id:UUID) {
        guard session==id else {return}
        let previous=stream
        session=nil;stream=nil;output=nil;file=nil;captureStarted=false;stopInFlight=false;phase = .idle
        if case .failure=result,let previous {Task {try? await previous.stopCapture()}}
        onFinish?(result)
        if quitting {quitting=false;NSApp.reply(toApplicationShouldTerminate:true)}
    }
    func recordingOutputDidStartRecording(_ recordingOutput:SCRecordingOutput) {
        DispatchQueue.main.async { [self] in
            guard output===recordingOutput,phase == .starting else {return}
            phase = .recording
        }
    }
    func recordingOutput(_ recordingOutput:SCRecordingOutput,didFailWithError error:Error) {
        DispatchQueue.main.async { [self] in
            guard output===recordingOutput,let id=session else {return}
            complete(.failure(error),id:id)
        }
    }
    func recordingOutputDidFinishRecording(_ recordingOutput:SCRecordingOutput) {
        DispatchQueue.main.async { [self] in
            guard output===recordingOutput,let id=session,let file else {return}
            let size=(try? file.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
            if size>0,recordingOutput.recordedFileSize>0,CMTimeGetSeconds(recordingOutput.recordedDuration)>0 {
                complete(.success(file),id:id)
            } else {complete(.failure(RecordingError("未录到有效画面，请重新开始录屏")),id:id)}
        }
    }
    func stream(_ stream:SCStream,didStopWithError error:Error) {
        DispatchQueue.main.async { [self] in
            guard self.stream===stream,let id=session else {return}
            if (error as NSError).domain==SCStreamErrorDomain,(error as NSError).code==SCStreamError.Code.userStopped.rawValue {phase = .stopping}
            else {complete(.failure(error),id:id)}
        }
    }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        guard active else {return .terminateNow}
        quitting=true;stop();return .terminateLater
    }
}
private struct RecordingError:LocalizedError {
    let message:String
    init(_ message:String) {self.message=message}
    var errorDescription:String? {message}
}
struct RecordingClock:View {
    @ObservedObject var recorder:ScreenRecorder
    var body:some View {
        TimelineView(.periodic(from:.now,by:1)) {_ in Text(recorder.clock).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)}
    }
}
let screenRecorder=ScreenRecorder()
