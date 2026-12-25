; SPDX-License-Identifier: AGPL-3.0-only
; Single-bar reel physics. All positions are fractions of the track and all
; velocities are track widths per second. No memory reads, input, or timers here.

; Within one movement the fish often approaches an unknown destination g
; exponentially: dx/dt = k (g-x). Fit POSITION rather than differentiating
; adjacent noisy pixels. With y=x-x0 and z=integral(y dt), the integrated
; equation is y = intercept + b*t - k*z. The destination is x0 + b/k.
; Centered running covariances keep both time and memory per tick constant.
class FishTrajectory {
    __New() {
        this.Reset()
    }

    Reset() {
        this.n := this.direction := this.quiet := 0
        this.elapsed := this.area := this.origin := 0.0
        this.meanT := this.meanY := this.meanZ := 0.0
        this.tt := this.ty := this.tz := this.yy := this.yz := this.zz := 0.0
        this.goal := -1.0
        this.rate := this.weight := this.noise := 0.0
    }

    ; Displacement only, never command a jump straight to the endpoint.
    Lead(x, seconds) => this.weight ? (this.goal - x) * (1 - Exp(-seconds * this.rate)) : 0.0

    Observe(prev, x, dt) {
        dx := x - prev
        if Abs(dx) < 0.0000001 {
            this.quiet += dt
            ; The saved traces round to 5 decimals. Near rest a single
            ; quantization step can take several otherwise healthy frames.
            slow := this.n && Abs(prev-this.origin) < 0.0007*this.elapsed
            if this.n && this.quiet >= (slow ? 0.25 : 0.075)
                this.Reset()
            return
        }
        if this.n {
            dt += this.quiet
            expected := this.Lead(prev, dt)
            ; Retargeting can be an acceleration in the SAME direction.
            ; Test the last prediction before the new position contaminates it.
            if dx * this.direction < 0 || (this.weight
                && Abs(dx - expected) > Max(0.00006, 4*this.noise, 0.65*Abs(expected))) {
                this.Reset()
            }
        }
        this.quiet := 0
        if !this.n {
            this.origin := prev
            this.direction := dx > 0 ? 1 : -1
            this.n := 1  ; first point is t=y=z=0
        }
        y := x - this.origin
        this.elapsed += dt
        this.area += (y - dx/2) * dt
        t := this.elapsed, z := this.area
        n := ++this.n
        a := t - this.meanT, b := y - this.meanY, c := z - this.meanZ
        this.meanT += a / n, this.meanY += b / n, this.meanZ += c / n
        this.tt += a * (t - this.meanT)
        this.ty += a * (y - this.meanY)
        this.tz += a * (z - this.meanZ)
        this.yy += b * (y - this.meanY)
        this.yz += b * (z - this.meanZ)
        this.zz += c * (z - this.meanZ)

        this.weight := 0.0
        if n < 6 || t < 0.10 || Abs(y) < 0.00035
            return
        ; Remove the linear time trend first. A straight line also fits with
        ; high R², but contains no information about a finite destination.
        slope := this.ty / this.tt
        linearErr := this.yy - this.ty * slope
        curvature := this.zz - this.tz**2 / this.tt
        if curvature <= 1e-16 || linearErr <= 1e-14
            return
        k := (slope * this.tz - this.yz) / curvature
        if k < 0.025 || k > 12 || k*t < 0.30
            return
        residual := Max(0.0, linearErr - k*k*curvature)
        quality := 1.0 - residual / linearErr
        if quality < 0.65 || residual > 0.002 * this.yy
            return
        goal := this.origin + slope/k + this.tz/this.tt
        if goal < 0 || goal > 1 || (goal-x)*this.direction <= 0
            return
        ; A smooth turn can fit earlier positions well even when the newest
        ; velocity has already dropped below what the curve predicts.
        predicted := (goal-x) * (Exp(k*dt)-1)
        if Abs(dx-predicted) > Max(0.00003, Abs(predicted)*0.40)
            return
        this.noise := Sqrt(residual / n)
        this.goal := goal
        this.rate := k
        this.weight := Min(1, (quality - 0.50) * 2, k*t*2, (n-4)/6)
    }
}

