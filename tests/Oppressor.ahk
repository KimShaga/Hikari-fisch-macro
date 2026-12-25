; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; Strictly offline. Test the production HUD, guide and dispatch guards. No
; desktop/game access. The test controller replaces both right-button methods.
#Include ..\shared\KrakenRecovery.ahk
class NormalFishingController {
    kraken := 0
    Reset() => 0
    RecoverReel(ctx, c, decision, now) => decision
}
#Include ..\shared\OppressorController.ahk
OnError((err, *) => (FileAppend(err.Line " " err.Message " " err.Stack Chr(10), "*"), ExitApp(2)))

Check(ok, description) {
    if !ok
        throw Error(description)
}
global names := Map(1,"reel",2,"bar",3,"fish",4,"playerbar",5,"Frame",6,"Projectile",
    7,"Marker",8,"Exclamation",9,"LandingShadow",10,"LandingRim",11,"Afterimage",12,"Default Slash",
    13,"ParryText",14,"MissText",15,"Glow")
global parents := Map(1,90,2,1,3,2,4,2,5,2,6,5,7,5,8,5,9,5,10,5,11,5,12,3,13,5,14,5,15,5)
global items := [], boxes := Map(), hidden := Map(), broken := 0, inside := true
global manual := false, focused := true, stopOnRead := false, current := 0, now := 0
global ctx := {gui:90, reel:1, bar:2, fish:3, playerbar:4}
global Macro := {cycleEnabled:true,phase:"FISHING",completionReached:false,isHoldingRight:false,isHolding:true}
global events := [], taps := [], scans := 0, logging := false
global APPDATA_DIR := A_Temp "\Oppressor-" A_TickCount "-" Random(1000,9999)
class FakeSession {
    hwnd := 123
    Current() => Macro.cycleEnabled && Macro.phase = "FISHING" && Macro.reelSession = this && focused
}
class ParryProbe extends OppressorController {
    TapRight() => taps.Push(now)
    RightDown() => manual
    Record(event, marker, c, now) {
        events.Push(event)
        super.Record(event, marker, c, now)
    }
}
global Controller := ParryProbe()
Macro.reelSession := session := FakeSession()
session.ctx := ctx
ReadInstanceName(id) => names[id]
ReadParent(id) => parents[id]
ReadClassName(id) => id = 9 || id = 10 ? "ImageLabel" : id = 13 || id = 14 ? "TextLabel" : "Frame"
ReadGuiObjectVisible(id, *) => !hidden.Has(id)
ReadGuiText(id) => id = 13 ? "PARRY!" : "MISS"
ReadChildren(id) {
    global scans
    scans++
    return id = 2 ? [3,4,5] : items
}
ReadAbsoluteRect(id) {
    if broken = id
        throw Error("Transient HUD read failure")
    return boxes[id]
}
ReadReelCenters(context) {
    global focused
    if stopOnRead
        focused := false
    return current
}
IsMouseInRobloxClient(*) => inside
IsReelGuiVisible(id) => !hidden.Has(id)
IsReelDebugLogEnabled() => logging
ReelClockMs() => now
Box(x,y,w,h) => {x:x-w/2,y:y-h/2,w:w,h:h}
ReadRow(r, scale := 1) {
    global now, current, items
    now := r[1]*3000-r[3]
    a := r[2] = "first" ? 7 : 9
    items := [6,a,a+1,11,15]
    boxes[a] := Box(r[4]*scale,r[5]*scale,r[6]*scale,r[7]*scale)
    boxes[a+1] := Box(r[8]*scale,r[9]*scale,r[10]*scale,r[11]*scale)
    boxes[6] := Box(r[12]*scale,r[13]*scale,r[14]*scale,r[14]*scale)
    current := {track:{x:r[15]*scale,y:r[16]*scale,w:775.1*scale,h:31*scale},
        bar:r[17]+0.0,width:r[18]+0.0,fish:r[19]+0.0,fishHalf:4/775.1,barAddr:4,fishAddr:3}
}
Check(OppressorHud.Matches("Starforged Spirit Oppressor") && OppressorHud.Matches("<b>OPPRESSOR</b>")
    && !OppressorHud.Matches("Oppressor Gun") && !OppressorHud.Matches("NotOppressor"), "Rod selection")
