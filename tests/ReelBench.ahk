#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Warn Unreachable, StdOut
; Entry point: tests/CompareReels.ps1 supplies the production classes and pure
; control functions. Everything that touches the OS or game is stubbed below.
OnError((e, *) => (FileAppend(e.Line " " e.Message " " e.Stack Chr(10), "*"), ExitApp(2)))
global Macro := {isHolding: false, cycleEnabled: true, phase: "FISHING",
    terminus:0, reelObservation:0, reelSession:0, completionReached:false}
global Dreambreaker := false, MAIN := GetFishingTuningPresetValues("general")
global Controller := NormalFishingController()
Bench.Check()
Bench.Compare()
ExitApp()

class LullabyController extends FishingController {
}
; ReelDebugExtrasFrom type-checks this rod. Its real RMB dispatch stays
; entirely outside the physics benchmark, see tests/Oppressor.ahk.
class OppressorController extends NormalFishingController {
}
ReadReelCenters(ctx) => ctx
IsIndicatorSafe(*) => true
GetReelBarContext(*) => 0
ReelClockMs() => Bench.now
ReelInputMeasure(*) => 0
ReelWallActive(owner) => owner = Controller
LogReelWall(*) => 0
ReelButtonTime(*) => {now: Bench.now, down: Bench.down, up: Bench.now - Bench.down}
HoldMouse(*) => Bench.Button(true)
ReleaseMouse(force := false) => Bench.Button(false, force)
HoldRightMouse(*) => 0
ReleaseRightMouse(*) => 0
GetMetronomeTicker(*) => 0
GetFishingCompletionPercent(*) => 0
IsReelDebugEnabled(*) => Bench.debug
IsReelDebugLogEnabled(*) => Bench.debug
PublishReelDebug(info) => (Bench.lastLog := info)

class Bench {
    static ramp := A_Args[1] = "ramp"
    static trajectory := A_Args[2] = "trajectory"
    static polling := A_Args[2] = "polling"
    static requiem := A_Args[2] = "requiem" || A_Args[2] = "requiem-alt"
    static resilience := A_Args[2] = "resilience" || A_Args[2] = "resilience-alt"
    static quick := A_Args[3] = "quick"
    static debug := false
    static now := 1000
    static down := 0
    static actionDelay := 0
    static lastChange := 0
    static Button(state, force := false) {
        if (state = Macro.isHolding || (!force && this.now - this.lastChange < this.actionDelay))
            return
        Macro.isHolding := state
        Macro.lastReelInputMs := this.now
        if !force
            this.lastChange := this.now
    }

    static Assert(test, msg) {
        if !test
            throw Error(msg)
    }

