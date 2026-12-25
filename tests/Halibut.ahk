; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; All data below is local. These are the only GUI accessors in this test.
#Include ..\shared\NormalReel.ahk
#Include ..\shared\HalibutReel.ahk
#Include ..\shared\HalibutWarning.ahk
OnError((e, *) => (FileAppend(e.Line " " e.Message " " e.Stack Chr(10), "*"), ExitApp(2)))
Check(ok, message) {
    if !ok
        throw Error(message)
}
global track := {x:572,y:853,w:775,h:31}
global box := {x:1028,y:791,w:47,h:47}
global names := Map(2,"warningContainer", 3,"warning", 4,"Shine", 5,"warning", 6,"warningContainer", 7,"warning")
global parents := Map(2,1, 3,2, 4,1, 5,0, 6,0, 7,6)
global rects := Map(1,track, 2,box, 3,box, 4,box, 5,box, 6,box, 7,box)
global visible := Map(2,true,3,true,4,true,5,true,6,true,7,true)
global asset := "rbxassetid://12345678", scans := 0, failRead := false
GetReelBarContext() => {bar:1}
ReadParent(id) => parents[id]
ReadGuiObjectVisible(id) => visible[id]
ReadInstanceName(id) => names[id]
ReadGuiImage(*) {
    if failRead
        throw Error("Torn frame")
    return asset
}
ReadAbsoluteRect(id) => rects[id]
ReadChildren(id) {
    global scans
    scans++
    items := []
    for child,p in parents {
        if p = id
            items.Push(child)
    }
    return items
}
FindChildByName(id, name) {
    for child in ReadChildren(id) {
        if names[child] = name
            return child
    }
    return 0
}

; Rounded rectangles from the local 2026-08-28 Halibut dump. The two
; probe values were sampled separately and differ by a few pixels.
reader := HalibutWarning()
mark := reader.Sample(1,track,0)
Check(mark && Abs(mark.x-0.61732945)<0.002 && mark.half=23.5/775, "Captured marker geometry")
Check(GetHalibutWarningCenter()=mark.x, "Developer probe disagrees")
start := scans
rects[3] := {x:1044,y:802,w:17,h:17}
loop 60
    Check(reader.Sample(1,track,16*A_Index).x=mark.x, "Scale jitter changed landing spot")
Check(scans=start, "Cached marker needlessly rediscovered")
visible[2] := false
Check(!reader.Sample(1,track,980), "Hidden container retained")
visible[2] := true, visible[3] := false
Check(!reader.Sample(1,track,1020), "Hidden icon retained")
visible[3] := true
for idText in ["","0","rbxassetid://0"] {
    asset := idText
    Check(!reader.Sample(1,track,1030+40*A_Index), "Empty image accepted")
}
asset := "rbxassetid://12345678"
rects[2] := {x:572,y:853,w:775,h:31}
Check(reader.Sample(1,track,1210).half=8.5/775, "Oversized container was used as a marker")
rects[2] := rects[3] := {x:600,y:100,w:32,h:32}
Check(!reader.Sample(1,track,1250), "Vertically unrelated marker")
rects[3] := {x:600,y:830,w:0,h:0}, rects[2] := box
Check(reader.Sample(1,track,1280).x=mark.x, "Missing frame fallback")
parents[2] := 0, parents[6] := 1
Check(reader.Sample(1,track,1281).id=7, "Recreated container inherited stale marker")
parents[6] := 0, parents[5] := 1
Check(reader.Sample(1,track,1282).id=5, "Direct warning not recognized")
failRead := true
Check(!reader.Sample(1,track,1284), "Failed marker read escaped")
failRead := false, parents[5] := 0
start := scans
loop 1000
    Check(!reader.Sample(1,track,2000+A_Index), "Decorative image acquired")
Check(scans-start<=42, "Missing-marker searches not rate limited")
parents[5] := 1
Check(reader.Sample(1,track,3050).id=5, "Missed warning after idle")
Check(!reader.Sample(11,track,3051), "Marker survived reel replacement")
FileAppend("Captured geometry, cache, scale, hidden, empty, replaced and failed markers passed" Chr(10), "*")

