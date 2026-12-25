; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#Include BlackFairyHud.ahk

; Soul Judgement is independent of the moving fish. Keep ordinary left
; input, Resilience, wall recovery and the trial's stage logic intact.
class BlackFairyController extends NormalFishingController {
    hud := BlackFairyHud()
    sweep := 0
    number := 0
    hiddenAt := -1
    nextSignal := 0
    signals := Map()
    status := ""
    resultUntil := 0

    Reset() {
        super.Reset()
        this.hud.Reset()
        this.sweep := this.number := this.nextSignal := this.resultUntil := 0
        this.hiddenAt := -1
        this.status := ""
        this.signals.Clear()
    }

    Label() {
        if this.resultUntil && ReelClockMs() < this.resultUntil
            return this.status = "hit" ? "심판 성공" : "심판 실패"
        if !this.sweep
            return "물고기 추적"
        return this.sweep.used ? "심판 판정 대기" : "칼 중앙 조준"
    }

    PrepareGuide(ctx, c, now) {
        ; No aim override. A disappearing effect must not stop the reel.
        try this.Judge(ctx,c,now)
        return 0
    }

    Judge(ctx, c, now) {
        if !c.HasOwnProp("track") || !c.track || c.track.w <= 0
            return
        s := this.hud.Sample(ctx.bar,c.track,now)
        if !this.hud.shown {
            if this.sweep {
                if this.hiddenAt < 0
                    this.hiddenAt := now
                this.PollResult(ctx,now)
                if now-this.hiddenAt >= 150 {
                    if this.status != "hit" && this.status != "fail"
                        this.Record("closed",now)
                    this.sweep := 0
                }
            }
            return
        }
        ; A slow poll may see only one hidden frame between two checks
        ; that reuse the same panel. A short flicker keeps the old latch.
        if this.hiddenAt >= 0 && now-this.hiddenAt >= 150
            this.sweep := 0
        this.hiddenAt := -1
        if !this.sweep {
            this.number++
            this.sweep := BlackFairySweep(now)
            this.status := "show"
            this.resultUntil := this.nextSignal := 0
            this.Record("show",now,s)
        }
        sweep := this.sweep
        if !sweep.used && this.RightDown() {
            sweep.used := true
            this.status := "manual"
            this.Record("manual",now,s)
        }
        ready := sweep.Observe(s,now)
        if this.status = "hit" || this.status = "fail"
            return
        ; A manual judgement can arrive between two polls. Check for its
        ; result again before deciding to send the single right-button tap.
        this.PollResult(ctx,now,ready)
        if ready && !sweep.used
            this.TryJudge(ctx,sweep,s)
    }

    PollResult(ctx, now, force := false) {
        if !this.sweep || (!force && now < this.nextSignal)
            return
        this.nextSignal := now+60
        current := BlackFairyHud.Signals(ctx.reel)
        for id, kind in current {
            if this.signals.Get(id,"") = kind || this.status = "hit" || this.status = "fail"
                continue
            this.sweep.used := true
            this.status := kind
            if kind = "hit" || kind = "fail"
                this.resultUntil := now+850
            this.Record(kind,now)
        }
        this.signals := current
    }

    ; Catch the notification on a fish-ending hit before a trial reset.
    FinalResult(ctx, now) {
        if this.hud.bar = ctx.bar && this.sweep
            try this.PollResult(ctx,now,true)
    }

    RightDown() => GetKeyState("RButton","P") || GetKeyState("RButton")
    TapRight() => Send("{Blind}{RButton}")

    Confirm(ctx, session) {
        if !IsMouseInRobloxClient(session.hwnd) || !IsReelGuiVisible(ctx.reel)
            || ReadParent(ctx.reel) != ctx.gui || ReadParent(ctx.bar) != ctx.reel
            || ReadParent(ctx.playerbar) != ctx.bar || ReadParent(ctx.fish) != ctx.bar
            return false
        c := ReadReelCenters(ctx)
        return c ? this.hud.Measure(c.track) : 0
    }

    TryJudge(ctx, sweep, s) {
        global Macro, Controller
        session := Macro.reelSession
        if !session || session.ctx != ctx || !session.Current() || Controller != this || this.sweep != sweep
            || sweep.used || Macro.completionReached || Macro.isHoldingRight || this.hud.bar != ctx.bar
            return false
        if !(live := this.Confirm(ctx,session)) || !sweep.Near(live)
            || Abs(live.offset-s.offset) > 0.035 || this.sweep != sweep || sweep.used
            || Macro.completionReached || Macro.isHoldingRight || Controller != this
            || session.ctx != ctx || !session.Current()
            return false
        ; Consume before dispatch so a reentrant or delayed frame cannot
        ; issue a second click. A physical press wins even on the last read.
        sweep.used := true
        if this.RightDown() {
            this.status := "manual"
            this.Record("manual",ReelClockMs(),live)
            return false
        }
        this.TapRight()
        this.status := "click"
        this.Record("click",ReelClockMs(),live)
        return true
    }

    Record(kind, now, s := 0) {
        global Macro, APPDATA_DIR
        if !IsReelDebugLogEnabled()
            return
        try {
            stage := Macro.terminus ? Macro.terminus.stage : 0
            line := FormatTime(,"yyyy-MM-dd HH:mm:ss.") SubStr(A_MSec+1000,2,3)
                . Format(" atMs={:.3f} event={} stage={} check={} ageMs={:.1f} progress={}",
                    now,kind,stage,this.number,now-this.sweep.start,Macro.progressPercent)
            if s
                line .= Format(" offset={:+.5f} dxPx={:+.1f} widthPx={:.1f}",s.offset,s.dx,s.span)
            FileAppend(line Chr(13) Chr(10),APPDATA_DIR "\black-fairy.log","UTF-8")
        }
    }
}