    static Check() {
        global Controller, MAIN
        c := {bar: 0.5, fish: 0.7, width: 0.2, barAddr: 1, fishAddr: 2, playerbar: 1}
        NormalFishingController().Update(c)
        this.Assert(!Macro.isHolding, "Stale controller sent input")
        Macro.cycleEnabled := false
        Controller.Update(c)
        this.Assert(!Macro.isHolding, "Inactive controller sent input")
        Macro.cycleEnabled := true
        this.actionDelay := 80
        this.debug := true
        Controller.Update(c)
        this.debug := false
        this.Assert(InStr(this.lastLog["normalSample"], "sampleFish=0.70000"), "Missing debug sample")
        this.Assert(!InStr(this.lastLog["normalSample"], "controlR="), "Reported an unknown R")
        this.Assert(Macro.isHolding, "Should accelerate right")
        this.now += 32
        c.fish := 0.1
        Controller.Update(c)
        this.Assert(Macro.isHolding, "Action delay not simulated")
        c.width := 0
        Controller.Update(c)
        this.Assert(!Macro.isHolding && Controller.tracker.at < 0, "Invalid geometry must release and reset")
        this.actionDelay := 0
        c.width := 0.2
        Controller.Update(c)
        this.Assert(!Macro.isHolding, "Should accelerate left")
        this.now += 32
        c.bar := 0.49
        Controller.Update(c)
        this.Assert(Controller.tracker.barV < 0, "Missing motion")
        this.now += 300
        Controller.Update(c)
        this.Assert(!Controller.tracker.barV, "Stale velocity after pause")
        this.now += 25
        c.fishAddr := 3
        c.fish := 0.8
        Controller.Update(c)
        this.Assert(!Controller.tracker.dt && !Controller.tracker.fishV, "Stale velocity on replacement")
        c.bar := 0.5
        c.width := 1
        this.now += 25
        Controller.Update(c)
        this.Assert(!Macro.isHolding, "Immobile bar should stay released")
        neutral := NormalReel().Step(0.5, 0.5, 0.2, 10, false, MAIN)
        this.Assert(neutral.duty = MAIN["neutral_duty_cycle"], "Neutral drift")
        custom := MAIN.Clone()
        for gain in [0, -1, 10] {
            custom["proportional_gain"] := gain
            custom["close_threshold"] := -1
            this.Assert(NormalReel().Step(0.5, 0.51, 0.2, 0, false, custom).duty > 0.5, "Imported gain")
        }
        custom := MAIN.Clone()
        custom["proportional_gain"] := 1.5
        normal := NormalReel().Step(0.5, 0.50025, 0.2, 0, false, MAIN)
        strong := NormalReel().Step(0.5, 0.50025, 0.2, 0, false, custom)
        this.Assert(strong.duty > normal.duty, "Proportional gain has no effect")
        custom := MAIN.Clone()
        custom["edge_boundary"] := 0.30
        nearWall := NormalReel(), cautious := NormalReel()
        nearWall.Step(0.875, 0.98, 0.2, 0, true, MAIN)
        cautious.Step(0.875, 0.98, 0.2, 0, true, custom)
        near := nearWall.Step(0.882, 0.98, 0.2, 30, true, MAIN)
        early := cautious.Step(0.882, 0.98, 0.2, 30, true, custom)
        this.Assert(near.duty > early.duty, "Wall braking")
        tracker := NormalReel()
        tracker.Step(0.5, 0.5, 0.2, 0, true, MAIN)
        Loop 14 {
            t := A_Index * 0.025
            tracker.Step(0.5 + t**2, 0.5 + t/4, 0.2, t*1000, true, MAIN)
        }
        this.Assert(tracker.scale > 1 && tracker.scale <= 1.6, "Acceleration adaptation")
        tracker.Step(0.63, 0.2, 0.2, 375, true, MAIN)
        this.Assert(!tracker.fishV && !tracker.trendV && !tracker.peakSpeed, "Target jump extrapolated")
        tracker.Step(0.2, 0.2, 0.2, 400, false, MAIN)
        this.Assert(!tracker.dt && !tracker.barV && tracker.scale = 1, "Bar jump not reset")
        this.CheckPhysics()
        if this.resilience
            this.CheckResilience()
        for period in [15, 21, 32, 50] {
            tracker.Reset()
            Loop 40 {
                ms := (A_Index - 1) * period
                tracker.Step(0.50, 0.75 - ms * 0.0002, 0.2, ms, Mod(A_Index, 2), MAIN)
            }
            this.Assert(Abs(tracker.barV) < 0.02 && Abs(tracker.fishV + 0.2) < 0.001, "Clock-dependent velocity")
        }
        for width in [0.08, 0.2, 0.5] {
            left := NormalReel().Step(0.5, 0.45, width, 10, false, MAIN)
            right := NormalReel().Step(0.5, 0.55, width, 10, false, MAIN)
            this.Assert(Abs(left.duty + right.duty - 1) < 0.00001, "Broken symmetry")
        }
        FileAppend("Control checks passed" Chr(10), "*")
    }

    static CheckResilience() {
        global Controller
        Controller.Reset()
        this.debug := true
        c := {bar:0.5, fish:0.5, width:0.2, barAddr:1, fishAddr:2}
        ctx := {sample:c, reelStats:{points:126.66, at:this.now}}
        for age in [-1, 0, 17, 150, 151] {
            ctx.sampleAt := this.now := ctx.reelStats.at + age
            c.fish += 0.001
            Controller.Update(ctx)
            msg := this.lastLog["normalSample"]
            valid := age >= 0 && age <= 150
            this.Assert(!!InStr(msg, "controlR=1.26660") = valid, "Observation age filter or debug R")
            if age = 17
                this.Assert(InStr(msg, "leadMs=") && Controller.tracker.resilienceDelta, "No live aiming correction")
            if !valid
                this.Assert(!Controller.tracker.resilienceDelta && !Controller.tracker.horizon, "Stale prediction")
        }
        this.debug := false
        Controller.Reset()
    }

