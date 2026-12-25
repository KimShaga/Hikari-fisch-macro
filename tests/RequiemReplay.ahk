; SPDX-License-Identifier: AGPL-3.0-only
; ProbeReel.ahk --requiem. Directly feed ordinary bar samples to the production
; controller. No casting, game window, clicks, cursor movement or live reads.
class RequiemReplayController extends RequiemController {
    edges := []
    Hold() => this.MockButton(true)
    Release() => this.MockButton(false)

    MockButton(down) {
        global Macro
        if down = Macro.isHolding
            return
        now := this.tracker.at
        if this.edges.Length && now-this.edges[-1] < 165
            throw Error("Short input interval at " now)
        Macro.isHolding := down
        Macro.lastReelInputMs := now
        this.edges.Push(now)
    }

    Frame(ms, bar, fish, width := 0.4) {
        global Macro
        s := Macro.reelSession, c := s.sample
        c.bar := bar, c.fish := fish, c.width := width
        s.ctx.sampleAt := s.sampleAt := ms
        if !s.NeedsControl(s.ctx)
            return ""
        this.Update(s.ctx)
        return s.ctx.decision.reason
    }
}

ProbeRequiemReplay() {
    global Macro, Controller, ROD, MAIN, USERPREFS, ReelGroup, ReelFishText, ReelStatText
    for label in ["Requiem","Starforged Spirit Requiem","<b>Hasty</b>" Chr(10) "REQUIEM"] {
        if !IsRequiemRodText(label) || ExtractPureRodName(label) != "Requiem"
            throw Error("Missed Requiem rod label")
    }
    for label in ["Requiem of the Husk","For Requiem","Requiem Core","NotRequiem","Requiemist"] {
        if IsRequiemRodText(label) || ExtractPureRodName(label) = "Requiem"
            throw Error("False Requiem match")
    }
    USERPREFS["reel_debug_enabled"] := USERPREFS["reel_debug_log"] := 0
    MAIN["cast_mode"] := "short", MAIN["cast_timeout_ms"] := 5000
    MAIN["shake_interval_ms"] := 39, MAIN["fishing_action_delay_ms"] := 0
    ReelGroup := {Text:""}, ReelFishText := {Value:""}, ReelStatText := {Value:""}
    Macro := CreateFishingMacro(), Macro.cycleEnabled := true
    Controller := owner := RequiemReplayController()
    ROD := "Requiem"
    InitializeCastCycle()
    if Macro.castThreshold != 2 || Macro.castWaitTimeoutMs != 5000 || Macro.shakingIntervalMs != 39
        throw Error("Lost custom casting settings")
    if !TrySyncIntoActiveCatchPhase({ready:true,phase:"FISHING"}) || !(Macro.reelObservation is ActiveReel)
        throw Error("Missing Requiem observation")
    ROD := "stale label"
    if EffectiveFishingActionDelayMs() != 165 || MAIN["fishing_action_delay_ms"] != 0
        throw Error("Requiem timing depends on hotbar text or changed settings")
    Macro.lastReelInputMs := ReelClockMs()
    if !FishingActionBlocked()
        throw Error("Missing dispatch guard")
    Macro.lastReelInputMs -= 200
    if FishingActionBlocked()
        throw Error("Dispatch still blocked after interval")
    Macro.lastReelInputMs := -1
    Macro.reelObservation := ReplayObservation()
    Macro.reelSession := s := ReplayFullBar(owner)
    s.sample.fishHalf := 0.005
    s.PublishStatus()
    if owner.Frame(100,0.5,0.5) != "requiem_bonus" || !Macro.isHolding
        || Abs(owner.tracker.resilience-1.2666)>1e-8
        throw Error("Missing covered press or fresh Resilience")
    USERPREFS["reel_debug_log"] := 1
    sample := ReelDebugExtrasFrom(owner)["normalSample"]
    USERPREFS["reel_debug_log"] := 0
    if !InStr(sample,"controlR=1.26660") || !InStr(sample,"rqWaitMs=0.00") || !InStr(sample,"rqRoom=0.")
        throw Error("Requiem diagnostics missing")
    UpdateMacroStatus("FISHING")
    if !InStr(ReelGroup.Text,"보너스 조준") || !InStr(ReelStatText.Value,"126.66")
        throw Error("Missing Requiem status")
    owner.Frame(120,0.5,0.501)
    if !owner.tracker.resilienceDelta || !owner.tracker.fishV || !Macro.isHolding
        throw Error("Stopped observing during interval")
    owner.Frame(260,0.5,0.5)
    if owner.tracker.resilience || owner.Frame(264.9,0.5,0.5) != "" || owner.edges.Length != 1
        throw Error("Stale reading or early transition")
    if owner.Frame(265,0.5,0.5) != "requiem_bonus" || Macro.isHolding || owner.edges.Length != 2
        throw Error("Static HUD missed release deadline")
    ; A missing frame or replaced GUI discards motion, never the input clock.
    s.sample.barAddr += 1
    if owner.Frame(290,0.5,0.95) != "requiem_wait" || owner.tracker.dt || Macro.isHolding
        throw Error("Replacement discarded cooldown")
    UpdateMacroStatus("FISHING")
    if !InStr(ReelGroup.Text,"물고기 추적")
        throw Error("Bonus indication survived losing the fish")
    owner.Frame(430,0.5,0.95)
    if !Macro.isHolding || owner.tracker.pulsing
        throw Error("Rightward recovery missing")
    owner.Frame(595,0.5,0.95)
    if !Macro.isHolding || owner.edges.Length != 3
        throw Error("Reversed away from an uncovered fish")
    owner.Frame(610,0.5,0.05)
    if Macro.isHolding || owner.edges.Length != 4
        throw Error("Failed to react to reversal")
    owner.Frame(1500,0.5,0.5)
    if owner.edges.Length != 5 || owner.tracker.dt
        throw Error("Long gap replayed overdue inputs")
    owner.Frame(1700,0.5,0.5,1)
    if Macro.isHolding || owner.tracker.pulsing
        throw Error("Full-width bar should release")
    ; Test both sides of generic wall recovery with the longer rod interval.
    owner.Reset()
    loop 36
        owner.Frame(2000+(A_Index-1)*20,0.2,0.85)
    ; The first command at 2000 is observed down at 2020. Recovery needs
    ; another 360 ms of continuous stillness before it can release.
    if owner.edges.Length != 9 || owner.edges[8] != 2380 || owner.edges[9] != 2560 || !Macro.isHolding
        throw Error("Wall recovery timing, edges=" owner.edges.Length " last=" owner.edges[-1])
    owner.Frame(3000,0.5,0.5,1)
    if Macro.isHolding || Macro.isHoldingRight
        throw Error("Replay ended with a held button")
    ; Center contact alone is insufficient if the indicator is clipped.
    ; When the bar is still centered but drifting fast, keep braking.
    for dir in [-1,1] {
        c := {bar:0.5,fish:0.5+dir*0.196,width:0.4,fishHalf:0.005}
        t := RequiemReel()
        down := dir>0
        wanted := {mode:down ? "hold" : "release",inside:true,reason:"track"}
        t.Step(c.bar,c.fish,c.width,100,down,MAIN)
        if t.Decide(c,wanted,down,-1) != wanted || t.room > 0
            throw Error("Clipped indicator authorized a bonus")
        c.fish := t.aim := 0.5
        t.barV := -dir*0.65
        if t.Decide(c,wanted,down,-1) != wanted || t.room > 0
            throw Error("Bonus overrode braking")
    }
    ; An old owner must not dispatch after a controller replacement.
    oldCount := owner.edges.Length
    Controller := NormalFishingController()
    s.sample.width := 0.4, s.ctx.sampleAt := 3500
    owner.Update(s.ctx)
    if owner.edges.Length != oldCount || Macro.isHolding
        throw Error("Stale controller sent input")
    ; No stale label may throttle another controller.
    ROD := "Requiem"
    if EffectiveFishingActionDelayMs() != 0
        throw Error("Delay leaked to an ordinary rod")
    ProbeLog("Requiem labels, profile, timing, live stats, GUI reset, coverage, turns and wall recovery passed")
}
