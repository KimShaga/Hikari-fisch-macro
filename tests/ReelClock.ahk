#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Include ..\shared\ReelClock.ahk

; No game connection, input or file writes. Exercise both timer paths.
for fallback in [false, true] {
    clock := ReelPacer()
    if fallback
        clock.Fallback()
    try {
        samples := "", start := prev := ReelClockMs()
        loop 1000 {
            clock.Wait()
            now := ReelClockMs()
            samples .= Format("{:.4f}|", now-prev)
            prev := now
        }
        values := StrSplit(Sort(RTrim(samples, "|"), "N D|"), "|")
        FileAppend(Format("{} avg={:.4f} median={} p95={} max={} ms", clock.backend,
            (prev-start)/1000, values[500], values[950], values[1000]) Chr(10), "*")
    } finally {
        clock.Close()
    }
    if clock.handle || clock.periodSet
        throw Error("Timer resources still open")
}