class NormalReel {
    ; Fits of inputEvents against rectBarN (tools/estimate_reel_*.py).
    ; A reversal starts a new force ramp after the dispatch delay.
    static latency := 0.012
    static drag := 0.56
    static barFilter := 0.055
    static fishFilter := 0.035
    static trendFilter := 0.110
    static driveRamp := 0.340
    trajectory := FishTrajectory()
    useTrajectory := true

    static Drive(age) => 0.15 + 1.56 * Min(1.0, Max(0.0, age / NormalReel.driveRamp))

    ; Approximate distance under a *fresh* opposite command. Integrating
    ; Drive(t) + drag * speed to rest gives d ~ 0.345 |v|^1.5 at scale 1.
    static StopDistance(v, scale) => 0.345 * v * Sqrt(Abs(v) / scale)

    ; Rendering and polling are independent. Coalesce split writes within
    ; 4 ms and retain a 20 ms heartbeat for PWM when the picture is static.
    NeedsStep(c, now) {
        dt := now - this.at
        return this.at < 0 || dt < 0 || dt >= 20 || c.width != this.width
            || (dt >= 4 && (c.bar != this.bar || c.fish != this.fish))
    }

    __New() {
        this.Reset()
    }

    Reset() {
        this.trajectory.Reset()
        this.aim := -1.0
        this.curveCorrection := 0.0
        this.resilience := this.resilienceDelta := this.horizon := 0.0
        this.at := -1
        this.dt := this.barV := this.fishV := this.trendV := this.peakSpeed := 0.0
        this.age := this.accel := 0.0
        this.lateMargin := 0.0
        this.scale := 1.0
        this.commands := []
        this.bounce := 0.60
        this.impacts := 0
        this.rebound := false
        this.ClearPush()
    }

    ClearPush() {
        this.runTime := this.runDrive := this.runDrag := 0.0
        this.runV := this.barV
    }

    ; Integrate issued transitions, including commands still in flight when
    ; the update interval is shorter than the estimated input latency.
    DriveImpulse(held, nowMs, changedMs) {
        if (held != this.prevHeld) {
            issued := (changedMs >= this.at && changedMs <= nowMs) ? changedMs : this.at
            this.commands.Push({at: issued + NormalReel.latency * 1000, sign: held ? 1 : -1})
            this.prevHeld := held
        }
        cursor := this.at
        impulse := 0.0
        while this.commands.Length && this.commands[1].at <= nowMs {
            edge := this.commands.RemoveAt(1)
            h := (edge.at - cursor) / 1000
            impulse += this.sign * NormalReel.Drive(this.age + h / 2) * h
            this.sign := edge.sign
            this.age := 0.0
            cursor := edge.at
        }
        h := (nowMs - cursor) / 1000
        impulse += this.sign * NormalReel.Drive(this.age + h / 2) * h
        this.age += h
        return impulse
    }

    ; During sustained motion, fit a bounded multiplier for this catch.
    ; Do not learn from impacts, pending reversals or long frame gaps.
    ObservePush(dt, impulse, oldV, clearance) {
        if (this.age < 0.10 || this.commands.Length || clearance < 0.018
            || this.rebound || dt > 0.080) {
            this.ClearPush()
            return
        }
        this.runTime += dt
        this.runDrive += impulse
        this.runDrag += NormalReel.drag * (oldV + this.barV) * dt / 2
        if (this.runTime >= 0.16) {
            ratio := (this.barV - this.runV + this.runDrag) / this.runDrive
            if (ratio > 0.2 && ratio < 2.5)
                this.scale += 0.25 * (Max(0.60, Min(1.60, ratio)) - this.scale)
            this.ClearPush()
        }
    }

