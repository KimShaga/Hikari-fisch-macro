; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; Offline only. No window activation, input, process or game. Both right
; button methods and the entire GUI reader surface are replaced.
class NormalFishingController {
    Reset() => 0
}
#Include ..\shared\BlackFairyController.ahk

OnError((err,*) => (FileAppend(err.Line " " err.Message " " err.Stack Chr(10),"*"),ExitApp(2)))
Check(ok, why) {
    if !ok
        throw Error(why)
}

; The recording ends each sweep at the user's judgement. Only the
; pre-judgement, settled-size positions are used in the fixture.
RecordedSweeps() {
    data := FileRead(A_ScriptDir "\fixtures\black-fairy-sweeps.csv","UTF-8")
    sweeps := []
    for i, line in StrSplit(Trim(data," " Chr(13) Chr(10)),Chr(10),Chr(13)) {
        if i = 1
            continue
        f := StrSplit(line,",")
        if sweeps.Length < Integer(f[1])
            sweeps.Push({stage:Integer(f[2]),result:f[3],points:[]})
        sweeps[-1].points.Push({at:Number(f[4]),dx:Number(f[5]),span:Number(f[6])})
    }
    return sweeps
}

; A counterfactual center crossing requires a model for early manual
; taps. Fit a line to each measured trajectory separately. Do not count
; these simulated clicks as game-confirmed successes.
CheckTiming() {
    recordings := RecordedSweeps()
    Check(recordings.Length = 15, "Missing Black Fairy recording")
    hits := left := reached := modeled := 0
    for index, r in recordings {
        hits += r.result = "hit"
        left += r.points[1].dx < 0
        t := y := tt := ty := 0.0
        sweep := BlackFairySweep(0)
        for p in r.points {
            t += p.at, y += p.dx, tt += p.at**2, ty += p.at*p.dx
            p.offset := p.dx/p.span
            if sweep.Observe(p,p.at) {
                Check(r.result = "hit" && Abs(p.dx)<13, "Unexpected recorded decision " index)
                sweep.used := true
                reached++
            }
        }
        n := r.points.Length
        v := (n*ty-t*y)/(n*tt-t**2)
        center := (t-y/v)/n
        Check(n >= 10 && Abs(v)>0.32 && Abs(v)<0.35 && center>735 && center<765, "Bad trace " index)
        for hz in [30,50,60,120,240] {
            for scale in [0.60,1,1.5] {
                loop 5 {
                    phase := (A_Index-1)*200/hz
                    sweep := BlackFairySweep(0), count := 0
                    loop hz {
                        ms := (A_Index-1)*1000/hz + phase
                        w := 504*scale
                        dx := (ms-center)*v*scale
                        sample := {offset:dx/w,span:w,dx:dx}
                        if sweep.Observe(sample,ms) {
                            sweep.used := true
                            count++
                            Check(Abs(ms+12-center)<28, "Estimated crossing outside center " index " " hz)
                        }
                    }
                    Check(count = 1, "Bad modeled action count " index)
                    modeled++
                }
            }
        }
    }
    Check(hits = 12 && left = 7 && reached = 7 && modeled = 1125, "Incomplete replay")
    FileAppend("Black Fairy recording: 15 sweeps, 12 hits, 3 fails, 7 entered window before manual response. "
        modeled " modeled crossings passed." Chr(10),"*")
}

global names := Map(1,"reel",2,"bar",3,"fish",4,"playerbar",5,"skillcheck",6,"Knife",
    7,"Indicator",8,"bgGlow",9,"Indicator",10,"blackFairyKnifeDrop",11,"blackFairyHit",
    12,"blackFairyFail",13,"blackFairyPopup",14,"Indicator",15,"blackFairyHit")
global parents := Map(1,90,2,1,3,2,4,2,5,2,6,5,7,5,8,5,9,5,10,1,11,1,12,1,13,1,14,5,15,1)
global boxes := Map(), hidden := Map(), children := [], sounds := []
global now := 0, manual := false, focus := true, inside := true, visible := true
global broken := 0, late := "", actions := [], history := [], logging := false
global APPDATA_DIR := A_Temp "\Fairy-Replay-" A_TickCount "-" Random(1000,9999)
global ctx := {gui:90,reel:1,bar:2,fish:3,playerbar:4}
global c := {track:{x:572.46,y:853,w:775.09,h:31},bar:0.29,width:0.38,fish:0.59}
global Macro := {cycleEnabled:true,phase:"FISHING",isHolding:true,isHoldingRight:false,
    completionReached:false,progressPercent:32,terminus:{stage:9}}
