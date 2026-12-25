; SPDX-License-Identifier: AGPL-3.0-only
; Included only by ProbeReel --replay. Replace both mouse methods and
; every marker reader before the first update. Never activate a window.
; A center crossing on the same tick as a left-wall input correction.
class FairyWallHud extends BlackFairyHud {
    Sample(bar,track,at) {
        this.bar := bar, this.shown := true
        dx := (at-1370)/3
        return {offset:dx/504,dx:dx,span:504}
    }
}

class FairyWallReplay extends BlackFairyController {
    hud := FairyWallHud()
    taps := 0
    RightDown() => false
    TapRight() => this.taps++
    Confirm(ctx,session) => this.sweep.last
    PollResult(*) => 0
}

class WallReplay {
    static Guide(owner, ctx, c, now) {
        if owner is NoiseformController
            owner.guide.Frame(c,0,now)
        else
            owner.guide.Frame(c,owner.testMarker)
        return owner.guide
    }

    static Setup(owner, marker := 0) {
        global Macro, Controller, ROD
        Macro := CreateFishingMacro()
        Macro.cycleEnabled := true
        Macro.phase := "FISHING"
        Macro.isHolding := true
        Controller := owner
        ROD := Type(owner)
        owner.DefineProp("Hold", {Call:(o) => KrakenReplay.Button(true)})
        owner.DefineProp("Release", {Call:(o) => KrakenReplay.Button(false)})
        if owner is OppressorController || owner is HalibutHarpoonController || owner is NoiseformController {
            owner.testMarker := marker
            owner.DefineProp("PrepareGuide", {Call:WallReplay.Guide.Bind(WallReplay)})
        }
        Macro.reelSession := s := ReplayFullBar(owner)
        c := s.sample
        c.track := {x:572.46,y:853,w:775.1,h:31}
        c.fishHalf := 0.005
        c.bar := 0.16150, c.width := 0.323, c.fish := 0.46851
        if marker {
            ; A 2nd landing outside the right edge with the fish still inside.
            c.bar := 0.19750, c.width := 0.395, c.fish := 0.27638
            Macro.terminus := trial := ReplayTerminus(10)
            trial.Equipment("Oppressor","None",Map("rodPoints",130))
        }
        return s
    }

    static Run(owner, marker := 0) {
        global Macro
        s := this.Setup(owner,marker)
        changes := 0
        loop 27 {
            ms := (A_Index-1)*20
            s.ctx.sampleAt := s.sampleAt := now := 1000+ms
            if !marker
                s.ctx.reelStats := {points:126.66,at:now}
            if ms = 480
                s.sample.bar += 0.008
            before := Macro.isHolding
            if s.NeedsControl(s.ctx)
                owner.Update(s.ctx)
            points := marker ? Macro.terminus.estimate : 126.66
            if Abs(owner.tracker.resilience-points/100) > 1e-6 || Macro.isHoldingRight
                throw Error("Recovery disturbed stats or right button " Type(owner))
            if before != Macro.isHolding {
                d := s.ctx.decision
                if (changes = 0 && (ms != 360 || d.reason != "wall_rearm" || Macro.isHolding))
                    || (changes = 1 && (ms != 400 || d.reason != "wall_resume" || !Macro.isHolding))
                    || d.inside != !!marker
                    throw Error("Wrong wall transition " Type(owner) " " ms " " d.reason)
                changes++
            }
        }
        if changes != 2 || !Macro.isHolding || owner.wall
            throw Error("Recovery count " Type(owner) " " changes)
        if owner is FairyWallReplay && owner.taps != 1
            throw Error("Lost or repeated judgement during recovery")
        Macro.isHolding := false
    }

    static Targets() {
        c := {bar:0.2, width:0.4, fish:0.51, fishHalf:0.005}
        marker := {id:1, x:0.33, half:0.03, ready:false}
        opp := OppressorController(), noise := NoiseformController(), halibut := HalibutHarpoonController()
        for owner in [opp,noise,halibut] {
            g := owner.guide
            if owner = noise {
                g.zone := marker
                g.Plan(c)
                g.active := true
            } else
                g.Frame(c,marker)
            if owner.WallTarget(c,0) != c.fish
                throw Error("Ignored a jointly reachable fish " Type(owner))
        }
        c.fish := 0.93
        opp.guide.Frame(c,marker)
        noise.guide.Plan(c)
        halibut.guide.Frame(c,marker)
        if opp.WallTarget(c,0) != marker.x || noise.WallTarget(c,0) != marker.x
            || halibut.WallTarget(c,0) != c.fish
            throw Error("Wrong priority for separated targets")
        noise.guide.active := false
        if noise.WallTarget(c,0) != c.fish
            throw Error("Noiseform moved before departure")
    }

