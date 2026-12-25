; SPDX-License-Identifier: AGPL-3.0-only
; Included by ProbeReel --replay. Real controls are created but never shown.
; No process reads or simulated keys. Full-width samples never move the mouse.
class ReplayTerminus extends TerminusSession {
    notice := ""
    Banner() => this.notice

    Refresh(ctx) {
        this.reader := ReplayTrialReading(this)
        return super.Refresh(ctx)
    }
}

class ReplayTrialReading {
    __New(trial) => this.value := trial.HasOwnProp("reading") ? trial.reading : 0
    Refresh(ctx) => this.value
}

class TrialFrames extends ReplayFullBar {
    Poll(delta, progress, visible := true) {
        global Macro
        this.sampleAt += delta
        this.visible := visible
        this.sample := visible ? this.ctx.sample : 0
        this.ctx.sampleAt := this.sampleAt
        this.controlled := false
        this.progress := progress
        UpdateFishingPhase(this)
        if this.OwnsReel()
            this.PublishStatus()
        if Macro.isHolding || Macro.isHoldingRight
            throw Error("Full-width replay unexpectedly held a mouse button")
    }
}

ProbeTerminusReplay() {
    global Macro, Controller, ROD, TerminusCheck, TerminusStartList, TerminusStatusText
    global ReelStatText, ReelFishText, StatusText
    Macro := CreateFishingMacro()
    mg := Gui()
    AddTerminusControls(mg, "FFFFFF", "BBBBBB", "00BBFF")
    if TerminusCheck.Value || TerminusStartList.Enabled || TerminusStartList.Value != 1
        throw Error("Trial controls should default off")
    TerminusCheck.Value := 1
    ChangeTerminusOptions()
    TerminusStartList.Choose(14)
    ChangeTerminusOptions()
    if !Macro.terminusEnabled || !TerminusStartList.Enabled || Macro.terminusStart != 14
        || !InStr(TerminusStartList.Text, "Ancient Kraken")
        throw Error("Starting fish selection")
    TerminusStartList.Choose(1)
    ChangeTerminusOptions()
    for display in ["Starforged Spirit Halibut Harpoon","Starforged Spirit Oppressor","Starforged Spirit Black Fairy",
        "Noiseform","Northstar Line"] {
        ROD := display
        Macro.rodState := ReplayRodState()
        Macro.cycleEnabled := true
        Macro.fishCaughtCount := Macro.fishLostCount := 0
        trial := ReplayTerminus(Macro.terminusStart)
        snap := {rod:TerminusSession.RodName(ROD), hotbar:display, bait:"Obsidian-Bone",
            weather:"Clear", statuses:["Exalted"]}
        trial.Equipment(snap.rod, snap.bait, ReelObservation.Equipment(snap).opts)
        gear := display = "Noiseform" ? 130 : display = "Northstar Line" ? 90
            : display = "Starforged Spirit Oppressor" ? 115 : display = "Starforged Spirit Black Fairy" ? 108 : 136
        if gear = 136 || gear = 115 || gear = 108
            ROD := "Terminus"
        StartMacroCycle(trial)
        if Macro.phase != "TERMINUS_WAIT" || !Macro.cycleEnabled || Macro.terminus != trial
            || TerminusCheck.Enabled || TerminusStartList.Enabled || !InStr(StatusText.Value,"시련 대기")
            throw Error("Trial startup or lock failure")
        if (gear = 136 && !(Controller is HalibutHarpoonController)) || (gear = 130 && !(Controller is NoiseformController))
            || (gear = 115 && !(Controller is OppressorController))
            || (gear = 108 && !(Controller is BlackFairyController))
            throw Error("Wrong rod controller")
        if !TrySyncIntoActiveCatchPhase({ready:true,phase:"FISHING"})
            throw Error("No reel sync")
        Macro.reelSession := s := TrialFrames(Controller)
        ; Deliberately invalid geometry keeps HUD reads out of offline tests.
        s.sample.track := {w:0,h:0}
        loop 25 {
            i := A_Index
            if i = 1
                s.Poll(1,25)
            else {
                s.Poll(60,25)
                if s.controlled || trial.stage != i-1
                    throw Error("Early next stage")
                s.Poll(16,25)
            }
            expected := Max(0.2,(gear + ReelResilience.tables["fish"][TerminusRun.order[i]])/100)
            if trial.stage != i || Macro.fishCaughtCount != i-1 || !s.controlled || !s.Current()
                || Macro.completionReached || Controller.tracker.dt || Macro.fishLostCount
                throw Error("Stage reset/count " i)
            if Abs(Controller.tracker.resilience-expected)>1e-8 || trial.source != "estimate"
                || !InStr(ReelStatText.Value,"추정") || !InStr(ReelFishText.Value,trial.Species())
                throw Error("Wrong initial estimate " i " " display " " Controller.tracker.resilience " vs " expected)
            trial.reading := {species:trial.Species(), matches:3, points:126.66}
            s.Poll(105,48)
            s.Poll(20,60)
            if Abs(Controller.tracker.resilience-1.2666)>1e-8 || !InStr(ReelStatText.Value,"실측")
                throw Error("Verified reading missing")
            if i = 3 {
                s.Poll(5,"",false)
                s.Poll(300,60)
                if trial.stage != i || !s.controlled || Macro.fishLostCount
                    throw Error("Blink reset the trial")
            }
            s.Poll(100,99.6)
            if Macro.completionReached
                throw Error("Imported threshold used in trial")
            if Controller is OppressorController
                Controller.guide.taken := "previous", Controller.lastCue := {phase:"first"}
            if Controller is BlackFairyController
                Controller.sweep := BlackFairySweep(s.sampleAt), Controller.sweep.used := true
            s.Poll(10,100)
            if Controller is OppressorController && (Controller.guide.taken || Controller.lastCue)
                throw Error("Previous landing survived stage " i)
            if Controller is BlackFairyController && (Controller.sweep || Controller.hud.panel)
                throw Error("Previous judgement survived stage " i)
            if s.controlled || !Macro.completionReached || Controller.lastBar || trial.live || s.ctx.reelStats
                throw Error("Transition retained stale state")
            s.Poll(100,100)
            if Mod(i,2) = 0 {
                s.Poll(120,"",false)
                s.ctx.reel += 1
                s.ctx.fish := s.ctx.sample.fishAddr += 1
                s.ctx.playerbar := s.ctx.sample.barAddr += 1
            }
        }
        s.Poll(20,"",false)
        s.Poll(400,"",false)
        if Macro.phase != "OFF" || Macro.cycleEnabled || Macro.reelSession || Macro.terminus || Macro.reelObservation
            || Macro.fishCaughtCount != 25 || Macro.fishLostCount || !InStr(TerminusStatusText.Value,"25/25")
            || !TerminusCheck.Enabled || !TerminusStartList.Enabled
            throw Error("Trial did not finish cleanly")
        ProbeLog(display " Terminus replay passed, 25 stages without toggles")
    }
    ; The same controller must stop on an explicit failed result, manual
    ; interruption or a missing HUD without passing through the DONE recast.
    for end in ["failed", "timeout", "detach", "manual"] {
        Macro.cycleEnabled := true
        trial := ReplayTerminus(14)
        trial.oldBanner := trial.notice := "Terminus Challenge Failed. (13/25)"
        StartMacroCycle(trial)
        if end = "manual" {
            StopMacroCycle()
        } else {
            TrySyncIntoActiveCatchPhase({ready:true,phase:"FISHING"})
            Macro.reelSession := s := TrialFrames(Controller)
            s.Poll(10,45)
            if !s.Current()
                throw Error("Old banner ended a new trial")
            trial.notice := ""
            s.Poll(260,43)
            switch end {
                case "failed":
                    trial.notice := "Terminus Challenge Failed. (13/25)"
                    s.Poll(270,0,false)
                case "timeout":
                    s.Poll(20,"",false)
                    s.Poll(8100,"",false)
                case "detach":
                    InterruptNormalReel()
            }
        }
        MacroLoop()
        if Macro.phase != "OFF" || Macro.cycleEnabled || Macro.terminus || Macro.fishLostCount != 1
            || Macro.fishCaughtCount != 25 || !InStr(TerminusStatusText.Value, "Ancient Kraken")
            throw Error("Incorrect trial end " end)
    }
    TerminusCheck.Value := 0
    ChangeTerminusOptions()
    if Macro.terminusEnabled || TerminusStartList.Enabled || Macro.terminusSummary
        throw Error("Could not return to normal fishing")
    mg.Destroy()
    ProbeLog("Terminus controls, estimates, fresh measurements, stop, timeout and failure passed")
}