g := HalibutGuide()
c := {fish:(956+4-572)/775, fishHalf:4/775, bar:(794+155-572)/775, width:310/775}
g.Frame(c,mark)
Check(g.mode="cover" && g.covered && Abs(c.fish-0.505)<0.006, "Dump should cover both")
Check(Abs(g.lo-(1075-572-155)/775)<1e-8 && Abs(g.hi-(956-572+155)/775)<1e-8, "Wrong joint interval")
c.barV := c.fishV := 0
Check(g.Target(c,c.bar,c.bar)=c.bar && g.allowSettle, "Safe captured aim moved unnecessarily")
Check(!g.fromOutside && Abs(g.Target(c,0,c.bar)-g.lo-0.012)<1e-9 && Abs(g.Target(c,1,c.bar)-g.hi+0.012)<1e-9,
    "Already covered marker changed its usual braking margin")
; An outside warning must keep its added clearance after entering the bar.
; Physical coverage and the braking target are intentionally distinct.
for dir in [-1,1] {
    t := {bar:0.5,fish:0.5,width:0.4,fishHalf:4/775,barV:0,fishV:0,track:track}
    g.Frame(t,{x:0.5+dir*0.17,half:0.03,id:18})
    Check(g.covered && !g.fromOutside, "Exactly touching marker treated as outside")
    g.Frame(t,{x:0.5+dir*(0.17+1/775),half:0.03,id:19})
    Check(!g.covered && g.fromOutside, "One pixel of overhang missed")
    m := {x:0.5+dir*0.24,half:23.5/775,id:20}
    g.Frame(t,m)
    baseAim := m.x-dir*(t.width/2-m.half-0.012)
    oldAim := baseAim+dir*7.05/track.w
    aim := g.Target(t,t.fish,t.bar)
    Check(g.mode="cover" && !g.covered && g.fromOutside && Abs(dir*(aim-oldAim)*track.w-7)<1e-8,
        "Harpoon clearance did not add 7 px to the previous aim")
    t.bar := oldAim
    g.Frame(t,m)
    Check(g.covered && g.Target(t,t.fish,t.bar)=aim && !g.allowSettle, "Stopped at old edge")
    t.bar := aim
    g.Frame(t,m)
    Check(g.Target(t,t.fish,t.bar)=aim && g.allowSettle, "Unstable padded aim")
    t.fish := m.x-dir*0.38
    g.Frame(t,m)
    Check(g.mode="tight" && g.fromOutside, "Center-only interval forgot the approach")
    t.fish := 0.5
    g.Frame(t,m)
    Check(g.Target(t,t.fish,t.bar)=aim, "Switching back to full coverage lost the cushion")
    t.barV := 0.20*dir
    Check(Abs(dir*(g.Target(t,t.fish,t.bar)-aim)-0.008)<1e-9, "Speed margin lost")
    t.barV := 0
    m.half := 0.06
    g.Frame(t,m)
    Check(Abs(dir*(g.Target(t,t.fish,t.bar)-m.x)+0.118-7/track.w)<1e-9, "Large marker cap plus 7 px")
    m.half := 23.5/775, m.id := 21
    g.Frame(t,m)
    Check(!g.fromOutside && Abs(g.Target(t,t.fish,t.bar)-baseAim)<1e-9, "New inside marker inherited cushion")
    m.x := 0.50-dir*0.24
    g.Frame(t,m)
    Check(g.changed && g.fromOutside, "Reused icon moving outside missed the cushion")
    g.Frame(t,0)
    Check(!g.fromOutside && !g.outsideInset && g.Target(t,t.fish,t.bar)=t.fish, "Marker clearance survived disappearance")
}
FileAppend("Left/right approach, extra clearance, speed, cap and release passed" Chr(10), "*")

