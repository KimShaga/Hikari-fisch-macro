; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0

; A held rightward command can survive a lost press in the game's UI.
; Work only from observed edges. The velocity estimator predicts thrust
; even when the HUD has not moved. All times are on the reel sample clock.
class ReelWallRecovery {
    static stillMs := 360
    static releaseMs := 36
    static wallLimit := 0.004
    static drift := 0.0005
    static delays := [740, 1000, 700]

    __New() {
        this.Reset()
    }

    Reset() {
        this.since := this.previous := this.pulseAt := -1
        this.heldAt := this.waitAt := -1
        this.waitLogged := false
        this.attempts := this.retryAt := this.event := 0
    }

    static Candidate(c, wanted, target) {
        edge := c.bar - c.width/2
        return wanted.mode = "hold" && c.width > 0 && c.width < 0.999
            && edge >= -0.002 && edge <= ReelWallRecovery.wallLimit
            && target > c.bar+c.width/2+0.004 && target <= 1.05
    }

    Snapshot(kind, now) => {kind:kind, attempt:this.attempts, stillMs:now-this.since}

    ; No input is sent here. The ordinary controller owns the button,
    ; including its action delay, inversion, focus checks and shutdown.
    Step(c, now, down, wanted, target) {
        this.event := 0
        edge := c.bar - c.width/2
        if this.previous >= 0 && (now < this.previous || now-this.previous > 150
            || this.barId != c.barAddr || this.fishId != c.fishAddr || Abs(this.width-c.width)>0.015)
            this.Reset()
        if !ReelWallRecovery.Candidate(c, wanted, target) {
            if this.since >= 0 {
                kind := edge > ReelWallRecovery.wallLimit ? "moved" : "cancel"
                last := this.attempts || this.waitLogged ? this.Snapshot(kind, now) : 0
                this.Reset()
                this.event := last
            }
            return wanted
        }
        this.previous := now
        this.barId := c.barAddr, this.fishId := c.fishAddr, this.width := c.width
        if this.since < 0 {
            this.since := now
            this.minEdge := this.maxEdge := edge
        }
        this.minEdge := Min(this.minEdge,edge)
        this.maxEdge := Max(this.maxEdge,edge)
        if this.maxEdge-this.minEdge > ReelWallRecovery.drift {
            ; A bounce or slow acceleration interrupts continuous stillness.
            this.since := now
            this.minEdge := this.maxEdge := edge
            this.heldAt := this.waitAt := this.pulseAt := -1
        }

        if this.pulseAt >= 0 {
            if now-this.pulseAt < ReelWallRecovery.releaseMs
                return this.Command(false, c, wanted)
            this.pulseAt := -1
            this.retryAt := now+ReelWallRecovery.delays[this.attempts]
            this.event := this.Snapshot(down ? "up_blocked" : "resume", now)
            return this.Command(true, c, wanted)
        }

        ; A pending press gets a full observation window once dispatched.
        ; If the input path cannot press at all, diagnose it without forcing it.
        if !down {
            this.heldAt := -1
            if this.waitAt < 0
                this.waitAt := now
            if !this.waitLogged && now-this.waitAt >= ReelWallRecovery.stillMs {
                this.waitLogged := true
                this.event := this.Snapshot("input_wait", now)
            }
            return wanted
        }
        this.waitAt := -1
        if this.heldAt < 0
            this.heldAt := now
        if now-this.heldAt < ReelWallRecovery.stillMs || now < this.retryAt
            return wanted
        if this.attempts >= ReelWallRecovery.delays.Length {
            if this.retryAt {
                this.event := this.Snapshot("unresponsive", now)
                this.retryAt := 0
            }
            return wanted
        }
        this.attempts++
        this.heldAt := -1
        this.pulseAt := now
        this.event := this.Snapshot("rearm", now)
        return this.Command(false, c, wanted)
    }

    Command(hold, c, wanted) {
        inside := wanted.HasOwnProp("inside") ? wanted.inside : Abs(c.fish-c.bar) <= c.width/2
        return {mode:hold ? "hold" : "release", duty:hold ? 1.0 : 0.0,
            inside:inside, reason:hold ? "wall_resume" : "wall_rearm"}
    }
}