    static CheckPhysics() {
        global MAIN
        tracker := NormalReel()
        tracker.Step(0.50, 0.50, 0.20, 0, false, MAIN)
        tracker.Step(0.50, 0.50, 0.20, 20, true, MAIN, 15)
        this.Assert(tracker.sign = -1, "Reversal before delayed input")
        tracker.Step(0.50, 0.50, 0.20, 30, true, MAIN)
        this.Assert(tracker.sign = 1 && Abs(tracker.age - 0.003) < 0.0001, "Dispatch clock mismatch")
        tracker.Step(0.50, 0.50, 0.20, 130, true, MAIN)
        this.Assert(tracker.lateMargin > 0, "Missing late-frame margin")
        Loop 24
            tracker.Step(0.50, 0.50, 0.20, 130 + 20*A_Index, true, MAIN)
        this.Assert(!tracker.lateMargin, "Stale late-frame margin")
        ; A measured position outside the usual fish movement envelope must
        ; take priority even if extrapolation would point further outward.
        right := NormalReel().Step(0.93, 0.96, 0.06, 0, false, MAIN)
        left := NormalReel().Step(0.025, 0.016, 0.02, 0, false, MAIN)
        this.Assert(right.mode = "hold" && left.mode = "release", "Clipped actual fish position")
        ; Independent integration of a held push and a fresh opposite push.
        for period in [15, 21, 32, 50] {
            tracker.Reset()
            x := 0.30, v := 0.0
            tracker.Step(x, 0.50, 0.20, 0, true, MAIN)
            Loop 600 {
                ms := A_Index
                a := 0.15 + 1.56 * Min(1, (ms-0.5)/340) - 0.56*v
                x += 0.001*v + 0.0000005*a
                v += a*0.001
                if !Mod(ms, period)
                    tracker.Step(x, 0.50, 0.20, ms, true, MAIN)
            }
            this.Assert(Abs(tracker.barV - v) < 0.04 && Abs(tracker.scale - 1) < 0.04, "Ramp velocity")
        }
        for speed in [0.10, 0.30, 0.60, 1.0, 1.2] {
            v := speed, x := 0
            while v > 0 {
                a := 0.15 + 1.56 * Min(1, (A_Index-0.5)/340) + 0.56*v
                x += 0.001*v - 0.0000005*a
                v -= a*0.001
            }
            this.Assert(Abs(NormalReel.StopDistance(speed, 1) - x) < Max(0.001, 0.03*x), "Stopping distance")
        }
        for side in [1,-1] {
            for e in [0, 0.30, 0.60, 0.85] {
                tracker.Reset()
                wall := side = 1 ? 0.10 : 0.90
                tracker.bar := wall + 0.012*side, tracker.width := 0.20
                tracker.ObserveWall(wall, 0.10, -side*0.60, 0.0, 0.020)
                this.Assert(Abs(tracker.barV - side*0.36) < 0.00001, "Wrong rebound direction")
                Loop 6 {
                    dt := A_Index*0.02
                    x := wall + side*(e*0.60*dt + 0.25*dt**2)
                    tracker.ObserveWall(x, 0.10, side*0.3, 0.01*side, 0.020)
                    tracker.bar := x
                }
                this.Assert(tracker.impacts = (e > 0), "Duplicate or false wall fit")
                expected := e > 0 ? 0.60 + 0.30*(e - 0.60) : 0.60
                this.Assert(Abs(tracker.bounce - expected) < 0.00001, "Post-impact drive correction")
            }
        }
        tracker.Reset()
        tracker.bar := 0.12, tracker.width := 0.20
        tracker.ObserveWall(0.122, 0.10, -0.08, 0.0, 0.032)
        this.Assert(!tracker.rebound && !tracker.impacts && tracker.bounce = 0.60, "Braking misread as impact")
    }

    ; Optional recorded fish trajectories. Only normalized fish positions and
    ; relative timing are used, never recorded bar positions or input commands.
    static ReadPaths(path) {
        paths := []
        last := -1
        Loop Read path {
            line := A_LoopReadLine
            if !RegExMatch(line, " rod=(\S+).*?inputMs=([\d.]+).+?rectFishN=([\d.]+)", &m)
                continue
            if RegExMatch(m[1], "i)lullaby|bellona|waraxe|harpoon|halibut|requiem|pinion|dreambreaker|stellar|noiseform|tranquility")
                continue
            if !RegExMatch(line, " barW=([\d.]+)", &w) || w[1] >= 0.999
                continue
            t := m[2] + 0
            if (last < 0 || t <= last || t - last > 500 || name != m[1]) {
                name := m[1]
                run := {points: [], width: w[1] + 0, measured: false}
                paths.Push(run)
                start := t
            }
            points := ""
            if this.resilience && RegExMatch(line, " liveResilience=([+-]?\d+(?:\.\d+)?)(?:\s|$)", &rs) {
                points := Number(rs[1])
                run.measured := true
            }
            run.points.Push({t: t - start, x: m[3] + 0, points: points})
            last := t
        }
        return paths
    }

