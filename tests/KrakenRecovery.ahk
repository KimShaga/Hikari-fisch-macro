; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Include ..\shared\KrakenRecovery.ahk
; Synthetic input states and bar positions only.
OnError((e, *) => (FileAppend(e.Line " " e.Message " " e.Stack Chr(10), "*"), ExitApp(2)))

Check(ok, why) {
    if !ok
        throw Error(why)
}

Pinned(direction, width := 0.4) {
    return {fish:0.5, bar:direction ? width/2 : 1-width/2, width:width}
}

Request(down) => {mode:down ? "hold" : "release", reason:"recover"}

; Model a game which swallows all transitions up to the unlock time.
; A working input makes the bar leave the wall before the retry deadline.
RunLock(duration, down, hz, ignoreFirst) {
    recovery := KrakenRecovery(duration)
    c := Pinned(down)
    desired := Request(down)
    held := down
    first := resumed := -1
    transitions := 0
    loop 1 + 4*hz {
        now := (A_Index-1)*1000/hz
        if resumed >= 0 && now - resumed > 50 && (!ignoreFirst || transitions >= 4)
            c.bar := 0.5
        cmd := recovery.Step(c, now, held, desired)
        if (cmd.mode = "hold") = held
            continue
        transitions++
        held := !held
        if held != down {
            Check(cmd.reason = "kraken_rearm" && now >= duration+20, "Early transition")
            if first < 0 {
                first := now
                Check(first < duration+20+1000/hz+0.01, "Late rearm")
            } else
                Check(now-resumed >= KrakenRecovery.retryMs, "Premature retry")
        } else {
            Check(cmd.reason = "kraken_resume" && now-first >= KrakenRecovery.pulseMs, "Short pulse")
            resumed := now
        }
    }
    Check(transitions = (ignoreFirst ? 4 : 2) && held = down, "Incorrect recovery count")
}

for name in ["Kraken Koi", "Christmas Ancient Kraken", "Kraken's Herald", "", "Frostwyrm"]
    Check(!KrakenRecovery.LockMs(name), "Unexpected species match " name)
Check(KrakenRecovery.LockMs("The Kraken") = 1000 && KrakenRecovery.LockMs("Ancient Kraken") = 1400,
    "Wrong lock interval")

for duration in [1000,1400] {
    for down in [true,false] {
        for hz in [30,60,120,240] {
            RunLock(duration,down,hz,false)
            RunLock(duration,down,hz,true)
        }
        desired := Request(down)
        for kind in ["inside", "mid-track", "opposite", "bounce", "pwm", "no input", "full", "edge jitter"] {
            state := KrakenRecovery(duration)
            c := Pinned(down)
            loop 301 {
                now := (A_Index-1)*10
                switch kind {
                    case "inside": c.fish := c.bar
                    case "mid-track": c.bar := down ? 0.26 : 0.74
                    case "opposite": c.fish := down ? 0.05 : 0.95
                    case "bounce": c.bar := Mod(now,100) < 60 ? (down ? 0.2 : 0.8) : (down ? 0.23 : 0.77)
                    case "full": c.width := 1
                    case "edge jitter": c.bar := (down ? 0.2 : 0.8) + (down ? 1 : -1)*Mod(now,60)*0.00006
                }
                cmd := kind = "pwm" ? {mode:"pwm",duty:0.5} : desired
                held := kind = "no input" ? !down : down
                Check(state.Step(c,now,held,cmd) = cmd, "False recovery on " kind)
            }
        }
        ; A correction underway before the attack must not consume both
        ; attempts inside the forced interval. Small rebounds are separate.
        state := KrakenRecovery(duration)
        c := Pinned(down)
        loop 41 {
            now := (A_Index-1)*20
            c.bar := down ? 0.24+now*0.00025 : 0.76-now*0.00025
            Check(state.Step(c,now,down,desired) = desired, "Working command rearmed")
        }
        c := Pinned(down)
        loop duration//20 {
            now += 20
            Check(state.Step(c,now,down,desired) = desired, "Pre-attack motion consumed lock")
        }
        Check(state.Step(c,now+20,down,desired).reason = "kraken_rearm", "Missed pre-existing command")
        for reset in ["direction","gap","clock","width","reset","pwm"] {
            state := KrakenRecovery(duration)
            c := Pinned(down)
            now := 0
            loop duration//20 + 1 {
                Check(state.Step(c,now,down,desired) = desired, "Unexpected early pulse")
                now += 20
            }
            switch reset {
                case "direction": state.Step(c,now-1,!down,Request(!down))
                case "gap": now += 160
                case "clock": now := 1
                case "width": c := Pinned(down,0.25)
                case "reset": state.Reset()
                case "pwm": state.Step(c,now-1,down,{mode:"pwm"})
            }
            Check(state.Step(c,now,down,desired) = desired && !state.attempts, "Stale recovery on " reset)
        }
        state := KrakenRecovery(duration)
        c := Pinned(down)
        loop 301 {
            now := (A_Index-1)*20
            if now < duration
                c.bar := down ? 0.26 : 0.74
            else
                c := Pinned(down)
            cmd := state.Step(c,now,down,desired)
            if now < duration + KrakenRecovery.wallMs
                Check(cmd = desired, "Wall wait ignored")
        }
        Check(state.attempts = 2 && cmd = desired, "Retry cap failed")

        ; Simulate a rod that cannot actually resume for 180 ms. The retry
        ; grace must start from the delivered transition, not its first request.
        state := KrakenRecovery(duration)
        loop (duration+520)//20+1 {
            now := (A_Index-1)*20
            held := now > duration+20 && now <= duration+200 ? !down : down
            cmd := state.Step(c,now,held,desired)
            if now >= duration+60 && now <= duration+200
                Check(cmd.reason = "kraken_resume", "Lost a delayed request")
            if now < duration+520
                Check(state.attempts < 2, "Retry ignored rod delay")
        }
        Check(state.attempts = 2, "No retry after delayed dispatch")
    }
}
FileAppend("Kraken locks, both directions, 30-240 Hz, bounded retries, rebounds and resets passed" Chr(10), "*")
