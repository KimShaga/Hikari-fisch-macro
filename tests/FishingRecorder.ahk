; SPDX-License-Identifier: AGPL-3.0-only
; Offline. No game, desktop input, user settings, editor or live timers.
#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Include ..\shared\FishingRecorder.ahk
OnError((e, *) => (FileAppend(e.Line " " e.Message " " e.Stack Chr(10), "*"), ExitApp(2)))
global APPDATA_DIR := A_Temp "\FishingRecorder-" A_TickCount "-" Random(1000,9999)
global RBLX_PID := 11, ROD := "Halibut Harpoon", clock := 1000, connected := true
global Macro := {phase:"OFF", cycleEnabled:0, reelSession:0, isHolding:0, isHoldingRight:0}
global g_MousePosMarks := [], notifications := []
global nodes := Map(
    1, ["PlayerGui","PlayerGui",[2]],
    2, ["ScreenGui","Shop",[]],
    3, ["ScreenGui","reel",[4]],
    4, ["Frame","bar",[5,6,7,8,9,10]],
    5, ["ImageLabel","fish",[]], 6, ["Frame","playerbar",[]],
    7, ["ImageLabel","warning",[]], 8, ["Frame","Laser",[]],
    9, ["TextLabel","Hint",[]], 10, ["TextBox","field",[]],
    11, ["Frame","beamZone",[]], 12, ["Frame","beamZone",[]],
    13, ["ScreenGui","reel",[14]], 14, ["Frame","bar",[]],
    15, ["ScreenGui","catchui",[]], 16, ["ScreenGui","shakeui",[]])
global hidden := Map(8,1), rects := Map(), text := "start", img := "image1"
global stats := true, progress := 33.0, barPos := 0.5, laser := false, failing := 0

ReelClockMs() => clock
IsMemoryReady() => connected
IsInFischGame() => true
FindPlayerGui() => 1
ReadInstanceName(id) => nodes[id][2]
ReadClassName(id) => nodes[id][1]
ReadChildren(id) {
    if failing = id
        throw Error("GUI replaced during read")
    return nodes[id][3]
}
IsLikelyWindowUseGuiName(name) => name = "stab"
IsWindowUseScreenGuiEnabled(*) => true
ReadAbsoluteRect(id) => rects.Get(id,{x:0,y:2,w:50,h:22})
ReadGuiObjectVisible(id, *) => !hidden.Has(id)
ReadParent(id) {
    for parent, node in nodes
        for child in node[3]
            if child = id
                return parent
    return 0
}
ReadGuiImage(id) => id = 7 ? img : "fish"
ReadBackgroundColor3(id) => id = 7 ? {R:1,G:0,B:0} : 0
ReadGuiText(id) => id = 10 ? "do-not-log" : id = 21 ? "PARRY!" : text
BuildReelContext(id) {
    if id = failing
        throw Error("Reel replaced")
    return {reel:id,bar:id+1,fish:5,playerbar:6,progressBar:44}
}
ReadFramePosition(*) => {X:0.3}
ReadFrameSize(*) => {X:0.4}
ReadProgressBarPercent(*) => progress
ReadReelCenters(ctx) => {track:{x:572,y:853,w:775,h:31}, bar:barPos, fish:ctx.reel = 3 ? 0.46 : 0.23, width:0.4}
GetHalibutWarningCenter(*) => 0.71
IsHalibutHarpoonRodText(rod) => rod = "Halibut Harpoon"
IsNoiseformRodText(rod) => rod = "Noiseform"
GetStellarwaveSignbar(*) => 0
GetStellarwaveSignContainer(*) => 0
CollectStellarwaveTopSigns(*) => []
CollectStellarwaveBottomButtons(*) => Map()
GetStellarwaveTopToBottomMap() => Map()
CountStellarwaveFilledStars(*) => 0
FormatMousePosMarksForDump() => []
ShowWindowsNotification(title, body) => notifications.Push(title " " body)
class ActiveReel {
    Refresh(ctx) => stats ? {species:"Sea Bass", kg:5, mutation:"", matches:2, points:126.66} : 0
    static Decimal(n) => Format("{:.2f}", n)
}
class NoiseformBeam {
    Sample(*) => {laser:laser, flash:1, zones:[{x:0.3,half:0.04}]}
}
class FishingHud {
    static button := false
    static ShakeButton(gui, id) => gui = 1 && id = 16 && this.button
}
class TestRodState {
    code := 7
    Sample() => this.code
    Reset() => this.code := 0
}
class TestRecorder extends FishingRecorder {
    focus := true
    reads := 0
    buttonsNow := [0,0]
    Foreground() => this.focus
    Buttons() {
        this.reads++
        return this.buttonsNow
    }
    Configure() {
        this.Poll()
        this.Notify()
    }
    Step(ms := 10) {
        global clock
        clock += ms
        this.Poll()
    }
}
Check(ok, msg) {
    if !ok
        throw Error(msg)
}
CountText(value, term) {
    StrReplace(value,term,,, &n)
    return n
}