; Each row combines an observed pose with the nearest bar sample. Rows
; 1-13 are from manual play, 14-18 from the earlier trial with manual RMB.
; 3 is cancelled at completion. In 5 and 11 the player parried early and
; removed the HUD before the automated geometric threshold was reached.
waves := Map()
loop read, A_ScriptDir "\fixtures\oppressor-landings.csv" {
    if A_Index = 1
        continue
    r := StrSplit(A_LoopReadLine,",")
    k := Integer(r[1])
    if !waves.Has(k)
        waves[k] := []
    waves[k].Push(r)
}
Check(waves.Count = 18,"Missing replay rows")
for scale in [0.67,1,1.5,2] {
    for k, rows in waves {
        Controller.Reset()
        before := taps.Length
        for r in rows {
            ReadRow(r,scale)
            g := Controller.PrepareGuide(ctx,current,now)
            Check(g.marker && g.marker.phase = r[2], "Marker not recognized " k " at " r[3])
            if g.Pending() {
                aim := g.Target({barV:0},current.fish,0)
                Check(aim >= current.width/2-1e-6 && aim <= 1-current.width/2+1e-6
                    && Abs(aim-g.marker.x) <= current.width/2+1e-6, "Unreachable target")
                if g.both
                    Check(Abs(aim-current.fish)+current.fishHalf <= current.width/2+1e-6, "Lost fish unnecessarily")
            }
            if taps.Length > before
                Check(r[3]+0 <= 90, "Premature parry or upward arc")
        }
        expected := k = 1 || k = 3 || k = 5 || k = 11 || k = 18 ? 0 : 1
        Check(taps.Length-before = expected, "Recorded landing " k " at scale " scale " got " (taps.Length-before))
    }
}
FileAppend("Oppressor 18 recorded landings at four scales passed" Chr(10),"*")

; Real first/bounce pair from the third manual reel. Keep the same projectile,
; initial right-down during the upward return and recoil do not spend a parry.
Controller.Reset()
taps := [], events := []
for k in [6,7] {
    parents[7] := k = 6 ? 5 : 0
    for i, row in waves[k] {
        ReadRow(row)
        manual := k = 7 && i = 1
        loop 3 {
            Controller.PrepareGuide(ctx,current,now)
            now += 2
        }
    }
    Check(taps.Length = k-5, "Repeated tap or missing bounce")
    Check(Controller.guide.mode = "done", "Landing still wants input")
    ; No extra input on a brief failed read or a duplicate HUD frame.
    broken := 6
    Controller.PrepareGuide(ctx,current,now)
    broken := 0
    Controller.PrepareGuide(ctx,current,now+28)
    Check(taps.Length = k-5, "Duplicate after torn read")
    parents[k = 6 ? 7 : 9] := 0
    items := [11,13,15]
    Controller.PrepareGuide(ctx,current,now+50)
    Check(Controller.hud.outcome = "parry", "Missing PARRY! result")
    Controller.PrepareGuide(ctx,current,now+80)
    Check(Controller.hud.outcome = "", "Result counted twice")
    items := [11,15]
    Controller.PrepareGuide(ctx,current,now+110)
}
parents[7] := parents[9] := 5
Check(Macro.isHolding && !Macro.isHoldingRight, "Parry modified reel input state")
items := [11,14,15]
Controller.PrepareGuide(ctx,current,now+140)
Check(Controller.hud.outcome = "miss" && taps.Length = 2, "MISS confused with an actionable landing")
FileAppend("Oppressor single RMB, rebound of same projectile, results and no repeated input passed" Chr(10),"*")