; Three outside warnings from 2026-12-24. Re-evaluate the stationary
; target at the first and last observed bar positions at several scales.
for row in [[0.31639,0.49990,0.46542],[0.71977,0.50023,0.57079],[0.72613,0.49997,0.57714]] {
    m := {x:row[1],half:0.03,id:1}
    for pixels in [480,775.09,1550] {
        g.Reset()
        t := {bar:row[2],fish:0.5,width:0.4,fishHalf:0.005,barV:0,fishV:0,track:{w:pixels}}
        g.Frame(t,m)
        Check(g.fromOutside && !g.covered, "Captured approach started inside")
        aim := g.Target(t,0.5,t.bar)
        clearance := (t.width/2-m.half-Abs(m.x-aim))*pixels
        Check(Abs(clearance-0.021*pixels-7)<1e-8, "Pixel allowance scaled with track size")
        t.bar := row[3]
        g.Frame(t,m)
        Check(g.covered && g.Target(t,0.5,t.bar)=aim && !g.allowSettle, "Stopped at prior clearance")
    }
}
FileAppend("Recorded left and right warnings: +7 px at three track widths passed" Chr(10), "*")
c := {fish:0.40, fishHalf:0.01, bar:0.54, width:0.30}
g.Frame(c,{x:0.66,half:0.03,id:1})
Check(g.covered && Abs(g.lo-c.bar)<1e-9 && Abs(g.hi-c.bar)<1e-9, "Exact touching boundaries")
c.bar := 0.5
for pair in [[0.66,"cover"],[0.68,"tight"],[0.91,"fish_priority"],[0,"fish_priority"]] {
    g.Frame(c,{x:pair[1],half:0.03,id:1})
    Check(g.mode=pair[2] && IsNumber(g.warnX), "Exact fit, tight or unreachable")
}
g.Frame(c,0)
Check(g.changed && g.mode="none" && !IsNumber(g.warnX), "Disappearance")
; Mirror the same approach and retreat to detect a directional bias.
for dir in [-1,1] {
    t := {bar:0.50,fish:0.50,width:0.30,fishHalf:0.01}
    g.Frame(t,{x:0.50+dir*0.33,half:0.03,id:8})
    Check(g.mode="fish_priority", "Distant marker took priority")
    for goal in [0.50-dir*0.09,0.50,0.50+dir*0.04]
        Check(g.Target(t,goal,0.50)=goal, "Chased unreachable marker")
    aim := g.Target(t,0.50+dir*0.09,0.50)
    Check(Abs(aim-0.50-dir*(0.09+0.30/8))<1e-9 && g.lo<=aim && aim<=g.hi, "Unbounded approach")
}
g.Frame(c,{x:0.50,half:0.03,id:1})
g.Frame(c,{x:0.60,half:0.03,id:1})
Check(g.changed,"Same icon moved to a different location")
c.width := 1
g.Frame(c,mark)
Check(g.mode="full_width" && !IsNumber(g.warnX), "Full bar kept warning")

tuning := Map("prediction_strength",7.5,"derivative_gain",0.55,"proportional_gain",0.42,
    "close_threshold",0.01,"velocity_damping",44,"edge_boundary",0.1,"neutral_duty_cycle",0.5)
real := NormalReel(), observed := NormalReel()
c := {width:0.3, fishHalf:4/775}
loop 360 {
    ms := A_Index*13
    c.fish := 0.5+0.18*Sin(ms/600)
    c.bar := 0.5+0.13*Sin((ms-80)/600)
    held := Mod(A_Index,2)
    warning := Mod(A_Index,4) ? {x:Mod(A_Index*0.03,1), half:0.03, id:A_Index} : 0
    g.Frame(c,warning)
    a := real.Step(c.bar,c.fish,c.width,ms,held,tuning,-1,126.66)
    b := observed.Step(c.bar,c.fish,c.width,ms,held,tuning,-1,126.66,g)
    Check(observed.fishV=real.fishV && observed.trajectory.elapsed=real.trajectory.elapsed
        && observed.barV=real.barV && a.inside=b.inside, "Warning contaminated real signal")
    if !warning
        Check(a.mode=b.mode && a.duty=b.duty && real.aim=observed.aim, "Missing-marker fallback")
    if g.mode="cover" || g.mode="tight"
        Check(observed.aim>=g.lo-1e-9 && observed.aim<=g.hi+1e-9, "Unreachable joint target")
}
FileAppend("Intervals, edge cases, velocity isolation and fallback passed" Chr(10), "*")

