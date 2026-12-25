; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0

; Only the active single-bar reel owns this cache. Check the parent links on
; every poll so a recreated bar/GUI cannot inherit stale position history.
class ReelStream {
    ctx := 0
    visible := false
    progress := ""
    retryAt := 0
    sampleAt := 0
    sample := 0
    controlled := false
    nextStatus := 0
    nextDeep := 0

    __New(owner) {
        global H_PROCESS, RBLX_PID
        this.owner := owner
        this.process := H_PROCESS
        this.hwnd := GetRobloxGameHwnd()
        if !this.hwnd || WinGetPID("ahk_id " this.hwnd) != RBLX_PID
            this.hwnd := 0
    }

    OwnsReel() {
        global Macro, Controller
        return Macro.reelSession = this && Macro.cycleEnabled
            && Macro.phase = "FISHING" && Controller = this.owner
    }

    Current() {
        global H_PROCESS, g_GuiSizing
        return this.OwnsReel() && this.process && H_PROCESS = this.process
            && !(IsSet(g_GuiSizing) && g_GuiSizing)
            && this.hwnd && DllCall("GetForegroundWindow", "Ptr") = this.hwnd
    }

    Read() {
        global Macro
        this.controlled := false
        missing := !this.sample
        this.progress := "", this.sample := 0, this.visible := false
        now := this.readAt := ReelClockMs()
        c := this.ctx
        if c && (ReadParent(c.reel) != c.gui || ReadParent(c.bar) != c.reel
            || ReadParent(c.fish) != c.bar || ReadParent(c.playerbar) != c.bar
            || (c.progressBar && (ReadParent(c.progressBar) != c.progress || ReadParent(c.progress) != c.bar))) {
            c := this.ctx := 0
            this.retryAt := this.nextStatus := 0
        }
        ; An obsolete, hidden reel may keep every parent link intact.
        ; Look for its visible replacement while retaining the last progress
        ; source long enough to see a final update on the disappearing frame.
        ; A finished Terminus GUI can remain visible behind its successor.
        ; Prefer a playable, non-full bar during the handoff only.
        handoff := Macro.completionReached && Macro.HasOwnProp("terminus") && Macro.terminus
        if (missing || !c || !c.progressBar || handoff) && now >= this.retryAt {
            this.retryAt := now + 12
            if fresh := FindActiveReelContext(!!handoff) {
                ; Finding a late progress bar must not discard the last
                ; measurement or refresh its timestamp on every 12 ms retry.
                if c && c.gui = fresh.gui && c.reel = fresh.reel && c.bar = fresh.bar
                    && c.fish = fresh.fish && c.playerbar = fresh.playerbar {
                    if c.HasOwnProp("reelStats")
                        fresh.reelStats := c.reelStats
                } else
                    this.nextStatus := 0
                c := this.ctx := fresh
            }
        }
        if !c {
            this.sampleAt := ReelClockMs()
            return 0
        }
        ; A final progress update can accompany the frame that hides the GUI.
        if c.progressBar
            this.progress := ReadProgressBarPercent(c.progressBar)
        this.visible := IsReelGuiVisible(c.reel)
        c.sample := this.sample := this.visible ? ReadReelCenters(c) : 0
        if !c.sample
            c.reelStats := 0
        c.sampleAt := this.sampleAt := ReelClockMs()
        return c.sample ? c : 0
    }

    NeedsControl(ctx) {
        c := ctx.sample, t := this.owner.tracker
        if c.barAddr = this.owner.lastBar && c.fishAddr = this.owner.lastFish
            && !t.NeedsStep(c, ctx.sampleAt)
            return false
        this.controlled := true
        return true
    }

    ; Timer callbacks can be suspended under the long-running reel loop.
    ; Sample after applying control, and never replay overdue ticks in a burst.
    RecordDeep() {
        global g_DeepReelRecorder
        if !IsSet(g_DeepReelRecorder) || !(recorder := g_DeepReelRecorder)
            || this.sampleAt < this.nextDeep || !this.Current()
            return
        this.nextDeep := this.sampleAt + 10
        recorder.Poll(true)
    }

    ; Sample after applying control, on the UI clock only. Refresh does not
    ; depend on either debug option. A replacement GUI gets a fresh reading.
    PublishStatus() {
        global Macro
        if this.sampleAt < this.nextStatus
            return
        this.nextStatus := this.sampleAt + 100
        ctx := this.sample && !Macro.completionReached ? this.ctx : 0
        observation := Macro.reelObservation
        live := observation ? observation.Refresh(ctx) : 0
        if !this.Current()
            return
        ; Bind the reading to this GUI only. Never use the last logged catch.
        if this.ctx
            this.ctx.reelStats := ctx && live && live.matches >= 2 ? {points: live.points, at: this.sampleAt} : 0
        UpdateMacroStatus(GetMacroDisplayStatus(), "---",
            Macro.progressPercent = "" ? "---" : Macro.progressPercent "%")
    }
}

InterruptNormalReel(*) {
    global Macro
    if !IsSet(Macro) || !Macro
        return
    if Macro.HasOwnProp("terminus") && Macro.terminus {
        StopMacroCycle("OFF")
        return
    }
    if !Macro.reelSession
        return
    session := Macro.reelSession
    if session.OwnsReel() {
        Macro.cycleEnabled := false
        StopMacroCycle("OFF")
    }
    Macro.reelSession := 0
}

RunNormalReel(owner, observer := 0) {
    global Macro, Controller, g_DeepReelRecorder
    ; Do not suspend an unfinished dump under a nested control loop.
    if IsSet(g_DeepReelRecorder) && g_DeepReelRecorder && g_DeepReelRecorder.busy
        return
    if Macro.reelSession || !Macro.cycleEnabled || Macro.phase != "FISHING" || owner != Controller
        return
    session := ReelStream(owner)
    timer := ReelPacer()
    Macro.reelSession := session
    OnExit(InterruptNormalReel)
    try {
        while session.Current() {
            if observer && observer.Cancelled()
                break
            UpdateFishingPhase(session)
            if !session.OwnsReel()
                break
            if observer
                observer.Record(session, timer.backend)
            session.PublishStatus()
            session.RecordDeep()
            timer.Wait()
        }
    } finally {
        OnExit(InterruptNormalReel, 0)
        timer.Close()
        if Macro.reelSession = session
            InterruptNormalReel()
    }
}
