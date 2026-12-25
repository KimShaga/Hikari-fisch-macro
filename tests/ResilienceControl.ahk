; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; No process attachment or OS input. Feed only the present frame and the
; previously sampled stat into the same controller used for ordinary reels.
#Include ..\shared\NormalReel.ahk

OnError((e, *) => (FileAppend(e.Line " " e.Message " " e.Stack Chr(10), "*"), ExitApp(2)))
Check(ok, message) {
    if !ok
        throw Error(message)
}
global tuning := Map("prediction_strength",7.5, "derivative_gain",0.55, "proportional_gain",0.42,
    "close_threshold",0.01, "velocity_damping",44, "edge_boundary",0.1, "neutral_duty_cycle",0.5)

for pair in [["",0], ["unknown",0], [-150,0.2], [0,0.2], [20,0.2], [126.66,1.2666], [1095,10.95]] {
    r := NormalReel()
    r.Step(0.5,0.5,0.2,0,false,tuning,-1,pair[1])
    Check(Abs(r.resilience-pair[2]) < 1e-8, "Points must be normalized once")
    Check(!r.resilienceDelta, "Extrapolation on first sample")
}

for side in [1,-1] {
    baseline := NormalReel(), slow := NormalReel(), fast := NormalReel()
    changed := false, different := false
    loop 100 {
        ms := (A_Index-1)*16
        x := 0.5 + side*0.20*(1-Exp(-ms/1100))
        ; Keep the same alternating input history on both mirrored paths.
        held := Mod(A_Index,2)
        a := baseline.Step(x,x,0.20,ms,held,tuning)
        b := slow.Step(x,x,0.20,ms,held,tuning,-1,126.66)
        fast.Step(x,x,0.20,ms,held,tuning,-1,0)
        if Abs(a.duty-b.duty) > 0.00001
            changed := true
        if Abs(fast.aim-slow.aim) > 0.0001
            different := true
        Check(!baseline.resilience && !baseline.resilienceDelta, "No-stat path altered")
        Check(fast.horizon <= 0.130001 && slow.horizon <= 0.252501, "Unbounded lookahead")
        Check(Abs(slow.resilienceDelta) <= 0.05 && Abs(fast.resilienceDelta) <= 0.05, "Oversized correction")
    }
    Check(changed && different, "Verified R did not reach aiming and PWM")
    a := baseline.Step(x,x,0.2,ms+16,false,tuning)
    b := slow.Step(x,x,0.2,ms+16,false,tuning,-1,"")
    Check(a.mode = b.mode && a.duty = b.duty && baseline.aim = slow.aim, "Last R leaked into fallback")
    slow.Step(x,x-0.01*side,0.2,ms+32,false,tuning,-1,126.66)
    Check(!slow.trajectory.weight && slow.trajectory.direction = -side, "Old curve after turn")
    slow.Step(x,x+0.20*side,0.2,ms+48,false,tuning,-1,20)
    Check(!slow.horizon && !slow.resilienceDelta, "Extrapolated a discontinuity")
    slow.Step(x,x,0.2,ms+300,false,tuning,-1,126.66)
    Check(!slow.dt && !slow.resilienceDelta && !slow.trajectory.n, "Extrapolated across a pause")
    slow.Reset()
    Check(!slow.resilience && !slow.horizon && !slow.resilienceDelta, "Stat survived a reset")

    ; On reversal, the filtered speed can still point the other way. The
    ; original turn response must survive until the two agree again.
    slow.Step(0.5,0.5,0.2,0,false,tuning,-1,126.66)
    slow.Step(0.5,0.5+side*0.035,0.2,16,false,tuning,-1,126.66)
    slow.Step(0.5,0.5+side*0.034,0.2,32,false,tuning,-1,126.66)
    Check(slow.fishV*slow.trajectory.direction < 0 && !slow.resilienceDelta, "Overrode a turn")

    ; Same linear dash near each wall, once inside and once outside the
    ; bar. Only a bar already covering the fish can reserve turning room.
    covered := NormalReel(), chasing := NormalReel()
    finish := side > 0 ? 0.89 : 0.04
    loop 18 {
        ms := 20*(A_Index-1)
        x := finish - side*0.08*(1-ms/340)
        covered.Step(0.5+side*0.38,x,0.20,ms,false,tuning,-1,20)
        chasing.Step(0.5,x,0.20,ms,false,tuning,-1,20)
    }
    Check(side*(covered.resilienceDelta-chasing.resilienceDelta) < -0.02, "No room for a fast edge turn")
    Check(Abs(chasing.resilienceDelta) < 0.005, "Speculative braking during recovery")
}

; At R=0.2 a single movement lasts at most 700 ms. A longer, unbroken
; straight run must not consume the same travel allowance indefinitely.
r := NormalReel()
loop 40
    r.Step(0.5,0.4+A_Index*0.002,0.2,A_Index*20,false,tuning,-1,20)
Check(r.trajectory.elapsed > 0.70 && !r.horizon && !r.resilienceDelta, "Expired movement budget")

