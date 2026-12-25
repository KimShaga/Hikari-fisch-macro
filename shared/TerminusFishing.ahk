; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#Include Terminus.ahk
#Include ReelObservation.ahk

class TerminusSession extends TerminusRun {
    reader := ActiveReel()
    live := 0
    paused := false
    nextBanner := 0
    oldBanner := ""
    result := ""

    ; Use the hotbar rod, not the stone the player may be holding to start.
    static RodName(display) {
        name := ReelResilience.Clean(RegExReplace(NormalizeRodDisplayText(display), "\s+", " "))
        if IsHalibutHarpoonRodText(name)
            return "Halibut Harpoon"
        if IsNoiseformRodText(name)
            return "Noiseform"
        if ReelResilience.tables["rod"].Has(name)
            return name
        best := ""
        for candidate in ReelResilience.tables["rod"] {
            if StrLen(candidate) > StrLen(best) && SubStr(name, -StrLen(candidate)-1) = " " candidate
                best := candidate
        }
        return best
    }

    Snapshot(rod) {
        snap := {rod: rod, hotbar: rod, bait: "", weather: "", statuses: []}
        try snap := ReelObservation.Capture(false)
        if snap.hotbar = ""
            snap.hotbar := rod
        for display in [snap.hotbar, rod, snap.rod] {
            if name := TerminusSession.RodName(display) {
                snap.rod := name
                break
            }
        }
        cards := {rod:"", bait:""}
        try cards := ReelObservation.CardStats(snap)
        this.Equipment(snap.rod, snap.bait, ReelObservation.Equipment(snap, cards).opts)
    }

    ; Keep ActiveReel's normal ownership and consistency checks intact.
    Refresh(ctx) {
        this.live := 0
        if ctx && !this.Waiting() {
            candidate := this.reader.Refresh(ctx)
            if candidate && candidate.species = this.Species() && candidate.matches >= 2
                this.live := candidate
        }
        this.Select(this.live)
        return this.live
    }

    ; Only scan visible result labels inside the two HUD announcement lists.
    ; Never use an interaction prompt or an old failed run as a stage signal.
    Banner() {
        gui := FindPlayerGui()
        if !gui
            return ""
        for root in [FindHudAnnouncementsRoot(gui), FindHudTopAnnouncementsRoot(gui)] {
            if !root
                continue
            queue := [root]
            loop 32 {
                if A_Index > queue.Length
                    break
                node := queue[A_Index]
                cls := ReadClassName(node)
                if cls = "TextBox" || (cls != "Folder" && !ReadGuiObjectVisible(node, cls))
                    continue
                if cls = "TextLabel" {
                    msg := Trim(StripGuiMarkup(ReadGuiText(node)))
                    if TerminusRun.Outcome(msg)
                        return msg
                }
                for child in ReadChildren(node) {
                    if queue.Length >= 32
                        break
                    queue.Push(child)
                }
            }
        }
        return ""
    }

    OutcomeAt(now) {
        if now < this.nextBanner
            return ""
        this.nextBanner := now + 250
        msg := this.Banner()
        if msg = this.oldBanner
            return ""
        this.oldBanner := msg
        return TerminusRun.Outcome(msg)
    }

    Log(event) {
        global APPDATA_DIR
        if !IsReelDebugLogEnabled()
            return
        text := FormatTime(, "yyyy-MM-dd HH:mm:ss") " | " event " | " this.Label()
            . " | base=" this.fishBase " | source=" this.source " | points=" ActiveReel.Decimal(this.points)
            . " | estimate=" ActiveReel.Decimal(this.estimate) " | skipped=" Trim(this.missing)
        try FileAppend(text "`r`n", APPDATA_DIR "\terminus.log", "UTF-8")
    }
}