    static SpecialInputs() {
        global Macro
        ; Oppressor owns the entire stun and the first transition after it.
        owner := OppressorController(), s := this.Setup(owner)
        owner.missAt := 0
        req := {mode:"hold", reason:"recover", inside:false}
        events := ""
        loop 126 {
            ms := (A_Index-1)*20
            if ms = 2200
                s.sample.bar += 0.01
            out := owner.RecoverReel(s.ctx,s.sample,req,ms)
            if Macro.isHolding != (out.mode = "hold") {
                events .= ms "/" out.reason " "
                Macro.isHolding := !Macro.isHolding
            }
        }
        if events != "2080/parry_rearm 2120/parry_resume " || owner.wall
            throw Error("Overlapping post-miss recovery " events)

        ; The base controller's edge decision lacks an inside flag.
        ; For inverted reels a released physical button drives right.
        owner := FishingController(), s := this.Setup(owner)
        owner.DefineProp("IsInverted", {Call:(o) => true})
        Macro.isHolding := false
        req := {mode:"hold", reason:"edge_left"}
        loop 21 {
            ms := (A_Index-1)*20
            out := owner.RecoverWall(s.sample,req,ms,s.sample.fish)
            if (out.mode = "release") != (ms >= 360 && ms < 400)
                throw Error("Wrong inverted direction at " ms)
            Macro.isHolding := out.mode = "release"
        }
        if out.reason != "wall_resume" || out.inside || req.HasOwnProp("inside") || Macro.isHolding
            throw Error("Unexpected base controller button or decision mutation")
    }

    static Interruptions() {
        global Macro
        req := {mode:"hold", reason:"recover", inside:false}
        for kind in ["owner","complete","disabled","phase","new bar","new fish","stun","kraken","RButton"] {
            owner := kind = "stun" ? OppressorController() : NormalFishingController()
            s := this.Setup(owner)
            c := s.sample
            loop 35 {
                ms := (A_Index-1)*20
                if ms = 360 {
                    switch kind {
                        case "owner": s.owner := 0
                        case "complete": Macro.completionReached := true
                        case "disabled": Macro.cycleEnabled := false
                        case "phase": Macro.phase := "DONE"
                        case "new bar": c.barAddr := s.ctx.playerbar := 8
                        case "new fish": c.fishAddr := s.ctx.fish := 9
                        case "stun": owner.missAt := ms
                        case "kraken": Macro.terminus := ReplayTerminus(14)
                        case "RButton": owner.button := "RButton"
                    }
                }
                if owner.RecoverReel(s.ctx,c,req,ms) != req
                    throw Error("Interrupted recovery " kind " at " ms)
            }
        }
        Macro.isHolding := false
    }
}

ProbeWallReplay() {
    global MAIN, Macro, Controller, USERPREFS, APPDATA_DIR, ROD
    saved := MAIN, prefs := USERPREFS, oldRod := ROD, oldMacro := Macro, oldCtrl := Controller
    MAIN := MAIN.Clone()
    for name, value in GetFishingTuningPresetValues("general")
        MAIN[name] := value
    USERPREFS := Map("reel_debug_enabled",0, "reel_debug_log",0)
    if !InStr(APPDATA_DIR, A_Temp "\Hikari-Reel-Probe\")
        throw Error("Missing isolated test directory")
    path := APPDATA_DIR "\reel-wall.log"
    size := FileExist(path) ? FileGetSize(path) : 0
    try {
        WallReplay.Targets()
        WallReplay.SpecialInputs()
        WallReplay.Interruptions()
        for owner in [NormalFishingController(),NoiseformController(),HalibutHarpoonController(),OppressorController(),FairyWallReplay()]
            WallReplay.Run(owner)
        if FileExist(path) && FileGetSize(path) != size
            throw Error("Reel wall logging ran while disabled")
        USERPREFS["reel_debug_log"] := 1
        WallReplay.Run(OppressorController(), {id:1, x:0.58740, half:0.03, phase:"bounce", ready:false})
        if !FileExist(path) || FileGetSize(path) <= size
            throw Error("No new wall log with overlay disabled")
        lines := StrSplit(Trim(FileRead(path,"UTF-8"),Chr(13) Chr(10)),Chr(10),Chr(13))
        if lines.Length < 3 || !InStr(lines[-3],"event=rearm rod=OppressorController stage=10 attempt=1")
            || !InStr(lines[-3],"target=0.58740 held=1 keyDown=") || !InStr(lines[-3],"command=release")
            || !InStr(lines[-2],"event=resume") || !InStr(lines[-2],"command=hold")
            || !InStr(lines[-1],"event=moved rod=OppressorController stage=10 attempt=1 stillMs=480")
            throw Error("Incomplete wall log without overlay")
        ProbeLog("Wall replay passed for ordinary, Noiseform, Halibut, Oppressor, Black Fairy, 2nd landing, ownership and file-only logging")
    } finally {
        Macro.isHolding := false
        MAIN := saved, USERPREFS := prefs, ROD := oldRod, Macro := oldMacro, Controller := oldCtrl
    }
}