; A dash much faster than a typical high-R move retains the original
; high-speed controller, even if the stat itself is fresh and verified.
r := NormalReel(), baseline := NormalReel()
loop 16 {
    x := 0.25 + 0.024*A_Index
    a := r.Step(0.5,x,0.2,16*A_Index,false,tuning,-1,150)
    b := baseline.Step(0.5,x,0.2,16*A_Index,false,tuning)
}
Check(r.peakSpeed > 0.80 && r.resilience = 1.5 && r.horizon, "Fast-movement fixture")
Check(!r.resilienceDelta && r.aim = baseline.aim && a.duty = b.duty, "Fast movement overrode dash control")

for down in [true,false] {
    for condition in ["center","escape","expired","missing","fast","wall","dash","full"] {
        r := NormalReel()
        bar := condition = "wall" ? (down ? 0.895 : 0.105) : 0.5
        points := condition = "missing" ? "" : condition = "fast" ? 0 : 126.66
        r.Step(bar,bar,0.2,100,down,tuning,100,points)
        if condition = "dash"
            r.peakSpeed := 0.5
        x := condition = "escape" ? (down ? 0.20 : 0.80) : bar
        d := r.Step(bar,x,condition = "full" ? 1 : 0.2,condition = "expired" ? 150 : 116,down,
            tuning,100,points)
        Check((d.reason = "settle") = (condition = "center"), "Incorrect center hold " condition)
        if condition = "center"
            Check(d.mode = (down ? "hold" : "release"), "Unnecessary input transition")
        if condition = "escape"
            Check(d.mode = (down ? "release" : "hold"), "Delayed recovery")
        if condition = "full"
            Check(d.mode = "release" && !r.resilienceDelta, "Interfered with full width")
    }
}
FileAppend("Resilience normalization, control, turns, fallback and center hold passed" Chr(10), "*")

; Deterministic mixed frames check fallback repeatedly after known values.
CheckMixedControl() {
    global tuning
    adaptive := NormalReel(), standard := NormalReel()
    ms := 700.0, changed := -1, down := false, fish := 0.5, bar := 0.5, width := 0.20, seed := 88403
    missing := adjusted := full := resets := settle := 0
    pts := ["", 0, -150, 1, 20, 38, 100, 126.66, 240, 1095, "", "unreadable"]
    loop 30000 {
        seed := Mod(seed*16807, 2147483647), a := seed / 2147483647
        seed := Mod(seed*16807, 2147483647), b := seed / 2147483647
        ; Sample clock rollback, pauses and duplicate positions in time.
        dt := Mod(A_Index,503)=0 ? -15 : Mod(A_Index,83)=0 ? 194 : Mod(A_Index,109)=0 ? 0 : 3+31*a
        ms += dt
        if !Mod(A_Index,71)
            width := [0.01,0.055,0.15,0.4,0.7,0.99,1][1+Mod(A_Index,7)]
        if a < 0.22
            down := !down, changed := ms
        if !Mod(A_Index,293)
            adaptive.Reset(), standard.Reset(), resets++
        bar := Max(width/2, Min(1-width/2, bar + (a-0.50)*0.015))
        fish := Max(-0.04, Min(1.04, fish + (b-0.5)*0.04))
        if !Mod(A_Index,37)
            fish := b
        if !Mod(A_Index,31)
            bar := Max(width/2,Min(1-width/2,fish))
        points := pts[1+Mod(A_Index,pts.Length)]
        ; Both trackers see exactly the same actual button history.
        ref := standard.Step(bar,fish,width,ms,down,tuning,changed)
        out := adaptive.Step(bar,fish,width,ms,down,tuning,changed,points)
        Check(out.duty>=0 && out.duty<=1, "Bad duty")
        Check(Abs(adaptive.resilienceDelta) <= Min(width/4,0.08)+1e-9, "Bad correction")
        Check(adaptive.horizon>=0 && adaptive.horizon<=0.252501, "Bad horizon")
        if !IsNumber(points) {
            missing++
            Check(out.mode=ref.mode && out.duty=ref.duty && out.reason=ref.reason
                && adaptive.aim=standard.aim, "Fallback mismatch")
        }
        if width >= 0.999 {
            full++
            Check(out.mode="release" && !adaptive.resilienceDelta,"Full-width drift")
        } else
            Check(adaptive.aim >= width/2 && adaptive.aim <= 1-width/2,"Out of track")
        if out.reason="settle" {
            settle++
            Check(out.inside && down=(out.mode="hold") && ms-changed>=0 && ms-changed < Min(45,45*adaptive.resilience), "Unsafe dwell")
        }
        adjusted += !!adaptive.resilienceDelta
    }
    Check(missing && adjusted && full && resets && settle, "Incomplete mixed-frame coverage")
    FileAppend(Format("Mixed samples=30000 fallback={} adjusted={} full={} resets={} settled={}",missing,adjusted,full,resets,settle) Chr(10),"*")
}
CheckMixedControl()
