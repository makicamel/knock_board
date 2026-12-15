// Prints "dictation on" or "dictation off" when dictation starts or stops,
// and again every few seconds. The daemon runs this and passes the lines to
// the board, which lights its dictation bar by them.
//
// While dictation is on, corespeechd takes in sound from the microphone.
// Other processes keep the built-in microphone open all the time, so this
// looks at corespeechd alone. Needs macOS 14 or later
import CoreAudio
import Foundation

let speechBundleID = "com.apple.CoreSpeech"

func property<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T? {
    var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var value = initial
    var size = UInt32(MemoryLayout<T>.size)
    return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
}

func audioProcesses() -> [AudioObjectID] {
    let system = AudioObjectID(kAudioObjectSystemObject)
    var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
    var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &processes) == noErr else { return [] }
    return processes
}

func speechTakingInSound() -> Bool {
    audioProcesses().contains { process in
        (property(process, kAudioProcessPropertyBundleID, "" as CFString) as String?) == speechBundleID
            && property(process, kAudioProcessPropertyIsRunningInput, UInt32(0)) ?? 0 != 0
    }
}

// The daemon writes "cancel" here when macOS has skipped the start of
// dictation because of a request it wrongly thinks is still going on. The
// dictation process listens for this notification, and cancelling clears that
Thread.detachNewThread {
    while let line = readLine() {
        guard line == "cancel" else { continue }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("DictationIMObservationDoCancelListening"), object: nil, userInfo: nil, deliverImmediately: true)
    }
}

let secondsBetweenLooks = 0.2
let looksBetweenRepeats = 25
var reported: Bool? = nil
var looks = 0
while true {
    let now = speechTakingInSound()
    if now != reported || looks % looksBetweenRepeats == 0 {
        print("dictation \(now ? "on" : "off")")
        fflush(stdout)
        reported = now
    }
    looks += 1
    Thread.sleep(forTimeInterval: secondsBetweenLooks)
}
