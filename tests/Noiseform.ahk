; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Include ..\shared\NormalReel.ahk
#Include ..\shared\NoiseformReel.ahk
#Include ..\shared\NoiseformBeam.ahk
OnError((e, *) => (FileAppend(e.Line " " e.Message " " e.Stack Chr(10), "*"), ExitApp(2)))
Check(ok, message) {
    if !ok
        throw Error(message)
}
PrintResult(msg) => FileAppend(msg Chr(10),"*")

; GUI names from the local Noiseform template tree. All geometry, IDs and
; durations in this test are synthetic and no inputs are sent to the desktop.
global track := {x:100,y:300,w:1000,h:40}
global nodes := Map(), reads := 0, fail := false
Node(id, parent, name, kind, visible, asset := "", x := 0.5, width := 0.12) {
    nodes[id] := {parent:parent,name:name,kind:kind,visible:visible,asset:asset,
        rect:{x:100+1000*(x-width/2),y:300,w:1000*width,h:40}}
}
ReadParent(id) => nodes[id].parent
ReadInstanceName(id) => nodes[id].name
ReadGuiObjectVisible(id) => nodes[id].visible
ReadClassName(id) => nodes[id].kind
ReadAbsoluteRect(id) => nodes[id].rect
ReadGuiImage(id) {
    if fail
        throw Error("Interrupted read")
    return nodes[id].asset
}
ReadChildren(id) {
    global reads
    reads++
    items := []
    for k,node in nodes {
        if node.parent = id
            items.Push(k)
    }
    return items
}
FindChildByName(id,name) {
    for k in ReadChildren(id) {
        if nodes[k].name = name
            return k
    }
    return 0
}

Node(1,0,"reel","ScreenGui",true)
Node(2,1,"bar","Frame",true)
Node(3,1,"BeamWarning1","ImageLabel",true,"rbxassetid://11111111111111")
Node(4,2,"BeamWarning2","ImageLabel",false,"rbxassetid://22222222222222")
Node(5,2,"BeamWarning3","ImageLabel",false,"rbxassetid://33333333333333")
Node(6,1,"BeamWarning3Copy","ImageLabel",true,"rbxassetid://33333333333333")
Node(7,1,"Laser","Frame",false)
Node(8,2,"BeamStar_Strike","ImageLabel",true,"rbxassetid://11111111111111")
for i,x in [0.18,0.49,0.86] {
    Node(10+i,2,"beamZone","Frame",true,"",x)
    Node(20+i,10+i,"Symbol","ImageLabel",true,"https://test.invalid/asset?version=987654&id=" i*11111111111111)
}
for value in ["","0","rbxassetid://0","rbxassetid://000","x?foo=123456","https://test.invalid/?id=0"]
    Check(NoiseformBeam.ImageKey(value)="","Invalid image matched")
Check(NoiseformBeam.ImageKey("000123456789")=NoiseformBeam.ImageKey("rbxassetid://123456789"),"Image normalization")
s := NoiseformBeam()
f := s.Sample(2,track,0)
Check(f && f.zones.Length=3 && f.flash=1 && !f.conflict && !f.laser,"Wrong GUI structure")
Check(f.key=f.zones[1].key && f.key!="" && Abs(f.zones[1].x-0.18)<1e-9 && f.zones[1].half=0.06,"Wrong symbol or rectangle")
count := reads
loop 11
    s.Sample(2,track,A_Index)
Check(count=reads,"Child lists rescanned before the next interval")
nodes[4].visible := true
Check(s.Sample(2,track,12).conflict,"Conflicting flashes picked by order")
nodes[3].visible := false
f := s.Sample(2,track,24)
Check(f.key=f.zones[2].key && f.flash=2 && !f.conflict,"Bar-level flash not accepted")
nodes[12].visible := false
Check(s.Sample(2,track,36).zones.Length=2,"Hidden zone included")
nodes[12].visible := true, nodes[22].visible := false
Check(s.Sample(2,track,48).zones[2].key="","Hidden symbol included")
nodes[22].visible := true, nodes[12].rect.w := 0
Check(s.Sample(2,track,60).zones[2].key="","Zero-width zone accepted")
nodes[12].rect.w := 120, nodes[7].visible := true
for i,parent in [1,2,12] {
    nodes[7].parent := parent
    Check(s.Sample(2,track,60+12*i).laser,"Missed visible laser")
}
nodes[7].rect.w := 0
Check(!s.Sample(2,track,108).laser,"Empty laser accepted")
fail := true
Check(!s.Sample(2,track,120),"Read error kept old target")
fail := false
Check(!s.Sample(99,track,121),"Reel replacement kept the snapshot")
PrintResult("Image normalization, frames, flashes, laser, visibility, cache and errors passed")

