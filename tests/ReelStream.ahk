; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; Offline verification: fake parent links, frames and clock. No game or input.
#Include ..\shared\NormalReel.ahk
#Include ..\shared\ReelStream.ahk
#Include ReelProfile.ahk

OnError((e, *) => (FileAppend(e.Line " " e.Message " " e.Stack Chr(10), "*"), ExitApp(2)))
global Macro := {cycleEnabled: true, phase: "FISHING", isHolding: false,
    progressPercent: 25, completionReached: false, reelObservation: 0}
global Controller := {tracker: NormalReel(), lastFish: 0, lastBar: 0}
global H_PROCESS := 1, RBLX_PID := 0, now := 1000, finds := 0
global parents := Map(2,1,3,2,4,3,5,3,6,3,7,6,8,3), visible := true, progress := 25
global fish := 4, x := 0.6
class FakeStream extends ReelStream {
    __New(owner) => this.owner := owner
    Current() => this.OwnsReel()
}
class FakeObservation {
    reads := 0
    value := {points:126.66, matches:3}
    Refresh(ctx) {
        this.reads++
        this.fish := ctx ? ctx.fish : 0
        return ctx ? this.value : 0
    }
}
class ReelPacer {
}
ReelClockMs() => now
GetRobloxGameHwnd() => 0
global replacement := false
FindActiveReelContext(skipFull := false) {
    global finds
    finds++
    if replacement
        return {gui:1, reel:12, bar:13, fish:14, playerbar:15, progress:16, progressBar:17}
    return visible ? {gui:1, reel:2, bar:3, fish:fish, playerbar:5, progress:6, progressBar:7} : 0
}
ReadParent(n) => parents[n]
ReadProgressBarPercent(*) => progress
IsReelGuiVisible(id) => id = 12 || visible
ReadReelCenters(c) => {barAddr: c.playerbar, fishAddr: c.fish, bar: 0.5, fish: x, width: 1.0}
StopMacroCycle(*) => (Macro.phase := "OFF", Macro.reelSession := 0)
GetMacroDisplayStatus() => ""
UpdateMacroStatus(*) => 0
UpdateFishingPhase(*) => 0
ProbeLog(*) => 0
Check(ok, msg) {
    if !ok
        throw Error(msg)
}

class FakeDeep {
    calls := 0
    Poll(active) {
        Check(active, "Expected foreground reel collector")
        this.calls++
    }
}
for hz in [60, 120, 240] {
    g_DeepReelRecorder := FakeDeep()
    Macro.reelObservation := observation := FakeObservation()
    Macro.reelSession := s := FakeStream(Controller)
    recorder := ReelProfile(10000)
    Controller.tracker.Reset()
    count := finds := 0
    loop 1000 {
        now++
        x := 0.3 + Floor((A_Index-1)*hz/1000) * 0.001
        c := s.Read()
        if s.NeedsControl(c) {
            count++
            Controller.lastFish := c.fish
            Controller.lastBar := c.playerbar
            c.decision := Controller.tracker.Step(0.5, x, 1.0, now, false, Map())
        }
        recorder.Record(s, "fake")
        s.PublishStatus()
        s.RecordDeep()
    }
    Check(g_DeepReelRecorder.calls = 100, "Reel recorder cadence")
    Check(finds = 1 && count = hz, "Expected one step per rendered frame")
    Check(observation.reads = 10 && observation.fish = fish, "Metadata polling must stay at 10 Hz")
    Check(s.ctx.reelStats.points = 126.66 && s.ctx.reelStats.at = now - 99, "Missing timestamped measurement")
    Check(recorder.rows.Length = 1000, "Missing polls")
    for row in recorder.rows
        Check(StrSplit(row, ",").Length = 23, "Broken CSV schema")
    FileAppend(hz " Hz, polls=1000, steps=" count ", lookups=" finds Chr(10), "*")
}
now += 20
Check(s.NeedsControl(s.Read()), "No stationary heartbeat")
s.PublishStatus()
observation.value := {points: 75, matches: 1}
fish := 8, parents[4] := 0
Check(s.Read().fish = 8 && finds = 2, "Stale fish survived replacement")
Check(!s.ctx.HasOwnProp("reelStats"), "New GUI inherited a measurement")
s.PublishStatus()
Check(observation.fish = 8 && !s.ctx.reelStats, "Replacement must verify its own stat immediately")
observation.value := {points:0, matches:2}
now += 100
s.Read()
s.PublishStatus()
Check(s.ctx.reelStats && s.ctx.reelStats.points = 0, "Verified zero treated as unknown")
stamp := s.ctx.reelStats.at, reads := observation.reads
s.ctx.progressBar := 0
now += 13
s.Read()
s.PublishStatus()
Check(s.ctx.progressBar = 7 && s.ctx.reelStats.at = stamp && observation.reads = reads,
    "Late progress bar discarded or renewed a verified sample")
observation.value := 0
now += 100
s.Read()
s.PublishStatus()
Check(!s.ctx.reelStats, "Read failure must disable adjustment")
observation.value := {points:126.66, matches:3}
now += 100
s.Read()
s.PublishStatus()
Check(s.ctx.reelStats.points = 126.66, "Could not reacquire verified points")
visible := false, progress := 100
now += 1
Check(!s.Read() && s.progress = 100, "Missed hidden completion")
Check(!s.ctx.reelStats, "Hidden reel retained metadata until UI refresh")
now += 100
s.Read()
s.PublishStatus()
Check(!observation.fish, "Hidden reel must clear live values")
replacement := true, progress := 12
parents.Set(12,1,13,12,14,13,15,13,16,13,17,16)
now += 13
Check(s.Read().reel = 12 && s.progress = 12, "Hidden GUI blocked visible replacement")
Check(!s.ctx.HasOwnProp("reelStats"), "Replacement GUI inherited hidden stats")
; Both old and new reels remain visible with intact parents at the handoff.
replacement := false, visible := true, progress := 100, now += 20
Macro.terminus := {stage:1}
Macro.completionReached := true
Check(s.Read().reel = 2, "Completed visible GUI blocked next trial reel")
Macro.terminus := 0, Macro.completionReached := false
InterruptNormalReel()
Check(!s.Current() && !Macro.cycleEnabled, "Stale session after stop")
FileAppend("Cache, heartbeat, completion, interruption and profile schema passed" Chr(10), "*")