StartTerminusMacro() {
    global Macro, ROD
    if Macro.cycleEnabled
        return false
    if IsBellonaRodText(ROD) || IsLullabyRodText(ROD) {
        Macro.terminusSummary := "이 낚싯대로는 Terminus 시련을 시작할 수 없습니다."
        UpdateMacroStatus("OFF")
        return false
    }
    try trial := TerminusSession(Macro.terminusStart)
    catch {
        Macro.terminusSummary := "시련 어종 또는 settings/resilience.tsv를 확인하세요."
        UpdateMacroStatus("OFF")
        return false
    }
    StopWindowUseClicker()
    try trial.Snapshot(ROD)
    try trial.oldBanner := trial.Banner()
    Macro.terminusSummary := ""
    Macro.cycleEnabled := true
    StartMacroCycle(trial)
    if Macro.terminus = trial
        StartMacroMouseTip("Terminus ON")
    return Macro.terminus = trial
}

; No casting, re-equipping, shake, totem or auto-charge between waves.
TickTerminus(trial) {
    global Macro, Controller, ROD, RBLX_PID
    if Macro.phase = "TERMINUS_WAIT" {
        hud := FishingHud.Scan(ROD, Macro.rodState.Sample(), false, false, true)
        if !Macro.cycleEnabled || Macro.terminus != trial || !hud.ready
            return
        if hud.phase != "FISHING" && hud.phase != "TRANQUILITY"
            return
        if !TrySyncIntoActiveCatchPhase(hud)
            return
        trial.seen := true
        Macro.reelObservation := trial
        trial.Log("start")
    }
    if Macro.phase = "FISHING" && Controller is NormalFishingController {
        RunNormalReel(Controller)
        return
    }
    if !RBLX_PID || !WinActive("ahk_pid " RBLX_PID) {
        StopMacroCycle("OFF")
        return
    }
    if Macro.phase = "TRANQUILITY"
        UpdateTranquilityPhase()
    else if Macro.phase = "FISHING"
        UpdateFishingPhase()
    if Macro.terminus = trial
        UpdateMacroStatus(GetMacroDisplayStatus(), "---", Macro.progressPercent = "" ? "---" : Macro.progressPercent "%")
}

; Called before the ordinary one-catch completion latch and lost-reel handling.
TerminusFrame(trial, ctx, progress, stream := 0) {
    global Macro, Controller
    now := stream ? stream.sampleAt : ReelClockMs()
    outcome := ""
    try outcome := trial.OutcomeAt(now)
    if Macro.terminus != trial || !Macro.cycleEnabled || (stream && !stream.Current())
        return false
    if outcome != "" {
        EndTerminus(trial, outcome)
        return false
    }
    if Controller is StellarwaveController && ctx && IsStellarwaveGimmickVisible(ctx)
        return true

    event := trial.Step(now, !!ctx, progress)
    if event = "finish" || event = "timeout" {
        EndTerminus(trial, event)
        return false
    }
    if event = "wait" {
        if !trial.paused {
            trial.paused := true
            ReleaseAllFishingMouse(true)
            Controller.Reset()
            trial.Log("waiting")
            trial.Refresh(0)
            if stream {
                stream.nextStatus := 0
                if stream.ctx
                    stream.ctx.reelStats := 0
            }
        }
        Macro.completionReached := trial.clearAt >= 0
        Macro.fishingLostAt := trial.gapAt >= 0 ? A_TickCount : 0
        return false
    }
    if event = "next" || trial.paused {
        ReleaseAllFishingMouse(true)
        PrepareCatchPhaseEntry()
        Macro.progressPercent := IsNumber(progress) ? Round(progress) : ""
        trial.paused := false
        if event = "next" {
            Macro.fishCaughtCount += 1
            trial.reader := ActiveReel()
            trial.Log("next")
        }
        trial.Refresh(0)
        if stream {
            stream.nextStatus := 0
            ctx.reelStats := 0
        }
    }
    return Macro.terminus = trial && Macro.cycleEnabled && !!ctx
}

EndTerminus(trial, outcome) {
    global Macro
    if Macro.terminus != trial
        return
    if outcome = "finish" {
        Macro.fishCaughtCount += TerminusRun.order.Length - trial.cleared
        trial.cleared := TerminusRun.order.Length
        trial.result := "시련 완료 · " trial.cleared "/" TerminusRun.order.Length
    } else if outcome = "failed" {
        Macro.fishLostCount += 1
        trial.result := "시련 실패 · " trial.Label()
    } else {
        trial.result := "릴 전환 시간 초과 · " trial.Label() " · 결과 미확인"
    }
    StopMacroCycle("OFF")
}
