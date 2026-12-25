; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0

; A fling forces either direction for 1.4 s (Ancient) or 1 s (ordinary).
; https://fischipedia.org/wiki/Ancient_Kraken#Gameplay_Notes
; https://fischipedia.org/wiki/The_Kraken#Gameplay_Notes
; A dispatched button state does not tell us whether the game accepted it.
; Observe the raw bar edges: the velocity model still predicts thrust at rest.
class KrakenRecovery {
    static LockMs(species) {
        return species = "Ancient Kraken" ? 1400 : species = "The Kraken" ? 1000 : 0
    }
    static guardMs := 20
    static wallMs := 80
    static pulseMs := 24
    static retryMs := 320
    static wallGap := 0.004

    __New(duration) {
        this.duration := duration
        this.Reset()
    }

    Reset() {
        this.direction := 0
        this.since := this.edgeAt := this.previous := this.width := this.furthest := -1
        this.attempts := this.pulseUntil := this.retryAt := 0
    }

    ; Return an ordinary reel decision. No direct input, timer or sleep.
    ; Any change of target, decision, GUI, or foreground cancels the pulse.
    Step(c, now, held, decision) {
        dir := decision.mode = "hold" ? 1 : decision.mode = "release" ? -1 : 0
        if !dir || c.width <= 0 || c.width >= 0.999 {
            this.Reset()
            return decision
        }
        if dir != this.direction || now < this.previous || now - this.previous > 150
            || Abs(c.width - this.width) > 0.005 {
            this.Reset()
            this.direction := dir
            this.since := now
        }
        this.previous := now
        this.width := c.width
        half := c.width / 2
        margin := (dir > 0 ? c.bar : 1-c.bar) - half
        ; The player may already be steering this way before the fling.
        ; Do not spend the lock interval while that input is still working.
        ; Rebounds short of the old position must not restart the clock.
        if margin > KrakenRecovery.wallGap && margin > this.furthest + 0.001 {
            this.furthest := margin
            this.since := now
        }
        outside := (c.fish-c.bar)*dir > half + 0.005
        if !outside || margin < -0.002 || margin > KrakenRecovery.wallGap {
            this.edgeAt := -1
            this.pulseUntil := 0
            return decision
        }

        ; At a wall, wait for sustained evidence of a stall. A normal
        ; rebound or a bar already moving back toward the fish needs no help.
        if this.edgeAt < 0 || margin > this.edgeGap + 0.001 {
            this.edgeAt := now
            this.edgeGap := margin
        }
        this.edgeGap := Min(this.edgeGap, margin)
        wantDown := dir > 0
        if this.pulseUntil || (this.retryAt && held != wantDown) {
            if now < this.pulseUntil
                return this.Command(!wantDown, "kraken_rearm")
            ; A rod's action delay may still be blocking the return press.
            ; Keep the existing delay and give the dispatched input time to act.
            this.pulseUntil := 0
            this.retryAt := now + KrakenRecovery.retryMs
            return this.Command(wantDown, "kraken_resume")
        }
        if held != wantDown || now-this.since < this.duration + KrakenRecovery.guardMs
            || now-this.edgeAt < KrakenRecovery.wallMs || now < this.retryAt || this.attempts >= 2
            return decision

        ; Briefly change state so the existing Hold/Release path can deliver
        ; a fresh transition after unlock. One retry only if still pinned.
        this.attempts += 1
        this.pulseUntil := now + KrakenRecovery.pulseMs
        return this.Command(!wantDown, "kraken_rearm")
    }

    Command(down, reason) {
        return {mode: down ? "hold" : "release", duty: down ? 1.0 : 0.0, reason: reason, inside: false}
    }
}