class TestSession {
    hwnd := 1
    Current() => Macro.reelSession = this && Macro.cycleEnabled && Macro.phase = "FISHING" && focus
}
class FairyProbe extends BlackFairyController {
    RightDown() => manual
    TapRight() => actions.Push(now)
    Record(kind, at, sample := 0) {
        history.Push(kind)
        super.Record(kind, at, sample)
    }
}
global Controller := FairyProbe()
global session := TestSession()
session.ctx := ctx
Macro.reelSession := session

ReelClockMs() => now
IsReelDebugLogEnabled() => logging
ReadInstanceName(id) => names[id]
ReadParent(id) => parents[id]
ReadClassName(id) => id = 14 ? "ImageLabel" : id = 15 ? "Frame" : id >= 10 ? "Sound"
    : id >= 6 ? "ImageLabel" : "Frame"
ReadChildren(id) => id = 5 ? children : id = 1 ? sounds : [3,4,5]
ReadGuiObjectVisible(id,*) => !hidden.Has(id)
ReadAbsoluteRect(id) {
    if id = broken
        throw Error("Torn read")
    return boxes[id]
}
IsMouseInRobloxClient(*) => inside
IsReelGuiVisible(*) => visible
ReadReelCenters(context) {
    global focus, manual
    switch late {
        case "focus": focus := false
        case "manual": manual := true
        case "gone": hidden[5] := true
        case "jump": boxes[7].x += 130
        case "stop": Macro.cycleEnabled := false
        case "complete": Macro.completionReached := true
        case "reset": Controller.Reset()
        case "fish": return 0
    }
    return c
}

BeginCase() {
    global children, sounds, now, manual, focus, inside, visible, broken, late, actions, history
    Controller.Reset()
    manual := false, focus := inside := visible := true, broken := 0, late := ""
    Macro.cycleEnabled := true, Macro.phase := "FISHING", Macro.isHoldingRight := Macro.completionReached := false
    Macro.reelSession := session, session.ctx := ctx
    history := [], actions := [], hidden.Clear(), hidden[5] := true
    parents[2] := 1, parents[5] := 2, parents[7] := 5
    children := [6,7,8], sounds := [2], now := 0
    boxes[5] := {x:708,y:513,w:504,h:105}
    boxes[6] := {x:733.5,y:428,w:453,h:275}
    boxes[7] := {x:590,y:510,w:236,h:111}
    boxes[9] := boxes[14] := {x:842,y:510,w:236,h:111}
    ; Precache the real Indicator before afterimages exist.
    StepAt(0,-240)
    Check(!Controller.sweep && !actions.Length, "Hidden skillcheck fired")
    hidden.Clear()
    children := [6,7,8,9,14], sounds := [2,13]
}

StepAt(at,dx) {
    global now
    now := at
    boxes[7].x := 842+dx
    if Controller.PrepareGuide(ctx,c,now)
        throw Error("Overwrote the ordinary guide")
    Check(Macro.isHolding, "Ordinary hold interrupted")
}

Prime(side := 1, start := 0) {
    loop 11
        StepAt(start+A_Index*30,side*(125-A_Index*10))
    Check(!actions.Length && Controller.hud.indicator = 7, "Trail fired early or wrong indicator cached")
}