; Use the last pose only after observing the approach. Re-read the UI and
; verify ownership again between the first observation and fake dispatch.
for guard in ["hidden layer","hidden target","hidden pair","hidden projectile","wrong parent",
    "detached bar","detached fish","detached player","hidden reel","bad coordinates","cursor outside",
    "focus lost","focus race","interrupted","wrong phase","different session","completed",
    "right held","manual","torn read","edge","no approach","no marker","effects only"] {
    Controller.Reset()
    taps := []
    if guard != "no approach" && guard != "effects only" {
        ReadRow(waves[6][1])
        Controller.PrepareGuide(ctx,current,now)
    }
    ReadRow(waves[6][-1])
    switch guard {
        case "hidden layer": hidden[5] := 1
        case "hidden target": hidden[7] := 1
        case "hidden pair": hidden[8] := 1
        case "hidden projectile": hidden[6] := 1
        case "wrong parent": parents[7] := 2
        case "detached bar": parents[2] := 0
        case "detached fish": parents[3] := 0
        case "detached player": parents[4] := 0
        case "hidden reel": hidden[1] := 1
        case "bad coordinates": boxes[8].x += 80
        case "cursor outside": inside := false
        case "focus lost": focused := false
        case "focus race": stopOnRead := true
        case "interrupted": Macro.cycleEnabled := false
        case "wrong phase": Macro.phase := "SHAKE"
        case "different session": session.ctx := ctx.Clone()
        case "completed": Macro.completionReached := true
        case "right held": Macro.isHoldingRight := true
        case "manual": manual := true
        case "torn read": broken := 6
        case "edge": current.bar := 0.20
        case "no marker": parents[7] := 0, items := [6,8,11]
        case "effects only": items := [11,15]
    }
    Controller.PrepareGuide(ctx,current,now)
    if guard = "manual" {
        manual := false
        Controller.PrepareGuide(ctx,current,now+5)
    }
    Check(!taps.Length, "Unexpected click: " guard)
    hidden.Clear()
    parents[2] := 1, parents[3] := parents[4] := 2, parents[7] := 5
    inside := focused := Macro.cycleEnabled := true, Macro.phase := "FISHING"
    session.ctx := ctx, Macro.completionReached := Macro.isHoldingRight := false
    manual := stopOnRead := false, broken := 0
}
; A later wave may reuse identical HUD addresses, including a reused marker.
Controller.Reset()
taps := []
loop 2 {
    offset := (A_Index-1)*10000
    for row in waves[6] {
        ReadRow(row)
        now += offset
        Controller.PrepareGuide(ctx,current,now)
    }
    parents[7] := 0, items := []
    Controller.PrepareGuide(ctx,current,now+60)
    parents[7] := 5
}
Check(taps.Length = 2, "Old latch consumed a new landing")
FileAppend("Oppressor focus, phase, manual takeover, stale HUD and address reuse checks passed" Chr(10),"*")

; Wall coordinates after the first recorded Frostwyrm stall. Require the
; visible MISS result, then a full stun and sustained motion contradiction.
for scenario in ["stall","no miss","parry","inside","off wall","busy","stopped","new reel","expired"] {
    Controller.Reset()
    Macro.isHolding := true, focused := true
    current := {bar:0.16150,fish:0.46851,width:0.323,fishHalf:4/775.1,track:{x:572,y:853,w:775,h:31}}
    items := scenario = "parry" ? [13] : scenario = "no miss" ? [] : [14]
    Controller.PrepareGuide(ctx,current,1000)
    if scenario = "inside"
        current.fish := 0.26
    if scenario = "off wall"
        current.bar := 0.19
    if scenario = "busy"
        Controller.guide.marker := {id:99}
    if scenario = "stopped"
        focused := false
    if scenario = "new reel"
        Controller.Reset()
    command := {mode:"hold",reason:"recover",duty:1,inside:false}
    pulses := resumes := 0
    loop 180 {
        now := (scenario = "expired" ? 6500 : 1010) + 20*A_Index
        d := Controller.RecoverReel(ctx,current,command,now)
        if d.reason = "parry_rearm" {
            Check(now >= 3080 && d.mode = "release", "Early or reversed recovery")
            if Macro.isHolding
                pulses++
        }
        if d.reason = "parry_resume"
            resumes++
        Macro.isHolding := d.mode = "hold"
    }
    Check(pulses = (scenario = "stall" ? 1 : 0) && resumes = pulses, "Post-stun recovery " scenario)
}
FileAppend("Oppressor confirmed miss, wall stall, one rearm, reset and interruption passed" Chr(10),"*")

; A finishing parry has a result but no further control step. Verify the
; same marker is logged once, even on repeated completion frames.
logPath := APPDATA_DIR "\oppressor-parry.log"
Check(!FileExist(logPath), "File logging while disabled")
DirCreate(APPDATA_DIR)
try {
    logging := true, taps := []
    Controller.Reset()
    for r in waves[6] {
        ReadRow(r)
        Controller.PrepareGuide(ctx,current,now)
    }
    Check(taps.Length = 1 && InStr(Controller.Label(),"판정 대기"), "Click or waiting label missing")
    parents[7] := 0, items := [13]
    ctx.sample := current
    Macro.completionReached := true
    Controller.FinalResult(ctx,now+30)
    Controller.FinalResult(ctx,now+35)
    report := FileRead(logPath)
    StrReplace(report,"event=parry",,,&nResults)
    StrReplace(report,"event=click",,,&nClicks)
    Check(nResults = 1 && nClicks = 1 && taps.Length = 1 && !Controller.lastCue
        && InStr(report,"phase=first") && InStr(report,"marginPx=") && Controller.Label() = "패링 성공",
        "Completion dropped or duplicated the result " nResults "/" nClicks "/" taps.Length " label=" Controller.Label() " " report)
    FileAppend("Oppressor file log and completion without duplicate input passed" Chr(10),"*")
} finally {
    if FileExist(logPath)
        FileDelete(logPath)
    DirDelete(APPDATA_DIR)
}
