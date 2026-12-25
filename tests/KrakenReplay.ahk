; SPDX-License-Identifier: AGPL-3.0-only
; Offline only. Run the actual single-bar controllers, substituting both
; input methods and all special rod HUD readers BEFORE the first update.
class KrakenReplay {
    static Button(down) {
        global Macro
        if Macro.isHolding != down {
            Macro.isHolding := down
            Macro.lastReelInputMs := Macro.reelSession.ctx.sampleAt
        }
    }

    static NoMarkers(owner, ctx, c, now) {
        if owner is NoiseformController
            owner.guide.Frame(c,0,now)
        else
            owner.guide.Frame(c,0)
        return owner.guide
    }

    ; Use the ordinary observation refresh path, including a missing
    ; Resilience reading. A species name does not require a points match.
    static Ordinary() {
        global Controller, Macro
        Macro := CreateFishingMacro()
        Macro.cycleEnabled := true
        Macro.phase := "FISHING"
        Controller := NormalFishingController()
        Macro.reelSession := s := ReplayFullBar(Controller)
        Macro.reelObservation := obs := KrakenObservation()
        c := s.sample
        c.bar := 0.2, c.fish := 0.5, c.width := 0.4
        cmd := {mode:"hold",reason:"recover"}
        for kind in ["The Kraken","Ancient Kraken","Kraken Koi","unreadable","stale reel",
            "new bar","new fish","stopped","complete","lost focus","not fishing"] {
            Controller.Reset()
            s.ctx.reel := 4
            c.barAddr := s.ctx.playerbar := 3
            c.fishAddr := s.ctx.fish := 2
            Macro.phase := "FISHING", Macro.cycleEnabled := true, Macro.completionReached := false
            Macro.isHolding := true
            s.owner := Controller
            obs.name := kind = "Ancient Kraken" || kind = "Kraken Koi" ? kind : "The Kraken"
            lock := kind = "Ancient Kraken" ? 1400 : 1000
            s.nextStatus := 0
            loop lock//20 + 2 {
                now := (A_Index-1)*20
                s.sampleAt := s.ctx.sampleAt := now
                if kind = "unreadable" && now >= lock
                    obs.name := ""
                s.PublishStatus()
                if now > lock {
                    switch kind {
                        case "stale reel": s.ctx.reel := 9
                        case "new bar": c.barAddr := s.ctx.playerbar := 8
                        case "new fish": c.fishAddr := s.ctx.fish := 7
                        case "stopped": Macro.cycleEnabled := false
                        case "complete": Macro.completionReached := true
                        case "lost focus": s.owner := 0
                        case "not fishing": Macro.phase := "DONE"
                    }
                }
                result := Controller.RecoverKraken(s.ctx,c,cmd,now)
                expected := (kind = "The Kraken" || kind = "Ancient Kraken") && now > lock
                if (result.reason = "kraken_rearm") != expected
                    throw Error("Ordinary reel " kind " at " now)
            }
            if kind = "unreadable" && (!obs.last || obs.live || Controller.kraken)
                throw Error("Reused the previous observation")
        }
        Macro.isHolding := false
        ProbeLog("Ordinary Kraken species, incomplete stats, ownership, interruption and replacement passed")
    }

    static Trace() {
        frames := []
        csv := FileRead(A_ScriptDir "\fixtures\masterline-ancient-kraken.csv", "UTF-8")
        for i, line in StrSplit(Trim(csv," " Chr(10) Chr(13)), Chr(10), Chr(13)) {
            if i = 1
                continue
            col := StrSplit(line,",")
            frames.Push({ms:Number(col[1]), bar:Number(col[2]), fish:Number(col[3]), width:Number(col[4]),
                mode:col[5], down:Integer(col[6]), estimated:Number(col[7])})
        }
        return frames
    }

    static Run(display, frames, mirror, stage := 14) {
        global Macro, Controller, ROD
        ROD := display
        Macro := CreateFishingMacro()
        Macro.rodState := ReplayRodState()
        Macro.cycleEnabled := true
        trial := ReplayTerminus(stage)
        trial.Equipment(TerminusSession.RodName(ROD), "None", Map("rodPoints",130))
        StartMacroCycle(trial)
        if !(Controller is NormalFishingController) || (display = "Noiseform" && !(Controller is NoiseformController))
            || (display = "Halibut Harpoon" && !(Controller is HalibutHarpoonController))
            throw Error("Wrong controller for " display)
        if !TrySyncIntoActiveCatchPhase({ready:true, phase:"FISHING"})
            throw Error("Could not enter replay")
        Macro.reelSession := s := ReplayFullBar(Controller)
        Controller.DefineProp("Hold", {Call:(owner) => KrakenReplay.Button(true)})
        Controller.DefineProp("Release", {Call:(owner) => KrakenReplay.Button(false)})
        if Controller is NoiseformController || Controller is HalibutHarpoonController
            Controller.DefineProp("PrepareGuide", {Call:KrakenReplay.NoMarkers.Bind(KrakenReplay)})
        events := []
        try {
            for f in frames {
                c := s.sample
                s.ctx.sampleAt := s.sampleAt := 1000+f.ms
                c.bar := mirror ? 1-f.bar : f.bar
                c.fish := mirror ? 1-f.fish : f.fish
                c.width := f.width
                before := Macro.isHolding
                Controller.Update(s.ctx)
                d := s.ctx.decision
                if stage = 14 && Abs(Controller.tracker.resilience-1.31) > 1e-6
                    throw Error("Resilience changed during recovery")
                if InStr(d.reason, "kraken_") && before != Macro.isHolding {
                    if f.ms < 1420 || !f.down || f.mode != "hold" || !d.HasOwnProp("inside") || d.inside
                        throw Error("Unexpected correction on " f.ms)
                    if (d.reason = "kraken_rearm") != (Macro.isHolding = mirror)
                        throw Error("Reversed the wrong button direction")
                    events.Push(Round(f.ms,3))
                }
            }
            if stage = 14 {
                if events.Length != 4 || events[1] > 1600 || events[2]-events[1] < KrakenRecovery.pulseMs
                    || events[3]-events[2] < KrakenRecovery.retryMs || Macro.isHolding = mirror
                    throw Error("Unexpected transitions for " display " mirror=" mirror " count=" events.Length
                        " first=" (events.Length ? events[1] : "none"))
            } else if events.Length || Controller.kraken
                throw Error("Wrong wave triggered recovery")
        } finally {
            ; The test never sent a button. Forget the fake bit before shutdown.
            Macro.isHolding := false
            StopMacroCycle()
        }
        return events
    }
}

class KrakenObservation extends ActiveReel {
    Read(ctx) => this.name = "" ? 0 : {species:this.name, mutation:"", kg:"", points:"", matches:0}
}

ProbeKrakenReplay() {
    global MAIN
    original := MAIN
    MAIN := MAIN.Clone()
    for name, value in GetFishingTuningPresetValues("general")
        MAIN[name] := value
    frames := KrakenReplay.Trace()
    if frames.Length != 46 || frames[-1].ms != 2718.823 || frames[-1].estimated < 0.1
        throw Error("Missing stuck bar recording")
    for display in ["Starforged Spirit Masterline Rod","Noiseform","Halibut Harpoon","Northstar Line"] {
        left := KrakenReplay.Run(display,frames,false)
        right := KrakenReplay.Run(display,frames,true)
        ProbeLog(display " Kraken trace rearm/resume ms, left " left[1] "/" left[2] ", mirrored " right[1] "/" right[2])
    }
    KrakenReplay.Run("Northstar Line",frames,false,13)
    KrakenReplay.Run("Northstar Line",frames,false,15)
    KrakenReplay.Ordinary()
    MAIN := original
}