TestLifecycle() {
    global sounds, manual, children, logging
    Check(BlackFairyHud.Matches("Starforged Spirit Black Fairy") && BlackFairyHud.Matches("<b>Black</b> FAIRY")
        && !BlackFairyHud.Matches("Black Fairy's Rod") && !BlackFairyHud.Matches("Oppressor"), "Rod name")
    for side in [1,-1] {
        BeginCase()
        Prime(side)
        StepAt(360,side*5)
        Check(actions.Length = 1 && actions[1] = 360 && history[-1] = "click", "Center missed")
        StepAt(380,0)
        hidden[5] := true
        StepAt(400,0)
        hidden.Clear()
        StepAt(420,0)
        sounds := [2,13,10]
        StepAt(480,0)
        Check(actions.Length = 1 && history[-1] = "drop", "Drop or transient replacement")
        sounds.Push(11)
        Controller.FinalResult(ctx,490)
        Controller.FinalResult(ctx,500)
        Check(history.Length = 4 && history[-1] = "hit", "Missing or duplicate final outcome")
        hidden[5] := true
        StepAt(520,10)
        StepAt(800,10)
        Check(!Controller.sweep, "Did not close")
        hidden.Clear()
        sounds := [2,13]
        loop 13
            StepAt(5000+A_Index*30,side*(-125+A_Index*10))
        Check(actions.Length = 2 && Controller.number = 2, "Another sweep on same panel was lost")
    }

    BeginCase()
    Prime()
    manual := true
    StepAt(340,9)
    manual := false
    StepAt(360,1)
    sounds.Push(12)
    StepAt(440,2)
    Check(history[2] = "manual" && history[-1] = "fail" && !actions.Length, "Manual judgement repeated")
    hidden[5] := true
    StepAt(500,0)
    StepAt(800,0)
    hidden.Clear()
    Prime(-1,5200)
    StepAt(5560,1)
    Check(actions.Length = 1, "Same panel after fail blocked by lingering sound")

    BeginCase()
    Controller.Reset()
    children := [6,7,9,8]
    loop 20
        StepAt(A_Index*20,95-A_Index*6)
    Check(!actions.Length, "Ambiguous sibling accepted")
    BeginCase()
    Controller.Reset()
    Prime()
    StepAt(360,5)
    Check(actions.Length = 1, "Mid-check join did not resolve original")
}

TestSafety() {
    global manual, focus, visible, inside, late, broken, sounds
    for kind in ["focus","visible","inside","manual","parent","indicator","frame","missing","hidden",
        "detached","not fishing","stopped","completed","right","no session","wrong ctx","prior drop",
        "prior fail","stale","leap","late focus","late manual","late gone","late jump","late stop",
        "late complete","late reset","late fish"] {
        BeginCase()
        Prime()
        switch kind {
            case "focus": focus := false
            case "visible": visible := false
            case "inside": inside := false
            case "manual": manual := true
            case "parent": parents[2] := 3
            case "indicator": hidden[7] := true
            case "frame": hidden[5] := true
            case "missing": broken := 7
            case "hidden": hidden[6] := true
            case "detached": parents[7] := 8
            case "not fishing": Macro.phase := "DONE"
            case "stopped": Macro.cycleEnabled := false
            case "completed": Macro.completionReached := true
            case "right": Macro.isHoldingRight := true
            case "no session": Macro.reelSession := 0
            case "wrong ctx": session.ctx := ctx.Clone()
            case "prior drop": sounds.Push(10)
            case "prior fail": sounds.Push(12)
            default: late := SubStr(kind,6)
        }
        StepAt(kind = "stale" ? 650 : 360,kind = "leap" ? -80 : 3)
        Check(!actions.Length, "Unsafe tap " kind)
    }
    BeginCase()
    loop 50
        StepAt(A_Index*20,0)
    Check(!actions.Length, "Static or closing marker triggered")
    BeginCase()
    boxes[5].w := 0
    loop 20
        StepAt(A_Index*20,90-A_Index*8)
    Check(!actions.Length, "Zero-size panel")
    BeginCase()
    for i, x in [180,165,149,130,113,0,0,0]
        StepAt(i*20,x)
    Check(!actions.Length, "A discontinuity fired at a stationary center")
    BeginCase()
    Prime()
    StepAt(360,0)
    hidden[5] := true
    StepAt(420,0)
    hidden.Clear()
    loop 13
        StepAt(5200+A_Index*30,-125+A_Index*10)
    Check(actions.Length = 2, "One observed hidden frame between two separate judgements")
}

TestLog() {
    global logging, sounds
    path := APPDATA_DIR "\black-fairy.log"
    DirCreate(APPDATA_DIR)
    try {
        BeginCase()
        Prime()
        StepAt(360,0)
        Check(!FileExist(path), "Disabled log wrote")
        logging := true
        BeginCase()
        Prime()
        StepAt(360,3)
        sounds.Push(10)
        StepAt(430,0)
        sounds.Push(11)
        StepAt(945,0)
        log := FileRead(path,"UTF-8")
        Check(InStr(log,"event=click stage=9 check=1 ageMs=330.0 progress=32 offset=+0.00595 dxPx=+3.0")
            && InStr(log,"event=drop") && InStr(log,"event=hit"), "Missing diagnostics")
    } finally {
        logging := false
        if FileExist(path)
            FileDelete(path)
        DirDelete(APPDATA_DIR)
    }
}

CheckTiming()
TestLifecycle()
TestSafety()
TestLog()
FileAppend("Black Fairy original/trails, both directions, manual override, repeated panel, results and guards passed" Chr(10),"*")