    ; Measure outgoing speed from displacement in the first 80-150 ms
    ; after a hit. Remove post-impact thrust and drag before fitting e.
    ObserveWall(bar, half, oldV, dv, dt) {
        if (r := this.rebound) {
            r.elapsed += dt
            r.displacement += (r.deltaV + dv / 2) * dt
            r.deltaV += dv
            away := (bar - r.start) * r.dir
            if (dt > 0.08 || r.elapsed > 0.15 || away < -0.001 || Abs(half - r.half) > 0.001) {
                this.rebound := false
            } else if (r.elapsed >= 0.08) {
                ratio := (away - r.displacement * r.dir) / (r.elapsed * r.incoming)
                if (away > 0.003 && ratio >= 0.05 && ratio <= 1.05) {
                    this.bounce += 0.30 * (Min(1.0, ratio) - this.bounce)
                    this.impacts += 1
                }
                this.rebound := false
            }
            return
        }

        dir := bar < 0.5 ? 1 : -1
        gap := Min(bar, 1 - bar) - half
        incoming := -dir * oldV
        retreat := dir * (bar - this.bar)
        ; The nearest frame may be on either side of the actual collision.
        touched := gap >= -0.002 && gap <= 0.0015
        turned := retreat > 0.0008 && gap - retreat <= Min(0.014, incoming * dt)
        if (incoming > 0.14 && dt <= 0.08 && (touched || turned)) {
            this.barV := dir * incoming * this.bounce
            if (incoming >= 0.30 && Abs(half - this.width / 2) <= 0.001) {
                this.rebound := {dir: dir, start: bar, half: half, incoming: incoming,
                    elapsed: 0.0, deltaV: 0.0, displacement: 0.0}
            }
        } else if (gap < 0.002 && dir * this.barV < 0) {
            this.barV := 0.0
        }
    }

    Observe(bar, fish, half, dt, nowMs, held, changedMs) {
        ; A pattern of long updates costs more braking room. Let an isolated
        ; stall wear off over several good samples instead of a permanent bias.
        this.lateMargin := Min(0.22, Max(0, this.lateMargin - 0.25 * dt) + 2 * Max(0, dt - 0.055))
        oldV := this.barV
        impulse := this.DriveImpulse(held, nowMs, changedMs)
        dv := this.scale * impulse - NormalReel.drag * oldV * dt
        ; Position differences give the mean speed over the interval.
        ; Bring both that speed and the previous estimate to the current time.
        tau := NormalReel.barFilter
        this.barV := (bar - this.bar + tau * oldV + (tau + dt / 2) * dv) / (dt + tau)
        this.ObserveWall(bar, half, oldV, dv, dt)
        this.ObservePush(dt, impulse, oldV, Min(bar, 1 - bar) - half)
        this.accel := this.scale * this.sign * NormalReel.Drive(this.age) - NormalReel.drag * this.barV

        df := fish - this.fish
        if (Abs(df) > Max(0.12, 2.5 * dt)) {
            this.fishV := this.trendV := this.peakSpeed := 0.0
            this.trajectory.Reset()
        } else {
            if this.useTrajectory
                this.trajectory.Observe(this.fish, fish, dt)
            this.fishV := (df + NormalReel.fishFilter * this.fishV) / (dt + NormalReel.fishFilter)
            this.trendV := (df + NormalReel.trendFilter * this.trendV) / (dt + NormalReel.trendFilter)
            this.peakSpeed := Min(1.2, Max(Abs(this.trendV), this.peakSpeed - 0.20 * dt))
        }
    }

