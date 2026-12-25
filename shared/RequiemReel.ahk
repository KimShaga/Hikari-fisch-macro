; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0

; Both changes of LButton state can advance a covered fish. Once we switch,
; steering is committed for a full interval. Never queue a second edge.
; https://fischipedia.org/wiki/Requiem#Ability
class RequiemReel extends NormalReel {
    ; Existing rod setting. The wiki does not specify an exact safe interval.
    static intervalMs := 165

    Reset() {
        super.Reset()
        this.unlockAt := -1
        this.pulsing := false
        this.room := ""
    }

    ; A static HUD normally gets a 20 ms heartbeat. Also sample at the
    ; first eligible instant, without catching up on missed transitions.
    NeedsStep(c, now) => (this.unlockAt > this.at && now >= this.unlockAt) || super.NeedsStep(c, now)

    static ReadyAt(changedMs) => changedMs < 0 ? -1 : changedMs + RequiemReel.intervalMs

    ; Test an optional reversal through the next legal switch and braking.
    ; Positions and distances are fractions of the track, times are seconds.
    ReversalRoom(c, held) {
        half := c.width/2
        usable := half - (c.HasOwnProp("fishHalf") ? c.fishHalf : 0)
        dir := held ? -1 : 1
        lag := NormalReel.latency + Min(0.02, this.dt/2)
        h := RequiemReel.intervalMs/1000
        ; Integrate the fresh, linear part of NormalReel.Drive. The previous
        ; command is still in flight until the input reaches the game.
        v := this.barV + this.accel*lag
        x := c.bar + (this.barV+v)*lag/2
        ramp := (NormalReel.Drive(h)-NormalReel.Drive(0))/h
        a := dir*this.scale*NormalReel.Drive(0) - NormalReel.drag*v
        jerk := dir*this.scale*ramp
        endX := x + v*h + (a/2 + jerk*h/6)*h*h
        endV := v + (a + jerk*h/2)*h
        stop := endX + NormalReel.StopDistance(endV,this.scale) + endV*lag

        ; The actual indicator must fit now. Allow for motion during the
        ; lock, then compare the stopping position to the shared tracker aim
        ; (trajectory, verified Resilience and wall bounds).
        arc := this.trajectory
        travel := this.fishV*(lag+h)
        if arc.weight
            travel += arc.weight*(arc.Lead(c.fish,lag+h)-travel)
        nextFish := Max(0,Min(1,c.fish+travel))
        reserve := Min(0.04, Abs(this.fishV-this.trendV)*0.1 + this.lateMargin*Abs(v))
        return Min(usable-Abs(c.fish-c.bar), usable-Abs(nextFish-endX),
            usable*0.55-Abs(this.aim-stop), Min(endX,1-endX)-half) - reserve
    }

    ; The shared tracker still observes every frame during the cooldown.
    ; Only an actual dispatched input advances changedMs.
    Decide(c, wanted, held, changedMs) {
        this.unlockAt := RequiemReel.ReadyAt(changedMs)
        this.room := ""
        if !wanted.inside || c.width >= 0.999
            this.pulsing := false
        if this.at < this.unlockAt
            return this.Command(held, "requiem_wait", wanted.inside)
        if c.width >= 0.999
            return wanted
        if wanted.inside {
            this.room := this.ReversalRoom(c,held)
            this.pulsing := this.room > 0
            if this.pulsing
                return this.Command(!held, "requiem_bonus", true)
        }
        ; A PWM pulse shorter than the lock cannot be executed. Choose its
        ; dominant direction instead of accumulating debt for a later burst.
        if wanted.mode = "pwm"
            return this.Command(wanted.duty >= 0.5, wanted.reason, wanted.inside)
        return wanted
    }

    Command(down, reason, inside) => {mode:down ? "hold" : "release", duty:down ? 1.0 : 0.0,
        reason:reason, inside:inside}
}