; Check interval endpoints directly against rendered rectangles, including
; clipped markers along each edge and bars too narrow to contain the pair.
count := 0
cap := 0.010+7/track.w+1e-9
for width in [0.08,0.2,0.3,0.4,0.75,0.98] {
    half := width/2
    loop 51 {
        f := (A_Index-1)/50
        c := {bar:0.5, fish:f, width:width, fishHalf:4/775, barV:0, fishV:0, track:track}
        loop 51 {
            x := (A_Index-1)/50
            g.Frame(c,{id:1, x:x, half:23.5/775})
            left := Max(0,Min(f-c.fishHalf,x-g.warnHalf))
            right := Min(1,Max(f+c.fishHalf,x+g.warnHalf))
            canFit := right-left <= width+1e-9
            Check((g.mode="cover")=canFit, "Incorrect feasibility along a wall")
            Check(g.lo>=half-1e-9 && g.hi<=1-half+1e-9 && g.lo<=g.hi, "Invalid center interval")
            if g.mode="cover" || g.mode="tight" {
                margin := Min(0.012,(g.hi-g.lo)/2)
                a := g.Target(c,0,0.5), b := g.Target(c,1,0.5)
                Check(a>=g.lo+margin-1e-9 && b<=g.hi-margin+1e-9 && a<=b,
                    "Clearance displaced fish or crossed a wall")
                Check(a<=g.lo+margin+cap && b>=g.hi-margin-cap, "Oversized clearance")
            }
            if canFit {
                Check(g.lo+half >= right-1e-9 && g.hi-half <= left+1e-9, "Coverage lost at an endpoint")
                Check(g.covered=(left>=c.bar-half-1e-9 && right<=c.bar+half+1e-9), "Wrong live status")
            }
            count++
        }
    }
}
FileAppend("Checked " count " interval combinations" Chr(10), "*")

; Dwell is conditional on this frame, including the stopping position.
; Neither R nor a timer can delay a newly arrived marker or fish escape.
c := {bar:0.50, fish:0.50, width:0.40, fishHalf:4/775}
mark := {x:0.63, half:0.03, id:9}
g.Reset()
r := NormalReel()
for ms in [0,12,24] {
    g.Frame(c,mark)
    decision := r.Step(c.bar,c.fish,c.width,ms,false,tuning,0,"",g)
    if ms = 0
        Check(!g.DwellMs(1.2666,true), "Arrival ignored")
    else
        Check(decision.reason="settle" && !r.resilience && decision.mode="release", "Unknown-R dwell")
}
g.Target(r,0.50,0.44)
Check(!g.DwellMs(1.2666,true), "Projected exit allowed settle")
mark.x := 0.27
g.Frame(c,mark)
decision := r.Step(c.bar,c.fish,c.width,36,true,tuning,24,126.66,g)
Check(g.changed && !g.covered && decision.mode="release" && decision.reason!="settle", "Late retarget")
c.fish := 0.88
g.Frame(c,mark)
decision := r.Step(c.bar,c.fish,c.width,48,false,tuning,36,126.66,g)
Check(!decision.inside && decision.mode="hold" && g.mode="fish_priority", "Fish not recovered")
g.Reset()
Check(g.mode="none" && !g.covered && !IsNumber(g.warnX), "Marker survived reset")
Check(g.DwellMs(0,true)=70 && g.DwellMs(0.2,true)=15 && g.DwellMs(1.25,true)=75
    && !g.DwellMs(1.25,false), "Center dwell bounds")
c.fish := c.bar, mark.x := 0.63
r.Reset()
for ms in [0,20,79,80] {
    g.Frame(c,mark)
    d := r.Step(c.bar,c.fish,c.width,ms,false,tuning,0,126.66,g)
    Check((d.reason="settle")=(ms>0 && ms<80), "Covered dwell boundary at " ms)
}
FileAppend("Conditional dwell, predicted exit and fish recovery passed" Chr(10), "*")