    ; Fischipedia / Resilience / Gameplay Effects sets timing and reach.
    ; Blend weights below are controller tuning. R does not change bar physics.
    MovementCorrection(fish, ahead, seconds, lag, v, half) {
        r := this.resilience, arc := this.trajectory
        age := arc.elapsed + arc.quiet
        durationScale := Max(0.1, Min(1.5, r))
        early := 1.3 * durationScale
        late := 3.5 * durationScale
        interval := 2.15 * r
        bound := Min(0.08, half/2)
        dir := arc.direction
        ; Until the filtered velocity and the new direction agree, keep
        ; the existing turn and braking signal intact.
        if !dir || this.fishV * dir <= 0
            return 0.0
        ; A long run can include multiple same-direction moves. Don't
        ; apply one move's distance budget to the entire run.
        if age > late
            return 0.0

        speed := Abs(this.fishV)
        ; Rest includes the braking distance. For slow targets use the
        ; matching stopping distance per unit speed as the lead time.
        horizon := Min(seconds, lag + 0.04 + 0.345 * Sqrt(speed / this.scale), early / 2)
        remaining := Max(0, Min(late, interval) - age)
        this.horizon := horizon := Min(horizon, 0.5 * (horizon + remaining))

        ; Keep observed motion authoritative even outside the usual range.
        span := 0.40 * Max(0.8, Min(1.2, r))
        left := arc.origin <= 0.05 && dir > 0
        reach := left ? 0.32 * Max(0.8, Min(1.4, r)) : span
        distance := Abs(fish - arc.origin)
        budget := Max(0, reach - distance)
        travel := speed * horizon
        if arc.weight
            travel += arc.weight * (Abs(arc.Lead(fish, horizon)) - travel)
        forecast := dir * Min(budget, travel)

        ; With little time beyond the 340 ms drive ramp, retain the original
        ; fast turn signal. Add lead early and fade it before the next roll.
        sustained := Max(0, Min(1, (2*r - NormalReel.driveRamp)/1.6))
        onset := Max(0, Min(1, (early - age)/durationScale))
        delta := sustained*(forecast-ahead) + (1-sustained)*0.60*onset*forecast
        ; Brake a long dash only if its curve was actually observed and a
        ; new move is plausible. The timer alone cannot reverse the bar.
        nearLimit := arc.weight * Max(0, Min(1, (distance/reach - 0.8)/0.35))
        window := Min(0.46, interval/2)
        risk := Max(0, Min(1, (window + age - interval)/(0.6*window)))
        delta := (1-nearLimit)*delta - nearLimit*(1-sustained)*risk*v*0.24

        ; Fast moves can reroll before the bar has time to turn. Only when
        ; safely inside, leave some room towards the middle of the next
        ; legal range. At the left edge the next move is always rightward.
        if risk && sustained < 1/3 && Abs(fish-this.bar) < 0.95*half && fish >= 0.03 && fish <= 0.90 {
            x := Max(0.03, Min(0.90, fish + forecast))
            bias := x <= 0.05 ? (0.09 + 0.32)/2 * Max(0.8, Min(1.4, r))
                : (Max(0.03-x, -span) + Min(0.90-x, span))/2
            delta += 0.5*(1-3*sustained)*risk*bias
        }
        ; Easing can be faster than the average of a full-range move.
        ; Fade the adjustment between 2x and 3x that speed, letting the
        ; original dash controller take over for unusually fast motion.
        speedRatio := this.peakSpeed * early / reach
        delta *= Max(0, Min(1, 3 - speedRatio))
        return Max(-bound, Min(bound, delta))
    }