FrameAt(x := 0.80,key := "B",laser := false,id := 2) {
    return {key:key,flash:key!="" ? 1 : 0,conflict:false,laser:laser,
        zones:[{id:id-1,key:"A",x:0.12,half:0.06},{id:id,key:"B",x:x,half:0.06},{id:id+1,key:"C",x:0.48,half:0.06}]}
}
Idle(key := "",laser := false) => {key:key,flash:key!="" ? 1 : 0,conflict:false,laser:laser,zones:[]}
State(x := 0.5) => {bar:x,fish:x,width:0.30,fishHalf:0.005,barV:0,fishV:0,scale:1,dt:0.016}
Probe(g,c,f,ms) {
    g.Frame(c,f,ms)
    return g.Target(c,c.fish,c.bar)
}

c := State(), g := NoiseformGuide()
Probe(g,c,Idle("B"),0)
Check(g.mode="hint" && !g.active,"Pre-flash started movement")
Check(Probe(g,c,FrameAt(0.8,""),50)=c.fish && g.zone && g.mode="wait","Pre-flash was lost")
Check(Probe(g,c,FrameAt(0.8,""),90)=c.fish && !g.active,"Departed immediately")
Probe(g,c,FrameAt(0.8,"A"),105)
Check(g.zone.id=1,"Wrong zone after a changed warning")
f := FrameAt(), f.conflict := true
Check(Probe(g,c,f,120)=c.fish && !g.zone,"Conflicting flash used")
f := FrameAt(), f.zones[1].key := "B"
Check(Probe(g,c,f,150)=c.fish && !g.zone,"Duplicate match used")
Probe(g,c,FrameAt(),165)
Check(g.zone && g.zone.id=2,"Missing new match")
Probe(g,c,FrameAt(0.80,"",false,6),180)
Check(!g.zone && !g.active,"New zone set inherited old answer")
Probe(g,c,Idle(),205)
Probe(g,c,Idle("A"),230)
Probe(g,c,FrameAt(0.80,""),1700)
Check(!g.zone && !g.active,"Expired flash was reused")
g.Reset()
PrintResult("Early, blinking, conflicting, replaced and stale symbols passed")

global recorded := []
Capture(w) => recorded.Push(NoiseformGuide.Summary(w))
SimWave(g,delay,joined := false,beam := true,gap := false,swap := false) {
    g.Reset()
    c := State()
    if !joined
        Probe(g,c,Idle(),0)
    marks := FrameAt(), blank := FrameAt(0.80,"")
    t := 0
    while t <= delay+150 {
        if !gap || t < 200 || t > 420 {
            f := t=0 ? marks : (t>=delay && swap ? Idle("",true) : blank)
            f.laser := beam && t>=delay
            if t>=delay-100
                c.bar := 0.80
            Probe(g,c,f,t+20)
            if t = 0
                Check(!g.active && g.waitMs>0,"Instant departure on a new zone")
            if t=delay && beam
                Check(g.active && g.covered && g.mode="laser","Laser onset not covered")
            if t=delay+140 && beam
                Check(g.active,"Beam released early")
            if t=delay+150 && beam
                Check(!g.active,"Lingering effects kept the target after the beam")
        }
        t += 10
    }
    Probe(g,c,Idle(),delay+210)
    Check(!g.active && !g.zone,"Missing zones still controlling the reel")
    Probe(g,c,Idle(),delay+250)
    Check(!g.active && !g.zone && !g.wave,"State retained after volley")
}
timing := NoiseformTiming(), g := NoiseformGuide(timing,Capture)
SimWave(g,1350,true)
Check(!timing.samples.Length && InStr(recorded[-1],"learned=0") && InStr(recorded[-1],"timing=partial"),
    "Mid-catch biased timing")
