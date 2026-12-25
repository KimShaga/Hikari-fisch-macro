; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#Include OppressorReel.ahk
#Include OppressorHud.ahk

; Ordinary single-bar control, with one independent Special Action per landing.
class OppressorController extends NormalFishingController {
    guide := OppressorGuide()
    hud := OppressorHud()
    lastCue := 0
    result := ""
    resultUntil := 0
    missAt := -1
    recovery := 0

    Reset() {
        super.Reset()
        this.guide.Reset()
        this.hud.Reset()
        this.lastCue := 0
        this.result := ""
        this.resultUntil := 0
        this.missAt := -1
        this.recovery := 0
    }

    Label() {
        g := this.guide
        if g.marker {
            phase := g.marker.phase = "first" ? "1차" : "2차"
            if g.mode = "done"
                return phase " 판정 대기"
            return phase (g.covered ? " 패링 대기" : " 착탄점 조준")
        }
        if this.result != "" && ReelClockMs() < this.resultUntil
            return this.result = "parry" ? "패링 성공" : "패링 실패"
        return "물고기 추적"
    }

    CaptureResult(c, now) {
        if this.hud.outcome = ""
            return
        this.result := this.hud.outcome
        this.resultUntil := now + 800
        this.missAt := this.result = "miss" ? now : -1
        this.recovery := 0
        this.Record(this.result, this.lastCue, c, now)
        this.lastCue := 0
    }

    ; A finishing parry may jump straight to 100%. Read only the outcome
    ; on that frame, even if the normal idle discovery throttle is active.
    FinalResult(ctx, now) {
        if this.hud.bar != ctx.bar || !ctx.sample
            return
        this.hud.nextScan := 0
        this.hud.Sample(ctx.bar, ctx.sample.track, now)
        this.CaptureResult(ctx.sample, now)
        this.guide.Frame(ctx.sample, 0)
    }

    PrepareGuide(ctx, c, now) {
        marker := this.hud.Sample(ctx.bar, c.track, now)
        this.CaptureResult(c, now)
        g := this.guide
        g.Frame(c, marker)
        if !marker
            return g
        this.lastCue := marker
        event := g.changed ? g.mode : ""
        if g.Pending() && marker.descending && marker.gap <= 1.25 && this.RightDown() {
            ; Respect a manual parry, including a held button at impact.
            g.Consume()
            event := "manual"
        } else if g.mode = "ready" && g.covered {
            if this.TryParry(ctx, marker, &fresh) {
                g.Consume()
                event := "click"
                now := ReelClockMs()
                c := fresh
            }
        }
        if event != ""
            this.Record(event, marker, c, now)
        return g
    }

    WallTarget(c, now) {
        ; The existing post-MISS guard owns its stun and rearm interval.
        if this.missAt >= 0 && now-this.missAt <= 5000
            return -1
        g := this.guide
        if !g.marker
            return c.fish
        return g.both ? Max(c.fish,g.marker.x) : g.marker.x
    }

    ; A missed parry can swallow a held input during the 2 s stun. Only
    ; reissue it after a confirmed MISS and a sustained wrong-wall stall.
    ; The fish-specific Kraken guard retains ownership during its attacks.
    RecoverReel(ctx, c, decision, now) {
        global Macro
        decision := super.RecoverReel(ctx, c, decision, now)
        if this.missAt < 0 || now-this.missAt < 2000
            return decision
        if now-this.missAt > 5000 || this.kraken || this.guide.marker
            || Macro.completionReached || !Macro.reelSession || !Macro.reelSession.Current() {
            this.recovery := 0
            this.missAt := -1
            return decision
        }
        if !this.recovery
            this.recovery := KrakenRecovery(0)
        fixed := this.recovery.Step(c, now, Macro.isHolding, decision)
        if fixed != decision {
            fixed.reason := fixed.reason = "kraken_rearm" ? "parry_rearm" : "parry_resume"
            if fixed.reason = "parry_resume" {
                this.missAt := -1
                this.Record("resume", 0, c, now)
            }
        }
        return fixed
    }

    RightDown() => GetKeyState("RButton", "P") || GetKeyState("RButton")

    ; Use a single down/up pair. No cursor movement, held-right state, timer
    ; or changes to the ordinary left-button PWM clock.
    TapRight() => Send("{Blind}{RButton}")

    Confirm(ctx, session, marker) {
        if !IsMouseInRobloxClient(session.hwnd) || !IsReelGuiVisible(ctx.reel)
            || ReadParent(ctx.reel) != ctx.gui || ReadParent(ctx.bar) != ctx.reel
            || ReadParent(ctx.playerbar) != ctx.bar || ReadParent(ctx.fish) != ctx.bar
            return 0
        c := ReadReelCenters(ctx)
        if !c || !(live := this.hud.Measure(c.track, ReelClockMs()))
            || live.id != marker.id || !live.ready || Abs(live.x-marker.x) > 0.01
            || !OppressorGuide.Covers(c, live.x)
            return 0
        return c
    }

    TryParry(ctx, marker, &fresh) {
        global Macro, Controller
        session := Macro.reelSession
        if !session || session.ctx != ctx || Controller != this || Macro.completionReached
            || Macro.isHoldingRight || !session.Current()
            return false
        try {
            if !(fresh := this.Confirm(ctx, session, marker))
                return false
            if Macro.completionReached || Macro.isHoldingRight || this.RightDown()
                || session.ctx != ctx || !session.Current()
                return false
            this.TapRight()
            return true
        }
        return false
    }

    Record(event, marker, c, now) {
        global APPDATA_DIR
        if !IsReelDebugLogEnabled()
            return
        try {
            line := FormatTime(, "yyyy-MM-dd HH:mm:ss.") SubStr(A_MSec+1000, 2, 3)
                . Format(" atMs={:.3f} event={} bar={:.5f} width={:.5f} fish={:.5f}",now,event,c.bar,c.width,c.fish)
            if marker
                line .= Format(" phase={} target={:.5f} ageMs={:.1f} gap={:.3f} marginPx={:.1f}",
                    marker.phase,marker.x,now-marker.at,marker.gap,(c.width/2-Abs(c.bar-marker.x))*c.track.w)
            FileAppend(line Chr(13) Chr(10), APPDATA_DIR "\oppressor-parry.log", "UTF-8")
        }
    }
}
