// Prints "dictation on" or "dictation off" when dictation starts or stops,
// and again every few seconds. The daemon runs this and passes the lines to
// the board, which lights its dictation bar by them.
//
// While dictation is on, macOS shows its microphone mark in a floating window
// that belongs to the app in front. Whether a microphone is in use does not
// tell, because something keeps the built-in one open all the time.
import CoreGraphics
import Foundation

let floatingLayer = 3

func markShown() -> Bool {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return windows.contains { ($0[kCGWindowLayer as String] as? Int) == floatingLayer }
}

let secondsBetweenLooks = 0.2
let looksBetweenRepeats = 25
// The mark goes away for up to two seconds while words are being put in
let looksBeforeOff = 13
var reported: Bool? = nil
var missing = looksBeforeOff
var looks = 0
while true {
    missing = markShown() ? 0 : missing + 1
    let now = missing < looksBeforeOff
    if now != reported || looks % looksBetweenRepeats == 0 {
        print("dictation \(now ? "on" : "off")")
        fflush(stdout)
        reported = now
    }
    looks += 1
    Thread.sleep(forTimeInterval: secondsBetweenLooks)
}