SimWave(g,1450,false,false)
Check(!timing.samples.Length && InStr(recorded[-1],"laserMs=-1") && InStr(recorded[-1],"timing=no_laser"),
    "Missing laser became a measurement")
SimWave(g,1550,false,true,true)
Check(!timing.samples.Length,"Interrupted observation affected timing")
SimWave(g,1600,false,true,false,true)
Check(timing.samples.Length=1 && timing.delay=1600 && InStr(recorded[-1],"laserMs=1600 onLaser=1")
    && InStr(recorded[-1],"learned=1"),"Laser at zone removal not learned")
Check(InStr(recorded[-1],"departDx=+0.3000") && InStr(recorded[-1],"barW=0.3000")
    && InStr(recorded[-1],"timing=ok"),"Missing timing or travel diagnostics")
SimWave(g,1640)
Check(timing.delay=1620 && InStr(recorded[-1],"estimateMs=1600"),"New estimate did not carry into next wave")
SimWave(g,3100)
Check(timing.delay=1640,"Outlier replaced the median")
for ms in [1600,1580,1600,1590,1550]
    timing.Observe(ms)
Check(timing.delay=1590 && timing.samples.Length=5 && !timing.Observe(20) && !timing.Observe(3900),"Timing window or outlier guard")
Check(recorded.Length=6,"Duplicate event log")
PrintResult("Timing logs, clean samples, hold duration, stale effects and calibration passed")

