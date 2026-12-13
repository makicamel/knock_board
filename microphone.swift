// Prints "microphone on" or "microphone off" when any microphone starts or
// stops being used, and again every few seconds. The daemon runs this and
// passes the lines to the board, which lights its dictation bar by them.
import CoreAudio
import Foundation

func property<T>(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope, count: Int, initial: T) -> [T] {
    var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout<T>.size * count)
    var values = [T](repeating: initial, count: count)
    guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &values) == noErr else { return [] }
    return Array(values.prefix(Int(size) / MemoryLayout<T>.size))
}

func propertySize(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> Int {
    var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(0)
    guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr else { return 0 }
    return Int(size)
}

func microphones() -> [AudioDeviceID] {
    let system = AudioObjectID(kAudioObjectSystemObject)
    let count = propertySize(system, kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal) / MemoryLayout<AudioDeviceID>.size
    let devices = property(system, kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal, count: count, initial: AudioDeviceID(0))
    return devices.filter { propertySize($0, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput) > 0 }
}

func inUse() -> Bool {
    microphones().contains { device in
        property(device, kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal, count: 1, initial: UInt32(0)).first == 1
    }
}

let secondsBetweenLooks = 0.3
let looksBetweenRepeats = 15
var last: Bool? = nil
var looks = 0
while true {
    let now = inUse()
    if now != last || looks % looksBetweenRepeats == 0 {
        print("microphone \(now ? "on" : "off")")
        fflush(stdout)
        last = now
    }
    looks += 1
    Thread.sleep(forTimeInterval: secondsBetweenLooks)
}