DirCreate(APPDATA_DIR)
manualPath := APPDATA_DIR "\manual-fishing.log"
r := TestRecorder(0, TestRodState())
deepPath := "", secondPath := "", oppPath := "", fairyPath := ""
try {
    r.SetManual(true)
    r.ToggleDeep()
    deepPath := r.deep.file.path
    Check(!FileExist(deepPath) && !FileExist(manualPath) && !r.reads, "Idle recorder wrote or read buttons")
    guns := ManualFishingLog.Playable([{addr:17,name:"HarpoonCrosshair"}, {addr:18,name:"harpoonMinigame"}],1)
    Check(guns.Length = 1 && guns[1].addr = 18, "Recorded aiming or missed the PULL screen")
    Check(!ManualFishingLog.Playable([{addr:16,name:"shakeui"}],1).Length, "Empty SHAKE root recorded")
    FishingHud.button := true
    Check(ManualFishingLog.Playable([{addr:16,name:"shakeui"}],1).Length = 1, "Live button missing")
    nodes[1][3] := [2,3]
    r.Step()
    Check(r.deep && r.manual, notifications.Length ? notifications[1] : "Observers failed")
    initial := FileRead(deepPath)
    Check(InStr(initial,"=== SNAPSHOT 1") && InStr(initial,"[DUMP COMPLETE]"), "Initial dump missing")
    Check(!InStr(initial,"Shop") && !InStr(initial,"do-not-log"), "Recorded unrelated content")
    failing := 4
    r.Step(1)
    Check(r.deep && r.deep.missed = 1 && !r.deep.events, "Transient read ended the dump")
    failing := 0
    rects[5] := {x:120,y:2,w:50,h:22}, rects[6] := {x:75,y:2,w:50,h:22}
    rects[7] := {x:4,y:2,w:50,h:22}
    nodes[4][3] := [10,9,8,7,6,5]
    r.buttonsNow := [1,0]
    r.Step(9)
    Check(!r.deep.events, "Ordinary motion or reordering logged")
    rects[7].x := 9
    hidden.Delete(8)
    nodes[4][3].Push(11,12)
    r.Step()
    hidden[8] := 1, text := "changed", img := "image2"
    nodes[4][3].Pop()
    r.buttonsNow := [0,1]
    r.Step()
    Check(r.deep.events = 8, "Missed single-tick laser, movement, duplicate names, text or image")
    r.stateReader.code := 8
    r.Step(1)
    Check(r.deep.events = 9, "State-only change was lost")
    r.Step(1)
    Check(r.deep.events = 9, "Unchanged rod state duplicated")
    stats := false, progress := 71.5
    r.Step(101)
    r.focus := false
    before := r.reads
    r.Step()
    Check(r.reads = before && r.manual.sessions.Count = 0, "Background button recording")
    r.focus := true
    nodes[1][3] := [2,3,13]
    r.Step()
    Check(r.manual.sessions.Count = 2, "Dual reels conflated")
    before := r.reads
    Macro.cycleEnabled := true
    r.Step()
    Macro.phase := "FISHING", Macro.cycleEnabled := false
    r.Step()
    Check(!r.manual.sessions.Count && r.reads = before, "Macro logged as manual")
    Macro.phase := "OFF"
    nodes[1][3] := [15]
    r.Step()
    Check(r.reads = before, "Catch popup started button sampling")
    nodes[1][3] := [2]
    r.Step()
    Check(!r.deep.previous.Count, "Did not return to armed state")
    ROD := "Noiseform", nodes[1][3] := [3]
    r.Step()
    laser := true
    r.Step()
    connected := false
    r.Step()
    connected := true
    r.Step()
    r.ToggleDeep()
    Check(!r.deep && r.manual && r.manual.sessions.Count, "Deep stop disabled manual")
    r.SetManual(false)
    a := FileRead(manualPath), b := FileRead(deepPath)
    for term in ["inputEvents=10.000:D","inputEvents=30.000:U","held=0 rightHeld=1","warn=0.71000",
        "rectFishN=0.46000","rectInside=1","rectInside=0","progress=71.50","liveResilience=126.66",
        "species=unknown liveResilience=unknown","reason=focus","reason=macro","reason=disconnected",
        "reason=disabled","laser=1 flash=1 zones=1 zone1=0.30000,0.08000","rodState=7","rodState=8","rodState=unknown"]
        Check(InStr(a,term), "Manual field missing " term)
    Check(CountText(a,"event=START") = CountText(a,"event=END"), "Session left open")
    for term in ["event=MOVE","event=VISIBLE","event=ADD","event=REMOVE","event=IMAGE","event=TEXT",
        "source=macro","event=END reason=gui_closed","event=STOP snapshots=3","event=RESUME skipped=1","atMs=1020.000 dtMs=9.000",
        "source=manual rodState=7","event=ROD_STATE old=7 rodState=8"]
        Check(InStr(b,term), "Deep field missing " term)
    Check(CountText(b,"event=VISIBLE") = 2 && CountText(b,"=== SNAPSHOT") = 3, "Deep changes duplicated")
    Check(!InStr(b,"do-not-log") && !InStr(b,"inputEvents="), "Deep log included user input")
    FileAppend("Manual sessions, foreground, macro exclusion, dual reels, stats and input edges passed" Chr(10),"*")
    FileAppend("Deep snapshot, transient warning, image, text, motion filtering and reconnect passed" Chr(10),"*")

    ; A partial first read cannot create a misleading snapshot. Retry even
    ; after a long interruption, independently of manual input recording.
    before := r.reads, failing := 4
    r.ToggleDeep()
    secondPath := r.deep.file.path
    loop 11
        r.Step()
    Check(secondPath != deepPath && !FileExist(secondPath) && r.deep.missed=12, "Partial snapshot persisted")
    failing := 0
    r.Step()
    Check(r.reads=before && InStr(FileRead(secondPath),"event=RESUME skipped=12"), "Deep-only retry failed")
    r.SetManual(true)
    failing := 3
    r.Step()
    failing := 0
    r.Step()
    Check(r.manual.sessions.Count && r.deep, "Recreated reel shut down the observer")
    rects[6] := {x:75,y:2,w:55,h:22}
    r.Step()
    r.Shutdown()
    Check(InStr(FileRead(secondPath),"event=SIZE") && InStr(FileRead(manualPath),"reason=exit"), "Width or exit flush missing")
    Check(FileRead(deepPath) == b, "New monitoring session changed the old file")
    FileAppend("Interrupted baseline, independent capture, bar resizing and shutdown flush passed" Chr(10),"*")

    ROD := "Starforged Spirit Oppressor", nodes[1][3] := [3], hidden.Clear()
    rects[4] := {x:100,y:200,w:500,h:30}, rects[5] := {x:300,y:200,w:10,h:30}
    rects[6] := {x:120,y:200,w:200,h:30}
    r.focus := true, r.buttonsNow := [0,0]
    r.ToggleDeep()
    oppPath := r.deep.file.path
    Macro.cycleEnabled := true, Macro.phase := "FISHING", Macro.reelSession := {}
    t0 := r.deep.tick
    loop 1126 {
        clock += 10
        r.buttonsNow[2] := (A_Index = 410)
        rects[6].x := A_Index = 410 ? 285 : 120
        r.Poll()
        r.Poll(true)
    }
    Check(r.deep.tick = t0 + 1126 && g_DeepReelRecorder = r, "Concurrent or missing reel scans")
    r.Shutdown()
    op := FileRead(oppPath)
    Check(!g_DeepReelRecorder && InStr(op,"source=macro") && CountText(op,"event=OPPRESSOR") > 280
        && CountText(op,"right=1") = 1 && InStr(op,"bg=FF0000")
        && RegExMatch(op,"bar=0\.57000 width=0\.40000 fish=0\.41000 .*right=1"), "Oppressor capture failed")
    FileAppend("Oppressor 11.26s capture, live coordinates and right button edge passed" Chr(10),"*")

    Macro.cycleEnabled := false, Macro.phase := "OFF", Macro.reelSession := 0
    nodes[4][3].Push(17)
    nodes[17] := ["Frame","Frame",[18,19,20]]
    nodes[18] := ["Frame","Marker",[]], nodes[19] := ["Frame","Exclamation",[]]
    nodes[20] := ["Frame","Projectile",[]], nodes[21] := ["TextLabel","ParryText",[]]
    rects[18] := {x:963,y:844,w:54,h:50}, rects[19] := {x:967,y:846,w:46,h:46}
    rects[20] := {x:700,y:125,w:202,h:202}
    r.SetManual(true)
    rects[20] := {x:876,y:718,w:202,h:202}
    r.buttonsNow := [1,1]
    r.Step(20)
    nodes[17][3] := [21], r.buttonsNow := [1,0]
    r.Step(25)
    r.Step(30)
    r.Shutdown()
    op := FileRead(manualPath)
    Check(InStr(op,"landing=first targetX=") && InStr(op,"parryReady=1")
        && CountText(op,"parryResult=parry") = 1, "Manual user parry details missing")
    FileAppend("Oppressor manual timing, target and confirmed PARRY! passed" Chr(10),"*")

    ; Use the same persistent marker, a centered trail, and a movement
    ; below the ordinary eight-pixel logging threshold.
    ROD := "Starforged Spirit Black Fairy", r.focus := true, r.buttonsNow := [0,0]
    nodes[4][3] := [5,6,22,27]
    nodes[22] := ["Frame","skillcheck",[23,24,25,26]]
    nodes[23] := ["ImageLabel","Knife",[]], nodes[24] := ["ImageLabel","Indicator",[]]
    nodes[25] := ["ImageLabel","bgGlow",[]], nodes[26] := ["ImageLabel","Indicator",[]]
    nodes[27] := ["Frame","progress",[28]], nodes[28] := ["Frame","bar",[]]
    rects[4] := {x:572,y:853,w:775,h:31}, rects[22] := {x:708,y:513,w:504,h:105}
    rects[23] := {x:733.5,y:428,w:453,h:275}, rects[24] := {x:833,y:510,w:236,h:111}
    rects[26] := {x:842,y:510,w:236,h:111}
    rects[27] := {x:750,y:900,w:400,h:8}, rects[28] := {x:750,y:900,w:120,h:8}
    hidden[22] := true
    r.SetManual(true)
    r.ToggleDeep()
    fairyPath := r.deep.file.path
    r.Step(20)
    hidden.Clear()
    r.Step(20)
    rects[24] := {x:839,y:510,w:236,h:111}, r.buttonsNow[2] := 1
    r.Step(20)
    Macro.cycleEnabled := true, Macro.phase := "FISHING"
    Macro.terminus := {rod:"Black Fairy"}, ROD := "Terminus", r.focus := false
    r.Step(20)
    hidden[22] := true
    r.Step(20)
    r.Shutdown()
    fairyLog := FileRead(fairyPath)
    Check(CountText(fairyLog,"event=BLACK_FAIRY") = 3 && InStr(fairyLog,"dxPx=-9.0")
        && InStr(fairyLog,"dxPx=-3.0 widthPx=504.0 progress=30.00 right=1")
        && InStr(fairyLog,"progress=30.00 right=-1"), "Black Fairy deep samples or physical input")
    Check(InStr(FileRead(manualPath),"fairyOffset=-0.00595 fairyDxPx=-3.0"), "Black Fairy manual samples")
    FileAppend("Black Fairy hidden, afterimages, sub-8px, manual and trial logging passed" Chr(10),"*")
} finally {
    r.Shutdown()
    for path in [manualPath, deepPath, secondPath, oppPath, fairyPath]
        if path != ""
            try FileDelete(path)
    try DirDelete(APPDATA_DIR)
}
ExitApp()