g := NoiseformGuide(), c := State()
Probe(g,c,Idle(),0)
f := FrameAt(0.75,"B",true)
for ms in [10,20,30,40] {
    Probe(g,c,f,ms)
    Check(!g.active && g.wave.laserMs<0,"Existing laser effect caused immediate engagement")
}
g.Reset()
Probe(g,c,Idle("",true),0)
Probe(g,c,FrameAt(0.75,"B",true),20)
Check(!g.active && g.wave.laserMs<0,"Laser leaked across idle frames")
Probe(g,c,FrameAt(0.75,""),3700)
Check(!g.zone && !g.active,"A suspended controller reused a previous symbol")
g.Reset()
Probe(g,c,Idle(),0)
f := FrameAt()
loop 80 {
    f.flash := Min(3,1+(A_Index-1)//25)
    Probe(g,c,f,A_Index*20)
}
Check(g.wave.flashMs[1]=0 && g.wave.flashMs[2]=500 && g.wave.flashMs[3]=1000,"Wrong flash offsets")
Check(Probe(g,c,Idle(),1620)=c.fish && !g.active,"Held stale target in a display gap")
Probe(g,c,Idle("",true),1640)
Check(g.active && g.wave.laserMs=1620 && g.timing.delay=1620,"One-frame swap lost laser onset")
Probe(g,c,Idle(),1800)
Check(!g.wave && !g.active,"Lingering target after delayed laser")
Probe(g,c,Idle(),2000)
loop 30
    Probe(g,c,FrameAt(),2000+A_Index*20)
Probe(g,c,Idle("",true),2690)
Check(!g.active && g.timing.delay=1620,"Late unrelated laser trained or acquired a stale target")
Probe(g,c,0,2700)
Check(!g.wave && !g.zone && !g.active && !g.previous,"Read failure retained the last screen")
PrintResult("Flash sequence, pre-existing laser, delayed handoff and read failure passed")

for variant in ["fade","late","conflict","replacement","duplicate","wrongHint"] {
    g := NoiseformGuide(0,Capture), c := State(0.8)
    Probe(g,c,Idle(),0)
    loop 70
        Probe(g,c,FrameAt(),A_Index*20)
    f := FrameAt(0.8,""), f.zones[2].key := ""
    Probe(g,c,f,1420)
    Check(!g.active && !g.zone,"Invisible symbol pulled the bar without a laser")
    if variant="conflict"
        f.conflict := true
    if variant="replacement"
        f.zones[2].id := 42
    if variant="duplicate"
        f.zones[1].key := f.zones[3].key := "B"
    if variant="wrongHint"
        f := Idle("A")
    f.laser := true
    Probe(g,c,f,variant="late" ? 1480 : 1440)
    Check(g.active=(variant="fade") && g.timing.samples.Length=(variant="fade"),
        "Wrong handoff when a symbol disappeared: " variant)
    if variant="late" {
        g.Reset()
        Check(InStr(recorded[-1],"timing=unmatched"),"Stale handoff not marked")
    }
    if variant="fade" {
        Probe(g,c,f,1540)
        Check(g.active && g.covered && g.timing.delay=1420,"Fading target lost during laser")
        Probe(g,c,f,1600)
        Check(!g.active,"Fading target held after laser")
    }
}
PrintResult("Fading symbol, identity, conflict and handoff timeout passed")

; Pass one synthetic GUI sequence all the way through the production
; reader, cache, guide, timing estimator and summary formatter.
s := NoiseformBeam(), g := NoiseformGuide(0,Capture), c := State(0.72)
nodes[7].parent := 1, nodes[7].rect.w := 120
for id in [3,4,5]
    nodes[id].asset := "rbxassetid://22222222222222"
before := recorded.Length
loop 400 {
    ms := (A_Index-1)*5
    for id in [11,12,13]
        nodes[id].visible := ms>=60 && ms<1660
    for i,id in [3,4,5] {
        delta := ms-60-540*(i-1)
        nodes[id].visible := delta>=0 && delta<90
    }
    nodes[7].visible := ms>=1660 && ms<1810
    if ms>=1550
        c.bar := 0.49
    Probe(g,c,s.Sample(2,track,ms),ms)
    if ms=60
        Check(g.zone.id=12 && !g.active && g.mode="wait","GUI cue skipped the wait")
    if ms=1700
        Check(g.active && g.mode="laser" && g.covered && !g.both,"Wrong GUI laser coverage")
}
Check(!g.active && !g.wave && recorded.Length=before+1 && g.timing.samples.Length=1
    && g.timing.delay>=1600 && g.timing.delay<=1615 && InStr(recorded[-1],"flash=3")
    && InStr(recorded[-1],"onLaser=1 fishOnLaser=0 learned=1"),"GUI sequence timing failed")
SimWave(g,3320)
Check(g.timing.samples.Length=1 && InStr(recorded[-1],"timing=out_of_range"),"Implausible delay reached the estimator")
PrintResult("GUI sequence, sampling delay, coverage log and rejected late strike passed")

; Observed 2026-12-24. Rows store onset, end and next estimate in ms.
; Only these three timing fields are replayed. Positions are synthetic.
observations := [[2133,2300,2133],[2100,2250,2116],[2130,2148,2130],[2132,2132,2131],
    [2117,2264,2130],[2115,2280,2117],[2097,2248,2117],[-1,1601,2117],
    [2117,2272,2117],[2117,2283,2117],[-1,2017,2117],[2113,2264,2115],
    [2116,2249,2116],[2134,2285,2117],[2118,2286,2117],[2114,2263,2116]]
g := NoiseformGuide(0,Capture), before := recorded.Length
for i,row in observations {
    laser := row[1], endAt := row[2]
    c := State(0.75), c.width := 0.2024, c.barV := 0.2277
    Probe(g,c,Idle(),0)
    f := FrameAt(0.2464)
    age := 0
    loop {
        f.laser := laser >= 0 && age>=laser
        Probe(g,c,f,age+20)
        if i=1 && age<=450
            Check(!g.active,"First estimate still left too early on observed timing")
        if age=endAt
            break
        age := Min(age+16, endAt, laser>age ? laser : endAt)
    }
    w := g.wave
    Check(w.laserMs=laser && w.learned=(laser>=0) && Abs(g.timing.delay-row[3])<=1,
        "Observed timing replay diverged on wave " i)
    if laser>=0
        Check(w.departMs>=0 && w.departMs<laser,"Did not depart before observed strike")
    g.Reset()
}
Check(g.timing.delay=2116 && recorded.Length=before+16,"Observed session end state")
PrintResult("Observed timings: 14 laser onsets and 2 interrupted warnings replayed")

Depart(x, speed, delay) {
    g := NoiseformGuide(), c := State(), c.barV := speed
    g.timing.Observe(delay)
    Probe(g,c,Idle(),0)
    f := FrameAt(x)
    loop 400 {
        elapsed := (A_Index-1)*10
        aim := Probe(g,c,f,10+elapsed)
        if g.active {
            Check(g.changed && aim>=g.lo-1e-9 && aim<=g.hi+1e-9,"Wrong aim at departure")
            c.bar := 0.50, c.barV := 0
            Probe(g,c,f,20+elapsed)
            Check(g.active && !g.changed,"Committed motion toggled on ETA update")
            return elapsed
        }
        Check(aim=c.fish && g.mode="wait","Wait interrupted fish tracking")
    }
    throw Error("No departure")
}
for dir in [-1,1] {
    near := Depart(0.50+dir*0.08,0,2000)
    far := Depart(0.50+dir*0.32,0,2000)
    away := Depart(0.50+dir*0.32,-dir*0.15,2000)
    toward := Depart(0.50+dir*0.32,dir*0.15,2000)
    Check(near>far && toward>far && far>away && away>0,"Timing did not account for speed and distance")
    Check(Depart(0.50+dir*0.32,0,1450)<far,"A later strike should allow a later departure")
}
PrintResult("Distance, direction, measured timing and departure latch passed")

g := NoiseformGuide(), c := State(0.8), c.fish := 0.2
f := FrameAt(0.8,"B",true)
Probe(g,c,f,0)
Check(g.active && !g.joint && !g.DwellMs(1,false,false),"Held input across a target switch")
Probe(g,c,f,20)
Check(g.DwellMs(1,false,false)=90,"Distant fish interrupted a stationary zone")
g.Target(c,c.fish,0.9)
Check(!g.DwellMs(1,false,false),"Held despite predicted overshoot")
c.fish := 0.81
Probe(g,c,f,40)
Check(g.joint && !g.DwellMs(1,true,false),"Held despite moving joint target")
Probe(g,c,Idle(),160)
Check(!g.active && !g.DwellMs(1,true,true),"Did not release on handoff")
Probe(g,c,Idle(),180)
Check(g.DwellMs(1,true,true)=45 && !g.DwellMs(1,true,false),"Ordinary tracking changed")
PrintResult("Stationary zone, moving fish, braking and handoff dwell passed")

count := 0
for width in [0.02,0.08,0.12,0.16,0.22,0.30,0.40,0.70,0.98] {
    h := width/2
    loop 41 {
        c := State(), c.width := width, c.fish := (A_Index-1)/40
        loop 41 {
            x := (A_Index-1)/40
            g := NoiseformGuide()
            aim := Probe(g,c,FrameAt(x,"B",true),0)
            Check(g.active && aim>=h-1e-9 && aim<=1-h+1e-9, "Impossible bar position")
            Check(Abs(x-aim)<=h+1e-9,"Zone center outside targeted bar")
            if h>=0.06
                Check(aim-h<=Max(0,x-0.06)+1e-9 && aim+h>=Min(1,x+0.06)-1e-9,"Visible zone not contained")
            if g.joint
                Check(aim-h<=Max(0,c.fish-0.005)+1e-9 && aim+h>=Min(1,c.fish+0.005)-1e-9,"False joint target")
            count++
        }
    }
}
PrintResult("Checked " count " bar, fish and beam combinations including boundaries")

tuning := Map("prediction_strength",7.5,"derivative_gain",0.55,"proportional_gain",0.42,
    "close_threshold",0.01,"velocity_damping",44,"edge_boundary",0.1,"neutral_duty_cycle",0.5)
ref := NormalReel(), observed := NormalReel(), g := NoiseformGuide()
c := State()
loop 400 {
    ms := A_Index*10
    c.bar := 0.5 + 0.11*Sin(ms/460), c.fish := 0.5+0.18*Sin(ms/530)
    frame := (ms<100 || ms>=1750) ? Idle() : FrameAt(0.84,ms<=300 ? "B" : "",ms>=1600)
    g.Frame(c,frame,ms)
    held := Mod(A_Index,2)
    a := ref.Step(c.bar,c.fish,c.width,ms,held,tuning,-1,126.66)
    b := observed.Step(c.bar,c.fish,c.width,ms,held,tuning,-1,126.66,g)
    Check(observed.fishV=ref.fishV && observed.trajectory.elapsed=ref.trajectory.elapsed
        && observed.barV=ref.barV && a.inside=b.inside, "Beam contaminated the physical fish track")
    if !g.active
        Check(a.mode=b.mode && a.duty=b.duty && observed.aim=ref.aim, "Waiting or returning drifted from fish")
}
PrintResult("Waiting, physical velocity, verified points and post-beam recovery passed")
