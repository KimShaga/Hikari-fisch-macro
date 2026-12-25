; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Include ..\shared\ReelWallRecovery.ahk
; Recorded positions and fake button edges only. No game, window or mouse.
OnError((e, *) => (FileAppend(e.Line " " e.Message " " e.Stack Chr(10), "*"), ExitApp(2)))

Check(ok, why) {
    if !ok
        throw Error(why)
}

Pinned(width := 0.323) => {barAddr:3, fishAddr:2, bar:width/2, width:width, fish:width+0.1}
Wanted() => {mode:"hold", inside:false, reason:"recover"}

; Replay as recorded up to the first intervention. Later samples cannot
; tell us how the game would have reacted to a newly dispatched button.
ReplayWall() {
    csv := FileRead(A_ScriptDir "\fixtures\reel-left-wall.csv", "UTF-8")
    state := ReelWallRecovery()
    seen := Map()
    first := Map()
    for i, line in StrSplit(Trim(csv," " Chr(10) Chr(13)), Chr(10), Chr(13)) {
        if i = 1
            continue
        f := StrSplit(line,",")
        key := f[1]
        if !seen.Has(key) {
            state.Reset()
            seen[key] := true
        }
        if first.Has(key)
            continue
        c := Pinned(Number(f[4]))
        c.bar := Number(f[3]), c.fish := Number(f[5])
        cmd := {mode:f[6], inside:Abs(c.fish-c.bar)<=c.width/2, reason:"trace"}
        out := state.Step(c,Number(f[2]),Integer(f[7]),cmd,c.fish)
        if out != cmd {
            Check(out.reason = "wall_rearm" && !out.inside, "Bad trace correction " key)
            first[key] := Number(f[2])
        }
    }
    Check(seen.Count = 4 && first.Count = 2 && first["stalled"] = 443.413 && first["pinned"] = 374.913,
        "Unexpected first intervention in left wall replay")
    FileAppend(Format("Wall replay {} segments, first corrections at {:.3f} and {:.3f} ms",
        seen.Count,first["stalled"],first["pinned"]) Chr(10), "*")
}

; Drop all button events until unlock. After the first successful new
; press allow 100 ms for the bar to visibly leave the wall.
RunLostPress(width, hz, delay, unlock) {
    c := Pinned(width), state := ReelWallRecovery(), cmd := Wanted()
    down := true, lastChange := -1000, acknowledged := -1, changes := 0, released := -1
    moved := false
    loop 1+5*hz {
        now := (A_Index-1)*1000/hz
        if acknowledged >= 0 && now-acknowledged >= 100
            c.bar := width/2+0.01
        out := state.Step(c,now,down,cmd,c.fish)
        if state.event && state.event.kind = "moved" {
            Check(state.event.attempt = changes//2 && state.event.stillMs >= 360, "Lost event data")
            moved := true
        }
        if (out.mode = "hold") = down || now-lastChange < delay
            continue
        changes++
        down := !down
        lastChange := now
        if !down {
            Check(out.reason = "wall_rearm" && now >= 360 && acknowledged < 0, "Early or unnecessary release")
            if released < 0
                Check(now < 360+1000/hz+0.01, "Late first pulse")
            released := now
        } else {
            Check(now-released >= 36, "Short rearm")
            if now >= unlock
                acknowledged := now
        }
    }
    expected := unlock = 0 ? 2 : unlock = 1000 ? 4 : 6
    Check(moved && down && acknowledged >= unlock && changes = expected, "Lost press " hz "/" delay "/" unlock)
}

TestWallGuards() {
    cmd := Wanted()
    for kind in ["inside","margin","right","middle","overshoot","full","empty","wrong","pwm",
        "pending","motion","bar","fish","width","clock","gap","brief"] {
        c := Pinned(), state := ReelWallRecovery(), requested := cmd
        waits := 0
        loop 101 {
            now := (A_Index-1)*20
            target := c.fish
            switch kind {
                case "inside": target := c.bar+0.01
                case "margin": target := c.width+0.003
                case "right": c.bar := 1-c.width/2
                case "middle": c.bar := c.width/2+0.03
                case "overshoot": c.bar := c.width/2-0.01
                case "full": c.bar := 0.5, c.width := 1, target := 1.03
                case "empty": c.bar := c.width := 0
                case "wrong": requested := {mode:"release"}
                case "pwm": requested := {mode:"pwm", duty:0.95}
                case "motion": c.bar := c.width/2+Mod(A_Index,40)*0.00009
                case "bar": c.barAddr := now//300
                case "fish": c.fishAddr := now//300
                case "width": c.width := Mod(now//300,2) ? 0.34 : 0.32, c.bar := c.width/2
                case "clock": now := Mod(now,340)
                case "gap": now := (A_Index-1)*151
                case "brief": target := Mod(now,360) = 340 ? c.bar : target
            }
            result := state.Step(c,now,kind != "pending",requested,target)
            Check(result = requested, "Unexpected intervention " kind)
            if state.event && state.event.kind = "input_wait"
                waits++
        }
        Check(waits = (kind = "pending" ? 1 : 0), "Pending input event " kind)
    }

    c := Pinned(), state := ReelWallRecovery()
    loop 36 {
        now := (A_Index-1)*20
        Check(state.Step(c,now,now>=360,cmd,c.fish) = cmd, "Wait counted as held")
    }
    Check(state.Step(c,720,true,cmd,c.fish).mode = "release", "No pulse after pending input")
    Check(state.Step(c,740,false,cmd,c.bar) = cmd && !state.attempts, "Target return did not cancel")
    Check(state.Step(c,760,false,cmd,c.fish) = cmd, "Stale resume")

    for dropped in [false,true] {
        state := ReelWallRecovery(), down := true
        attempts := timeouts := blocked := 0
        loop 501 {
            now := (A_Index-1)*20
            out := state.Step(c,now,down,cmd,c.fish)
            if !dropped
                down := out.mode = "hold"
            if state.event {
                switch state.event.kind {
                    case "rearm": attempts++
                    case "unresponsive": timeouts++
                    case "up_blocked": blocked++
                }
            }
        }
        Check(attempts = 3 && timeouts = 1 && blocked = (dropped ? 3 : 0) && down, "Retry limit")
    }
}

ReplayWall()
TestWallGuards()
cases := 0
for hz in [30,60,120,240] {
    for width in [0.08,0.2,0.323,0.4,0.75] {
        for delay in [0,80,165] {
            for unlock in [0,1000,2000] {
                RunLostPress(width,hz,delay,unlock)
                cases++
            }
        }
    }
}
FileAppend("Wall guards passed, " cases " simulated delayed/lost presses at 30-240 Hz" Chr(10), "*")
