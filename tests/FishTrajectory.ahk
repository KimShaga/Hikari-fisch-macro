#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Include ..\shared\NormalReel.ahk

; Offline. Feed samples in arrival order. Never supply species, R or future
; coordinates to the controller. Compare a forecast only when time has passed.
OnError((err, *) => (FileAppend(err.Line " " err.Message " " err.Stack Chr(10), "*"), ExitApp(2)))
global tuning := Map("prediction_strength",7.5, "derivative_gain",0.55, "proportional_gain",0.42,
    "close_threshold",0.01, "velocity_damping",44, "edge_boundary",0.1, "neutral_duty_cycle",0.50)

Check(test, reason) {
    if !test
        throw Error(reason)
}

Replay(file, width, turn, goal, expectedTau) {
    reel := NormalReel(), pending := []
    active := 0, corrected := 0, error := 0, constantError := 0, n := 0, last := 0
    sawChange := false, validAtTurn := false
    Loop Read A_ScriptDir "\fixtures\" file {
        if !RegExMatch(A_LoopReadLine, "^sample (\d+) ([\d.]+) ([\d.]+) (\d+)", &m)
            continue
        ms := Integer(m[1]), fish := Number(m[2])
        fit := reel.trajectory
        if ms = turn
            validAtTurn := fit.weight > 0
        d := reel.Step(Number(m[3]), fish, width, ms, false, tuning)
        if reel.curveCorrection {
            Check(fit.weight && Abs(reel.curveCorrection) <= width/160, "Unbounded correction")
            corrected++
        }
        if width = 1
            Check(d.mode = "release", "Full-width bar should stay released")
        if ms = turn {
            Check(!fit.weight, "Old destination survived retargeting")
            sawChange := true
        }
        if last && ms - last > 180 {
            Check(!fit.weight, "Stale fit after long gap")
            pending := []
        }
        last := ms
        while pending.Length && pending[1].ms + 200 <= ms {
            prior := pending.RemoveAt(1)
            dt := (ms-prior.ms)/1000
            if dt > 0.30
                continue
            forecast := prior.x + (prior.goal-prior.x)*(1-Exp(-prior.rate*dt))
            error += Abs(fish-forecast)
            constantError += Abs(fish-(prior.x+prior.v*dt))
            n++
        }
        if fit.weight {
            Check(fit.goal >= 0 && fit.goal <= 1 && fit.rate > 0 && fit.weight <= 1, "Invalid estimate")
            if (width < 1 && ms < turn) || (width = 1 && ms > turn) {
                lastGoal := fit.goal
                lastTau := 1/fit.rate
                active++
                pending.Push({ms:ms, x:fish, goal:fit.goal, rate:fit.rate, v:reel.fishV})
            }
        }
    }
    FileAppend(Format("{} active={} beforeChange={} comparisons={} corrected={}", file, active, validAtTurn, n, corrected) Chr(10), "*")
    Check(sawChange && validAtTurn, "No valid fit before retargeting")
    Check(width = 1 ? !corrected : corrected > 0, "Wrong control path")
    Check(active > 30 && n > 20, "Insufficient live predictions")
    FileAppend(Format("target={:.5f} tau={:.4f} forecast MAE={:.6f} velocity MAE={:.6f}",lastGoal,lastTau,error/n,constantError/n) Chr(10), "*")
    Check(Abs(lastGoal-goal) < 0.008 && Abs(lastTau/expectedTau-1) < 0.10, "Fixture endpoint")
    Check(error < constantError, "Short forecast regression on measured arc")
}

Replay("northstar-sea-bass.txt", 0.35, 7704, 0.65002, 1.7477)
Replay("cinder-bluefin-tuna.txt", 1, 32656, 0.42123, 11.0311)
for direction in [-1, 1] {
    for tau in [0.20, 0.60, 1.60] {
        reel := NormalReel(), now := 0, endpoint := 0.5 + direction*0.3
        activated := false, jitter := [14,17,28,21,33,19,27,34]
        while now < tau*1500 {
            x := endpoint - direction*0.3*Exp(-now/(1000*tau))
            reel.Step(0.5,x,0.24,now,false,tuning)
            fit := reel.trajectory
            if fit.weight {
                Check(Abs(fit.goal-endpoint) < 0.006 && Abs(fit.rate*tau-1) < 0.04, "Analytic destination")
                Check((reel.aim-x)*direction > 0 && (endpoint-reel.aim)*direction >= 0, "Overshoot")
                activated := true
            }
            now += jitter[Mod(A_Index-1,jitter.Length)+1]
        }
        Check(activated, "Missed exponential")
        reel.Step(0.5, x-direction*0.01, 0.24, now, false,tuning)
        Check(!fit.weight, "Delayed reversal")
    }
}
for mode in ["stationary", "constant", "jump"] {
    reel := NormalReel()
    loop 100 {
        x := mode = "constant" ? 0.30 + A_Index*0.003 : mode = "jump" && A_Index > 50 ? 0.85 : 0.50
        reel.Step(0.5, x, 0.20, 21*A_Index, false,tuning)
        Check(!reel.trajectory.weight, "False fit " mode)
    }
}
; Changing only the target predictor must be able to change the decision.
prior := NormalReel(), live := NormalReel(), prior.useTrajectory := false
changed := false
Loop 140 {
    ms := 20*(A_Index-1)
    x := 0.64 - 0.14*Exp(-ms/1100)
    a := prior.Step(x, x, 0.25, ms, Mod(A_Index,2),tuning)
    b := live.Step(x, x, 0.25, ms, Mod(A_Index,2),tuning)
    if Abs(a.duty-b.duty) > 0.00001
        changed := true
}
Check(changed && !prior.trajectory.n, "Trajectory disconnected from PWM")
live.Step(x, x, 0.25, ms+300, false,tuning)
Check(!live.trajectory.weight && !live.curveCorrection, "Stale target after pause")
FileAppend("Trajectory checks passed" Chr(10), "*")
