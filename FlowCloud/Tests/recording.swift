
// This extension is appended to the recorder file only in the isolated test executable.
extension ScreenRecorder {
    func fixture(_ writer:SCRecordingOutput,file:URL) {
        session=UUID();output=writer;self.file=file;phase = .starting
    }
    func clearQuitFixture() {quitting=false}
}
let application=NSApplication.shared
let fixtureDirectory=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
func pump() {RunLoop.main.run(until:Date().addingTimeInterval(0.03))}
let recorder=ScreenRecorder()
var failures=0
recorder.onFinish={result in
    if case .failure=result {failures+=1} else {preconditionFailure("Empty recordings must never be reported as saved")}
}
func writer(_ name:String)->SCRecordingOutput {
    let configuration=SCRecordingOutputConfiguration()
    configuration.outputURL=fixtureDirectory.appendingPathComponent(name+".mov")
    return SCRecordingOutput(configuration:configuration,delegate:recorder)
}
let first=writer("first")
recorder.fixture(first,file:fixtureDirectory.appendingPathComponent("first.mov"))
precondition(recorder.phase == .starting && recorder.clock=="准备中")
recorder.recordingOutputDidStartRecording(first);pump()
precondition(recorder.phase == .recording && recorder.clock=="00:00")
recorder.stop();recorder.stop()
precondition(recorder.phase == .stopping && recorder.clock=="保存中")
recorder.recordingOutputDidStartRecording(first);pump()
precondition(recorder.phase == .stopping,"A delayed start callback must not undo a stop request")
recorder.recordingOutput(first,didFailWithError:NSError(domain:"fixture",code:1));pump()
precondition(recorder.phase == .idle && failures==1)
recorder.recordingOutput(first,didFailWithError:NSError(domain:"fixture",code:1));pump()
precondition(failures==1,"Completion must be delivered once")
let second=writer("second")
recorder.fixture(second,file:fixtureDirectory.appendingPathComponent("second.mov"))
recorder.recordingOutputDidStartRecording(first);recorder.recordingOutputDidFinishRecording(first);pump()
precondition(recorder.phase == .starting && failures==1,"An old output must not alter a new recording")
recorder.recordingOutputDidStartRecording(second);pump()
precondition(recorder.phase == .recording)
recorder.recordingOutputDidFinishRecording(second);pump()
precondition(recorder.phase == .idle && failures==2,"Empty or absent files must fail and restore controls")
let third=writer("third")
recorder.fixture(third,file:fixtureDirectory.appendingPathComponent("third.mov"))
precondition(recorder.applicationShouldTerminate(application) == .terminateLater)
precondition(recorder.phase == .stopping)
recorder.clearQuitFixture()
recorder.recordingOutput(third,didFailWithError:CancellationError());pump()
precondition(recorder.phase == .idle && failures==3)
precondition(recorder.applicationShouldTerminate(application) == .terminateNow)
print("Recording callbacks, repeated stop, stale output isolation, failed/empty output recovery and deferred quit passed")