    ; Movement scenarios inspired by fischipedia.org/wiki/Resilience. The wiki
    ; gives ranges, not the interpolation curve. Use cubic easing as a proxy.
    static FishPath(resilience, seed) {
        points := [], next := 0, x := 0.5
        Loop 601 {
            t := (A_Index - 1) * 20
            if t >= next {
                start := t, origin := x
                seed := Mod(seed*16807, 2147483647)
                r := seed / 2147483647
                dx := x <= 0.05 ? (0.09 + r*0.23) * Max(0.8, Min(1.4, resilience))
                    : (2*r - 1) * 0.40 * Max(0.8, Min(1.2, resilience))
                goal := Max(0.03, Min(0.90, origin + dx))
                seed := Mod(seed*16807, 2147483647)
                duration := (1300 + 2200*seed/2147483647) * Max(0.1, Min(1.5, resilience))
                next := start + 2150 * Max(0.2, resilience)
            }
            x := goal + (origin - goal) * Max(0, 1 - (t - start)/duration)**3
            points.Push({t:t, x:x})
        }
        return points
    }

    ; Retarget while the preceding exponential is still moving. The controller
    ; sees only the current position, never the seed, target or time constant.
    static ExponentialPath(tauMs, seed) {
        points := [], x := 0.5, next := 0
        Loop 601 {
            t := (A_Index - 1) * 20
            if t >= next {
                start := t, origin := x
                seed := Mod(seed * 16807, 2147483647)
                goal := 0.03 + 0.87 * seed / 2147483647
                seed := Mod(seed * 16807, 2147483647)
                next := start + 2.15 * tauMs * (0.75 + 0.50 * seed / 2147483647)
            }
            x := goal + (origin - goal) * Exp(-(t - start) / tauMs)
            points.Push({t:t, x:x})
        }
        return points
    }

