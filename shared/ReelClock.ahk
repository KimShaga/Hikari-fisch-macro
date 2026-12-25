; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0

ReelClockMs() {
    static freq := 0
    if !freq
        DllCall("QueryPerformanceFrequency", "Int64*", &freq)
    counter := 0
    DllCall("QueryPerformanceCounter", "Int64*", &counter)
    return counter * 1000.0 / freq
}

; One owner per ordinary reel. Wait on the next deadline, never replay missed
; polls in a burst. Pump AHK hotkeys and timers on the script thread.
class ReelPacer {
    handle := 0
    periodSet := false
    backend := "high-resolution"
    static periodMs := 1.0

    __New() {
        try this.handle := DllCall("CreateWaitableTimerExW", "Ptr", 0, "Ptr", 0,
            "UInt", 2, "UInt", 0x100002, "Ptr")
        if !this.handle
            this.Fallback()
        this.deadline := ReelClockMs()
    }

    Fallback() {
        this.Close()
        this.backend := "sleep"
        try this.periodSet := DllCall("winmm\timeBeginPeriod", "UInt", 1) = 0
    }

    Wait() {
        Sleep(-1)
        now := ReelClockMs()
        this.deadline += ReelPacer.periodMs
        if (this.deadline <= now) {
            this.deadline := now
            return
        }
        if this.handle {
            due := -Max(1, Round((this.deadline - now) * 10000))
            if DllCall("SetWaitableTimer", "Ptr", this.handle, "Int64*", &due, "Int", 0,
                "Ptr", 0, "Ptr", 0, "Int", 0)
                && DllCall("WaitForSingleObject", "Ptr", this.handle, "UInt", 8, "UInt") = 0
                return
            this.Fallback()
        }
        DllCall("Sleep", "UInt", 1)
    }

    Close() {
        if this.handle {
            DllCall("CloseHandle", "Ptr", this.handle)
            this.handle := 0
        }
        if this.periodSet {
            DllCall("winmm\timeEndPeriod", "UInt", 1)
            this.periodSet := false
        }
    }

    __Delete() => this.Close()
}