    Step(bar, fish, width, nowMs, held, tuning, changedMs := -1, points := "", guide := 0) {
        half := width * 0.5
        dt := (nowMs - this.at) * 0.001
        if (this.at < 0 || dt <= 0 || dt > 0.18 || Abs(width - this.width) > 0.005
            || Abs(bar - this.bar) > Max(0.12, 2.5 * dt)) {
            this.Reset()
            this.prevHeld := held
            this.sign := held ? 1 : -1
            dt := 0.0
        } else {
            this.Observe(bar, fish, half, dt, nowMs, held, changedMs)
        }
        this.at := nowMs
        this.bar := bar
        this.fish := fish
        this.width := width
        this.dt := dt
        this.aim := fish
        this.curveCorrection := 0.0
        this.resilience := IsNumber(points) ? Max(0.2, points / 100) : 0
        this.resilienceDelta := this.horizon := 0.0
        inside := Abs(fish - bar) <= half
        if (width >= 0.999)
            return {mode: "release", duty: 0.0, reason: "full_width", inside: inside}

        ; Predict where the bar will be when a new command can take effect.
        lag := NormalReel.latency + Min(0.035, dt * 0.5)
        v := this.barV + this.accel * lag * 0.5
        projected := bar + (this.barV + v) * lag * 0.5
        ; Forecast a hit within the pending input interval. Only the local
        ; prediction reflects here, the observed velocity changes on contact.
        if ((projected < half && v < 0) || (projected > 1 - half && v > 0)) {
            wall := v < 0 ? half : 1 - half
            projected := wall - this.bounce * (projected - wall)
            v *= -this.bounce
        }
        ; A slowing fish can still have positive velocity. Compare fast and
        ; slow estimates to brake early, bounding the effect of a noisy sample.
        kd := Max(0, Min(1, tuning["derivative_gain"]))
        lead := baseLead := 0.008 * Max(0, Min(20, tuning["prediction_strength"])) + 0.35 * kd
        ; After a fast dash, decay the speed peak gradually. Suppress constant-
        ; velocity prediction through the reversal but keep the turn signal.
        lead *= Max(0, Min(1, (0.80 - this.peakSpeed) / 0.20))
        turn := Max(-0.10, Min(0.10, this.fishV - this.trendV)) * (kd * 1.20)
        ahead := (this.fishV * lead + turn) / (1 + this.fishV**2)
        model := this.trajectory
        if this.useTrajectory && model.weight {
            ; Predict at the same short horizon as the velocity controller.
            ; Blend continuously to zero as the forecasts diverge. The
            ; tolerance scales with available bar width, not screen pixels.
            delta := model.Lead(fish, lead) - ahead
            agreement := Max(0, 1 - Abs(delta)/(0.10*half))
            this.curveCorrection := model.weight * delta * (0.5 * agreement)
            ahead += this.curveCorrection
        }
        if this.resilience && this.useTrajectory && dt {
            this.resilienceDelta := this.MovementCorrection(fish, ahead, baseLead, lag, v, half)
            ahead += this.resilienceDelta
        }
        maxLead := Min(0.25, Max(0.07, half))
        target := fish + Max(-maxLead, Min(maxLead, ahead))
        ; Ordinary fish typically turn inside 3%-90% (Fischipedia, Resilience).
        ; Limit extrapolation only. Always follow a fish seen past those bounds.
        target := Max(Min(0.03, fish), Min(Max(0.90, fish), target))
        target := Max(half, Min(1 - half, target))

        ; Compare the predicted resting position with the target. A high
        ; rebound coefficient requires a larger safety margin near a wall.
        gain := Max(0.1, Min(1.5, tuning["proportional_gain"])) / 0.42
        response := 0.030 / Sqrt(gain) + Max(0.01, Min(0.10, tuning["close_threshold"])) + this.lateMargin
        damping := 1.0 + (Max(10, Min(60, tuning["velocity_damping"])) - 44) * 0.001
        rest := projected + damping * NormalReel.StopDistance(v, this.scale) + v * response
        ; A rod can constrain the braking target without rewriting fish
        ; position, velocity, trajectory history or the measured inside flag.
        if guide
            target := guide.Target(this, target, rest)
        this.aim := target
        gap := target - rest
        extra := Max(0, Min(0.30, tuning["edge_boundary"])) * this.bounce * 0.5
        if (v > 0)
            gap := Min(gap, 1 - half - rest - v * extra)
        else if (v < 0)
            gap := Max(gap, half - rest - v * extra)

        ; Avoid alternating every rendered frame near the center. This is
        ; not a sleep: every step still checks target, velocity and edges.
        nearCenter := Abs(fish-projected) < half/2
        stableFish := inside && Abs(this.fishV) < 0.24 && this.peakSpeed < 0.40
        dwell := guide ? guide.DwellMs(this.resilience, nearCenter, stableFish)
            : (stableFish && nearCenter ? Min(45, 45*this.resilience) : 0)
        if dwell && dt && changedMs >= 0 && changedMs <= nowMs
            && nowMs - changedMs < dwell && Abs(gap) < Min(0.008, half/6)
            && Abs(v) < 0.12
            && projected > half+0.01 && projected < 1-half-0.01
            return {mode: held ? "hold" : "release", duty: held ? 1.0 : 0.0, reason: "settle", inside: inside}

        neutral := Max(0.01, Min(0.99, tuning["neutral_duty_cycle"]))
        correction := gap * Sqrt(gain) / (0.065 * (0.1 + Abs(v)) * (0.12 + dt))
        duty := neutral + correction * (correction > 0 ? 1 - neutral : neutral)
        reason := (correction * v < 0) ? "brake" : (inside ? "track" : "recover")
        if (duty >= 1)
            return {mode: "hold", duty: 1.0, reason: reason, inside: inside}
        if (duty <= 0)
            return {mode: "release", duty: 0.0, reason: reason, inside: inside}
        return {mode: "pwm", duty: duty, reason: reason, inside: inside}
    }
}