    static Run(baseline, path, w, accel, lag, period, bounce := 0.45, actionDelay := 0, points := "", volley := 0) {
        global Controller
        noise := volley is NoiseformRound
        if this.requiem
            Controller := baseline ? FishingController() : RequiemController()
        else if noise
            Controller := volley.NewController()
        else if volley
            Controller := baseline ? LegacyHalibut() : (volley.fishOnly ? NormalFishingController() : HalibutHarpoonController())
        else
            Controller := (baseline && !this.trajectory && !this.polling && !this.resilience) ? FishingController() : NormalFishingController()
        if Controller is NormalFishingController
            Controller.tuning := MAIN
        Controller.Reset()
        if this.trajectory {
            this.Assert(Controller.tracker.HasOwnProp("useTrajectory"), "Missing trajectory switch")
            Controller.tracker.useTrajectory := !baseline
        }
        this.now := 1000
        this.down := 0
        this.lastChange := 0
        this.actionDelay := actionDelay
        Macro.isHolding := false
        Macro.lastReelInputMs := -1
        c := {bar: 0.5, fish: 0.5, width: w, barAddr: 1, fishAddr: 2, playerbar: 1}
        if this.requiem
            c.fishHalf := 4/775, covered := 0, previousEdge := -1000
        ctx := {sample:c, reelStats:0}, nextStats := 0, lastRow := 0
        if volley {
            ctx.bar := 3
            c.fishHalf := 4/775
            c.track := noise ? volley.track : HalibutBench.Track()
            active := both := centers := possible := 0
        }
        pos := 0.5, v := 0.0, held := false, pending := [], t := 0, switched := 0
        inside := 0, err := 0.0, flips := 0, k := 1, frame := -1
        endAt := IsObject(path) ? path[path.Length].t : 12000
        while t < endAt {
            if IsObject(path) {
                while k < path.Length - 1 && t >= path[k + 1].t
                    k += 1
                p := path[k], q := path[k + 1]
                f := p.x + (q.x - p.x) * (t - p.t) / (q.t - p.t)
            } else {
                switch path {
                    case "rest": f := 0.5
                    case "linear": f := 0.5 + 0.30 * (1 - Abs(Mod(t / 1500 + 1, 4) - 2))
                    case "smooth": f := 0.5 + 0.32 * Sin(t / 670)
                    case "edges": f := Mod(t // 2400, 2) ? 0.965 : 0.035
                    case "turns": f := 0.5 + 0.28 * Sin(t / 580) + 0.14 * Sin(t / 193)
                    case "step": f := [0.74,0.43,0.63,0.29,0.33,0.31,0.72,0.58][Mod(t // 910, 8)+1]
                    case "stress": f := 0.5 + 0.15 * Sin(t / 229) - 0.23 * Sin(t / 1630)
                }
            }
            dt := Min(endAt-t, IsObject(period) ? period[Mod(A_Index-1,period.Length)+1] : period)
            err += dt * Abs(f - pos)
            inside += dt * (Abs(f - pos) <= w/2)
            ; Score the true position even when a display frame is repeated.
            prev := Macro.isHolding
            if this.polling || this.resilience || this.requiem || volley {
                ; Both policies see exactly the same render clock. Score at
                ; 1 ms so extra observations cannot bias the time metric.
                nextFrame := Floor(t * this.hz / 1000)
                if nextFrame != frame {
                    frame := nextFrame, c.bar := pos, c.fish := f
                    if volley
                        c.track.marker := volley.At(t)
                }
                if noise {
                    volley.Score(t, dt, pos, f, w)
                } else if volley && (m := c.track.marker) {
                    active += dt
                    ; Independent geometry oracle. Both complete rectangles
                    ; must fit in one bar, regardless of simulated controls.
                    possible += dt*(Abs(f-m.x)+c.fishHalf+m.half <= w)
                    both += dt*(Abs(pos-f)+c.fishHalf <= w/2 && Abs(pos-m.x)+m.half <= w/2)
                    centers += dt*(Abs(pos-f) <= w/2 && Abs(pos-m.x) <= w/2)
                }
                if (baseline && (this.polling || this.requiem || volley) ? !Mod(t, 21) : Controller.tracker.NeedsStep(c, this.now)) {
                    ctx.sampleAt := this.now
                    Controller.Update(this.resilience || ((this.requiem || volley) && !baseline) ? ctx : c)
                }
                ; Publish only after control. Never interpolate a future stat.
                if (this.resilience || ((this.requiem || volley) && IsNumber(points))) && !baseline {
                    if IsNumber(points) {
                        if t >= nextStats {
                            ctx.reelStats := {at: this.now, points: points}
                            nextStats := t + 100
                        }
                    } else if k != lastRow {
                        ; Age a recorded reading from its own timestamp, including
                        ; gaps over 150 ms. A missing value ends it immediately.
                        lastRow := k
                        ctx.reelStats := IsNumber(p.points) ? {at: 1000+p.t, points: p.points} : 0
                    }
                }
            } else {
                if (path != "stress" || Mod(A_Index, 5))
                    c.bar := pos, c.fish := f
                Controller.Update(c)
            }
            if (prev != Macro.isHolding) {
                if this.requiem {
                    this.Assert(t-previousEdge >= 165, "Requiem input rate exceeded")
                    previousEdge := t
                }
                pending.Push({at: t + lag, state: Macro.isHolding})
                flips++
            }
            this.down += dt * Macro.isHolding
            this.now += dt
            ; Integrate exactly to each delayed button transition.
            stop := t + dt
            while t < stop {
                while pending.Length && pending[1].at <= t {
                    if this.requiem && Abs(pos-f)+c.fishHalf <= w/2
                        covered++
                    held := pending.RemoveAt(1).state
                    switched := t
                }
                next := pending.Length ? Min(pending[1].at,stop) : stop
                if this.ramp
                    next := Min(next, t + 5)
                h := (next-t)/1000
                if this.ramp {
                    ; Independent integration of the fitted plant at <=5 ms.
                    age := (t - switched) / 1000 + h/2
                    drive := (0.1482 + 1.5596 * Min(1.0, age / 0.34)) * accel / 1.2
                    a := (held ? drive : -drive) - 0.563 * v
                } else
                    a := held ? accel : -accel
                pos += v*h + 0.5*a*h*h
                v += a*h
                if (pos < w/2 || pos > 1-w/2) {
                    pos := Max(w/2, Min(1-w/2, pos))
                    v := -v * bounce
                }
                t := next
            }
        }
        if this.trajectory
            this.Assert(Controller.tracker.useTrajectory = !baseline, "Trajectory setting changed during replay")
        if this.requiem
            return [inside/endAt, covered*1000/endAt, flips*1000/endAt]
        if noise
            return volley.Result(inside/endAt, flips*1000/endAt)
        if volley {
            this.Assert(active && both <= possible && both <= centers, "Invalid coverage accounting")
            volley.possible := possible/active
            return [inside/endAt, both/active, centers/active, flips*1000/endAt]
        }
        return [inside/endAt, err/endAt, flips*1000/endAt]
    }

    static Compare() {
        global MAIN
        if this.requiem
            return this.CompareRequiem()
        if A_Args[2] = "kraken"
            return KrakenBench.Compare()
        if A_Args[2] = "noiseform" || A_Args[2] = "noiseform-alt" || A_Args[2] = "noiseform-observed"
            return NoiseformBench.Compare(A_Args[2] = "noiseform-alt", A_Args[2] = "noiseform-observed")
        if A_Args[2] = "halibut" || A_Args[2] = "halibut-alt"
            return HalibutBench.Compare(A_Args[2] = "halibut-alt")
        traces := A_Args.Length > 3 ? this.ReadPaths(A_Args[4]) : []
        if this.resilience
            return this.CompareResilience(traces)
        if this.polling
            return this.ComparePolling(traces)
        bounce := this.ramp ? 0.60 : 0.45
        FileAppend("Plant: " A_Args[1] Chr(10), "*")
        comparison := this.trajectory ? "ordinary trajectory off -> on" : "legacy -> ordinary"
        FileAppend("Comparison: " comparison Chr(10), "*")
        FileAppend("Case: old -> new | time inside (%) | mean absolute error | switches/sec | improved/tied/worse" Chr(10), "*")
        cases := ["rest", "smooth", "edges", "turns", "step", "stress", "resilience"]
        if this.trajectory
            cases.Push("linear", "exponential")
        cases.Push("trace", "trace-varied")
        presets := this.quick ? ["general"] : ["general", "strict", "loose"]
        for preset in presets {
            MAIN := GetFishingTuningPresetValues(preset)
            jitter := [17,32,31,23,36,42,28,55,16,32]
            improvement := 0
            for path in cases {
                recorded := InStr(path, "trace")
                if (recorded && !traces.Length)
                    continue
                sums := [0,0,0,0,0,0], n := 0
                this.improved := 0, this.worse := 0
                if recorded {
                    models := this.ramp ? [[1.2,12]] : [[1.2,50]]
                    if (path = "trace-varied")
                        models := this.ramp ? [[0.9,32],[1.55,6]] : [[0.9,70],[1.55,30]]
                    for run in traces {
                        if run.points.Length < 20
                            continue
                        for motion in models {
                            this.Pair(sums, run.points, run.width, motion[1], motion[2], jitter, bounce)
                            n++
                        }
                    }
                } else if (path = "resilience" || path = "exponential") {
                    values := path = "exponential" ? [200, 400, 800, 1200, 1600] : [0.2, 0.5, 1.2]
                    for value in values {
                        for seed in [40073, 91489, 152615] {
                            points := path = "exponential" ? this.ExponentialPath(value, seed) : this.FishPath(value, seed)
                            for w in [0.12, 0.2, 0.4] {
                                this.Pair(sums, points, w, 1.2, this.ramp ? 12 : 50, jitter, bounce)
                                n++
                            }
                        }
                    }
                } else if (path = "stress") {
                    ; Different delays, dropped frames, bounce and minimum press
                    ; intervals. Do not use the recorded trajectories for this.
                    for w in [0.10,0.25,0.35] {
                        for a in [0.9,1.35,2.0] {
                            for lag in [20,65,105] {
                                this.Pair(sums, path, w, a, lag, [16,33,18,67,30,27,102,32], 0.7, 45)
                                n++
                            }
                        }
                    }
                } else {
                    for w in [0.12,0.2,0.4] {
                        models := this.ramp ? [[0.8,6],[1.2,12],[1.8,32]] : [[0.8,35],[1.2,50],[1.8,75]]
                        for motion in models {
                            for period in [MAIN["update_rate"], 32, jitter] {
                                this.Pair(sums, path, w, motion[1], motion[2], period, bounce)
                                n++
                            }
                        }
                    }
                }
                this.Assert(n > 0, "No usable input")
                for i, val in sums
                    sums[i] /= n
                if !recorded
                    improvement += sums[4] - sums[1]
                line := Format("{} {} ({}): {:.2f} -> {:.2f} | {:.4f} -> {:.4f} | {:.1f} -> {:.1f} | {}/{}/{}",
                    preset, path, n, sums[1]*100, sums[4]*100, sums[2], sums[5], sums[3], sums[6],
                    this.improved, n - this.improved - this.worse, this.worse)
                if this.trajectory
                    line .= Format(" | {:+.3f} pp", 100 * (sums[4] - sums[1]))
                FileAppend(line Chr(10), "*")
            }
            this.Assert(this.trajectory ? improvement >= -0.0000000001 : improvement > 0, "Overall synthetic regression: " preset)
        }
    }

    ; Input opportunities and time on target are measured independently.
    ; A covered transition does not establish that the game awarded progress.
    static CompareRequiem() {
        alt := A_Args[2] = "requiem-alt"
        hardware := alt ? [[50,1,22,0.5],[90,1.4,18,0.7],[165,1.15,9,0.55]]
            : [[60,1.2,12,0.6],[120,0.9,25,0.45],[144,1.5,7,0.75]]
        seeds := alt ? [22051,184337,796889] : [40073,91489,152615]
        widths := alt ? [0.24,0.36,0.50] : [0.20,0.40,0.55]
        values := alt ? [28,62,88,145,185] : [20,50,70,100,126.66]
        if this.quick
            hardware := [hardware[1]], seeds := [seeds[1]]
        total := [0,0,0,0,0,0], count := 0
        FileAppend("Requiem legacy PID -> dedicated, same fish and hardware. Simulated only." Chr(10), "*")
        for style in ["reroll","cubic","stress-exp","turns"] {
            sums := [0,0,0,0,0,0], n := 0
            for setup in hardware {
                this.hz := setup[1]
                for value in (style = "turns" ? [""] : values) {
                    for seed in (style = "turns" ? [0] : seeds) {
                        switch style {
                            case "reroll": path := this.RerolledPath(value/100,seed)
                            case "cubic": path := this.FishPath(value/100,seed)
                            case "stress-exp": path := this.ExponentialPath(value*10,seed)
                            default: path := "turns"
                        }
                        for width in widths {
                            ; Only the old PID needs an external gate here. A missing
                            ; guard in the new planner must fail the spacing assertion.
                            for old in [true,false] {
                                data := this.Run(old,path,width,setup[2],setup[3],1,setup[4],old ? 165 : 0,value)
                                for j, score in data
                                    sums[j+(old ? 0 : 3)] += score
                            }
                            n++
                        }
                    }
                }
            }
            this.RequiemResult(style,sums,n)
            for j, score in sums
                total[j] += score
            count += n
        }
        this.RequiemResult("all",total,count)
        this.Assert(total[4] > total[1] && total[5] > total[2], "Requiem aggregate regression")
    }

    static RequiemResult(style, sums, count) {
        FileAppend(Format("{} n={} inside={:.2f} -> {:.2f}% covered/s={:.3f} -> {:.3f} all/s={:.3f} -> {:.3f}",
            style,count,100*sums[1]/count,100*sums[4]/count,sums[2]/count,sums[5]/count,
            sums[3]/count,sums[6]/count) Chr(10), "*")
    }

    static CompareResilience(traces) {
        FileAppend("Ordinary control without -> with R. Same render clock, physics, fish samples and lag." Chr(10), "*")
        ; Each hardware row is [render Hz, acceleration, input lag ms, bounce].
        if A_Args[2] = "resilience-alt" {
            FileAppend("Alternate seeds, points, widths and hardware." Chr(10), "*")
            seeds := [22051, 184337, 796889]
            widths := [0.09, 0.16, 0.28]
            hardware := [[50,1.0,22,0.50],[90,1.4,18,0.70],[165,1.15,9,0.55]]
            groups := Map("low",[0,28,42], "medium",[62,88,118], "high",[145,185,320])
        } else {
            seeds := [40073, 91489, 152615]
            widths := [0.12, 0.2, 0.4]
            hardware := [[60,1.2,12,0.6],[120,0.9,25,0.45],[144,1.5,7,0.75]]
            groups := Map("low",[20,35,50], "medium",[70,100,126.66], "high",[150,220,400])
        }
        if this.quick
            seeds := [seeds[1]], hardware := [hardware[1]]
        total := [0,0,0,0,0,0], count := 0
        for style in ["reroll", "cubic", "stress-exp"] {
            for group, values in groups {
                sums := [0,0,0,0,0,0], n := 0
                this.improved := this.worse := 0
                for setup in hardware {
                    this.hz := setup[1]
                    for value in values {
                        r := Max(0.2, value/100)
                        for seed in seeds {
                            switch style {
                                case "reroll": path := this.RerolledPath(r, seed)
                                case "cubic": path := this.FishPath(r, seed)
                                case "stress-exp": path := this.ExponentialPath(1000*r, seed)
                            }
                            for width in widths {
                                this.Pair(sums, path, width, setup[2], setup[3], 1, setup[4], 0, value)
                                n++
                            }
                        }
                    }
                }
                this.Result(style " " group, sums, n, Format(" W/T/L={}/{}/{}",this.improved,n-this.improved-this.worse,this.worse))
                count += n
                for i, val in sums
                    total[i] += val
            }
        }
        this.Result("synthetic", total, count, "")
        if !this.quick {
            this.Assert(total[4] >= total[1] - count*0.001, "Mean time inside fell by more than 0.1 percentage point")
            this.Assert(total[5] < total[2], "Mean tracking error did not improve")
            this.Assert(total[6] < total[3], "Button transitions did not decrease")
        }
        if A_Args.Length <= 3
            return
        sums := [0,0,0,0,0,0], n := 0
        this.improved := this.worse := 0
        for run in traces {
            if !run.measured || run.points.Length < 20
                continue
            for setup in hardware {
                this.hz := setup[1]
                this.Pair(sums, run.points, run.width, setup[2], setup[3], 1, setup[4])
                n++
            }
        }
        if n
            this.Result("recorded", sums, n, "")
        else
            FileAppend("No ordinary traces with liveResilience and at least 20 samples." Chr(10), "*")
    }

    ; Sample the wiki's movement threshold once per rendered frame. The
    ; interpolation is a proxy. Neither the roll nor the goal is passed to
    ; the controller. The separate stress-exp case allows much longer jumps.
    static RerolledPath(r, seed) {
        x := 0.5, start := -1, path := []
        loop 12*this.hz + 1 {
            ms := Round((A_Index-1)*1000/this.hz)
            seed := Mod(seed*16807, 2147483647)
            if start < 0 || ms-start >= r*(2000 + 3100*seed/2147483647) {
                start := ms, origin := x
                seed := Mod(seed*16807, 2147483647)
                if origin <= 0.05 {
                    goal := origin + (0.09 + 0.23*seed/2147483647)*Max(0.8, Min(1.4, r))
                } else {
                    distance := 0.40*Max(0.8, Min(1.2, r))
                    left := Max(0.03, origin-distance)
                    goal := left + (Min(0.90, origin+distance)-left)*seed/2147483647
                }
                seed := Mod(seed*16807, 2147483647)
                duration := (1300 + 2200*seed/2147483647)*Max(0.1, Min(1.5,r))
            }
            u := Min(1, (ms-start)/duration)
            x := origin + (goal-origin)*(1-Exp(-2.4*u))/(1-Exp(-2.4))
            path.Push({t:ms, x:x})
        }
        return path
    }

    static Result(label, scores, count, suffix) {
        FileAppend(Format("{} n={} inside={:.3f} -> {:.3f}% MAE={:.5f} -> {:.5f} switches/s={:.2f} -> {:.2f}{}",
            label, count, 100*scores[1]/count, 100*scores[4]/count, scores[2]/count, scores[5]/count,
            scores[3]/count, scores[6]/count, suffix) Chr(10), "*")
    }

    static ComparePolling(traces) {
        FileAppend("21 ms -> 1 ms with frame gate, same ordinary controller and delayed inputs" Chr(10), "*")
        for hz in [60, 120] {
            this.hz := hz
            for source in ["synthetic", "recorded"] {
                sums := [0,0,0,0,0,0], n := 0
                this.improved := this.worse := 0
                if source = "synthetic" {
                    for path in ["rest", "smooth", "turns", "edges", "step", "linear", this.ExponentialPath(800, 40073)]
                        for w in [0.12,0.2,0.4] {
                            this.Pair(sums, path, w, 1.2, 12, 1, 0.60)
                            n++
                        }
                } else {
                    for run in traces {
                        if run.points.Length < 20
                            continue
                        this.Pair(sums, run.points, run.width, 1.2, 12, 1, 0.60)
                        n++
                    }
                }
                if !n
                    continue
                FileAppend(Format("{} Hz {} n={} inside={:.2f}% -> {:.2f}% MAE={:.5f} -> {:.5f} switches/s={:.1f} -> {:.1f} W/T/L={}/{}/{}",
                    hz, source, n, 100*sums[1]/n, 100*sums[4]/n, sums[2]/n, sums[5]/n,
                    sums[3]/n, sums[6]/n, this.improved, n-this.improved-this.worse, this.worse) Chr(10), "*")
            }
        }
    }

    static Pair(sums, args*) {
        old := this.Run(true, args*)
        current := this.Run(false, args*)
        for j, value in old {
            sums[j] += value
            sums[j+3] += current[j]
        }
        this.improved += current[1] > old[1]
        this.worse += current[1] < old[1]
    }
}
