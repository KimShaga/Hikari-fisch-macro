; SPDX-License-Identifier: AGPL-3.0-only
; Replay the observed PlayerGui hierarchy, with no process, window or input.
#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Include ..\shared\FishingHud.ahk
OnError((e, *) => (FileAppend(e.Line " " e.Message " " e.Stack Chr(10), "*"), ExitApp(2)))

global H_PROCESS := 30, RBLX_PID := 7, ROD := "Crowbar", raw := 3, binds := 0
global MAIN := Map("post_cast_delay_ms",0), Controller := NormalFishingController()
global Macro := {cycleEnabled:true, phase:"CASTING", isHolding:false, rodState:RodState(), castGuardAt:0,
    reelObservation:0, castStartedAt:A_TickCount, castReleasedAt:0, castThreshold:20, castBarSeen:false,
    castWaitTimeoutMs:15000, lastShakedAt:0, shakingIntervalMs:25, progressPercent:"", powerPercent:""}
global sends := 0, holds := 0, resets := 0, timeouts := 0, focus := true
global power := 0, percent := 0, progress := 25, title := "SHAKE", failRead := 0, scans := 0
global nodes := Map(
    1,["PlayerGui","PlayerGui",[2]], 2,["ScreenGui","Shop",[]],
    3,["ScreenGui","shakeui",[4]], 4,["Frame","safezone",[5]], 5,["ImageButton","default",[6]],
    6,["TextLabel","title",[]], 7,["ImageButton","default",[8]], 8,["TextLabel","title",[]],
    10,["ScreenGui","reel",[11]], 11,["Frame","bar",[12,13]], 12,["Frame","fish",[]],
    13,["Frame","playerbar",[]], 14,["ScreenGui","TranquilityRodRhythmGame",[15]],
    15,["Frame","RhythmGame",[16]], 16,["Frame","LaneContainer",[]],
    20,["Model","character",[21]], 21,["Tool","Crowbar",[22]],
    22,["Configuration","values",[23]], 23,["IntValue","state",[]])
global parents := Map(2,1,3,1,4,3,5,4,6,5,7,4,8,7,10,1,11,10,12,11,13,11,14,1,15,14,16,15,
    20,19,21,20,22,21,23,22), hidden := Map(), metro := false
; Sizes from the supplied PlayerGui excerpt and a previous Halibut capture.
global rects := Map(4,{x:335,y:155,w:1250,h:673},5,{x:761,y:295,w:121,h:121},
    7,{x:761,y:295,w:121,h:121},11,{x:572,y:853,w:775,h:31},12,{x:956,y:836,w:8,h:62},
    13,{x:794,y:849,w:310,h:40})

class NormalFishingController {
    useOrdinaryPreset := true
    static completePercent := 99.7
}
class ActiveReel {
}
GetCharacterModel() {
    global binds
    binds++
    return 20
}
GetWorkspaceRoot() => 19
FindPlayerGui() => 1
ReadParent(id) => parents.Get(id,0)
ReadClassName(id) => nodes[id][1]
ReadInstanceName(id) => nodes[id][2]
ReadChildren(id) {
    global scans
    if id = failRead
        throw Error("unavailable")
    if id = 1
        scans++
    return nodes[id][3]
}
FindChildByClass(id, cls) {
    for child in ReadChildren(id)
        if ReadClassName(child) = cls
            return child
    return 0
}
FindChildByName(id, name) {
    for child in ReadChildren(id)
        if ReadInstanceName(child) = name
            return child
    return 0
}
FindChildByNameCI(id, name) => FindChildByName(id, name)
NormalizeRodDisplayText(s) => Trim(s)
ExtractPureRodName(s) => s = "Resilient Crowbar" ? "Crowbar" : ""
ReadHuntDumpValue(id, cls) => id = 23 && cls = "IntValue" ? "valueOffset=0x0 value=" raw : ""
IsReelGuiVisible(id) => !hidden.Has(id)
ReadGuiObjectVisible(id, *) => !hidden.Has(id)
ReadAbsoluteRect(id) => rects[id]
ReadGuiText(id) => title
IsTranquilityRodText(s) => s = "Tranquility"
GetTranquilityRoot(id) => 15
GetTranquilityLaneContainer(id) => 16
IsLullabyRodText(s) => s = "Lullaby"
IsMetronomeActive() => metro
IsBellonaRodText(s) => s = "Bellona"
BuildReelContext(screen) => {reel:screen,bar:11,fish:FindChildByName(11,"fish"),playerbar:FindChildByName(11,"playerbar")}
ReadReelCompletionPercent(ctx) => progress
GetCycleStartDelayMs() => 0
ResolvePowerBarPath() => {bar:power}
ReadPowerBarPercent(*) => percent
EnsureFishingCursorCentered() => 0
ReleaseMouse(*) => (Macro.isHolding := false)
ReleaseRightMouse(*) => 0
HoldMouse(*) {
    global holds
    holds++
    Macro.isHolding := true
}
HandleCastTimeout() {
    global timeouts
    timeouts++
}
PrepareCatchPhaseEntry() {
    global resets
    resets++
}
SendShakeInput() {
    global sends
    if !focus
        return false
    sends++
    return true
}
Check(ok, msg) {
    if !ok
        throw Error(msg)
}
Trace(msg) => FileAppend(msg Chr(10), "*")

; Validate binding, freshness and failure cases without touching the game.
reader := Macro.rodState
for n in [3,4,5,6,7,8,9,2,3] {
    raw := n
    Check(reader.Sample(500) = n, "State was not refreshed every tick")
}
Check(binds = 1, "Bound tool was searched again")
for bad in ["[READ ERROR]",-1,0,10,"7.5","8 extra"] {
    raw := bad
    Check(!reader.Sample(510), "Accepted invalid state " bad)
}
raw := 8, parents[21] := 0
Check(!reader.Sample(520) && !reader.binding, "Detached tool")
parents[21] := 20, nodes[21][2] := "Totem"
Check(!reader.Sample(530), "Wrong tool")
nodes[21][2] := "Crowbar", nodes[23][1] := "NumberValue"
Check(!reader.Sample(750), "Wrong type")
nodes[23][1] := "IntValue"
Check(reader.Sample(960) = 8, "Could not rebind")
parents[23] := 0
Check(!reader.Sample(970), "Detached state")
parents[23] := 22, raw := 7
Check(reader.Sample(980) = 7, "Could not reacquire state")
H_PROCESS := 44, raw := 1
Check(reader.Sample(990) = 1 && reader.binding.process = 44, "Process changed")
ROD := "Noiseform"
Check(!reader.Sample(1000), "Rod changed")
ROD := "Crowbar", reader.Reset()
Trace("Rod identity, per-tick reads, failed reads and rebind passed")

; A state code alone must never claim an active GUI.
for n in [1,2,3,4,5,6,7,8,9] {
    raw := n, Macro.castGuardAt := 0
    hud := ReadCastHud()
    Check(hud.ready && hud.phase = "" && !hud.button, "State-only GUI")
    Check(hud.waiting = (n >= 7), "Unexpected state-only grace")
}
since := hud.Guard(8, 300, 599)
Check(hud.waiting && since = 300, "Early expiry")
hud.Guard(8, since, 600)
Check(!hud.waiting, "Stuck state extended the hold")
raw := 7, Macro.castGuardAt := 0
UpdateCastPhase()
Check(!sends && !holds && Macro.phase = "CASTING", "Premature input before reel")
raw := 3, Macro.castStartedAt := A_TickCount-2600
UpdateCastPhase()
Check(!holds && !sends && Macro.phase = "CASTED", "Blind 2.5 s fallback")
UpdateCastPhase()
Check(!sends && Macro.phase = "CASTED", "Timer-only SHAKE")
Macro.castReleasedAt := A_TickCount - 16000
UpdateCastPhase()
Check(timeouts = 1 && !sends, "No-UI timeout lost")
Macro.castReleasedAt := 0, Macro.castStartedAt := A_TickCount
Macro.phase := "CASTING", power := 1, percent := 10
UpdateCastPhase()
Check(Macro.isHolding && !sends && Macro.castBarSeen, "No charge")
raw := 8, percent := 20
UpdateCastPhase()
Check(!Macro.isHolding && Macro.phase = "CASTED" && !sends, "State overrode actual power bar")
Trace("No state-only hook, blind Enter or unbounded transition wait")

; The observed shakeui/safezone/default/title hierarchy.
nodes[1][3] := [2,3], raw := 3, Macro.phase := "CASTING", Macro.isHolding := true
Macro.castReleasedAt := 0, scans := 0
hud := ReadCastHud()
Check(hud.phase = "SHAKE" && hud.Busy(), "Valid SHAKE not found")
UpdateCastPhase(hud)
Check(scans = 1 && sends = 1 && !Macro.isHolding && Macro.phase = "SHAKE", "Did not join mid-cast")
Macro.lastShakedAt := A_TickCount, Macro.shakingIntervalMs := 9999
UpdateCastPhase()
Check(sends = 1, "Ignored shake interval")
Macro.shakingIntervalMs := 25, Macro.lastShakedAt := 0, MAIN["post_cast_delay_ms"] := 9999
UpdateCastPhase()
Check(sends = 1, "Ignored post-cast delay")
MAIN["post_cast_delay_ms"] := 0
for id in [3,4,5,6] {
    hidden[id] := 1
    UpdateCastPhase()
    Check(sends = 1 && Macro.phase = "CASTED", "Hidden UI accepted " id)
    hidden.Delete(id)
}
nodes[4][3] := []
UpdateCastPhase()
Check(sends = 1 && Macro.phase = "CASTED", "Empty safezone")
nodes[4][3] := [5], title := "Close"
Check(!ReadCastHud().button, "Non-SHAKE label")
title := "SHAKE", nodes[5][1] := "ImageLabel"
Check(!ReadCastHud().button, "Non-button accepted")
nodes[5][1] := "ImageButton", rects[5].w := 0
Check(!ReadCastHud().button, "Zero-width button")
rects[5].w := 121, rects[5].x := -300
Check(!ReadCastHud().button, "Off-screen button")
rects[5].x := 761, hidden[5] := 1, nodes[4][3] := [5,7]
hud := ReadCastHud()
Check(hud.button.addr = 7, "Hidden predecessor shadowed new button")
parents[7] := 0
UpdateCastPhase(hud)
Check(sends = 1 && Macro.phase = "CASTED", "Sent after button was detached mid-tick")
parents[7] := 4, focus := false
UpdateCastPhase()
Check(sends = 1 && !Macro.lastShakedAt, "Background shake")
focus := true, failRead := 4
UpdateCastPhase()
Check(sends = 1 && Macro.phase = "CASTED", "Acted on incomplete snapshot")
failRead := 0, raw := 7
UpdateCastPhase()
Check(sends = 2 && Macro.phase = "SHAKE", "Valid UI lost to rod hint")
Trace("Button hierarchy, replacements, visibility, timing and focus passed")

; Reel and SHAKE can exist in either order. Only an active bar can win.
for order in [[2,10,3],[2,3,10]] {
    nodes[1][3] := order
    Check(ReadCastHud().phase = "FISHING", "SHAKE won over live reel")
    Check(FindActiveReelContext().reel = 10, "Live stream chose a different reel")
}
for id in [10,11,12,13] {
    hidden[id] := 1
    Check(ReadCastHud().phase = "SHAKE", "Hidden reel component won " id)
    hidden.Delete(id)
}
nodes[1][3] := [2,10], nodes[11][3] := [12]
Check(!ReadCastHud().phase, "Half-built reel")
nodes[11][3] := [12,13], parents[12] := 0
Check(!ReadCastHud().phase, "Replaced fish")
parents[12] := 11, rects[12].h := 0
Check(!ReadCastHud().phase, "Zero-height fish")
rects[12].h := 62
for row in [[9,99.576],[9,99.664],[2,99.997],[3,100]] {
    raw := row[1], progress := row[2], hud := ReadCastHud()
    Check(hud.closing && hud.phase = "", "Rejoined completion tail")
    UpdateCastPhase(hud)
}
Check(!resets && !Macro.reelObservation, "Old catch counted")
Check(!FindActiveReelContext(true) && FindActiveReelContext().reel = 10, "Trial should skip completed reel only on handoff")
Controller.useOrdinaryPreset := false, MAIN["completion_threshold"] := 98, progress := 98.2
Check(ReadCastHud().closing, "Ignored special-rod completion threshold")
Controller.useOrdinaryPreset := true
Check(ReadCastHud().phase = "FISHING", "Ordinary reel took a special-rod threshold")
progress := 37, raw := 9
UpdateCastPhase()
Check(resets = 1 && Macro.phase = "FISHING" && sends = 2 && !Macro.isHolding, "Valid reel blocked by state")
Check(FishingHud.Scan("Bellona",8,false).phase = "BELLONA", "Dual-reel routing")
Check(FishingHud.Scan("Lullaby",8,false).phase = "LULLABY", "Lullaby routing")
nodes[1][3] := [2,14]
Check(FishingHud.Scan("Tranquility",8,false).phase = "TRANQUILITY", "Tranquility routing")
Trace("Reel priority, live geometry, completed tail and special controllers passed")

for fixture in ["flounder-start","flounder-finish","crowbar-hook"] {
    recorded := FileRead(A_ScriptDir "\fixtures\" fixture ".txt", "UTF-8")
    seen := 0
    loop parse recorded, "`n", "`r" {
        if !RegExMatch(A_LoopField, "^\d+ \w+ state=(\d) progress=([0-9.]*)", &m)
            continue
        seen++, raw := Integer(m[1]), progress := m[2]
        nodes[1][3] := progress = "" ? [2] : [2,10]
        hud := ReadCastHud()
        Check(hud.ready && (hud.phase = "FISHING") = (progress != "" && Number(progress) < 99.5),
            "Fixture mismatch " fixture " " A_LoopField)
    }
    Check(seen >= 4, "Fixture not loaded " fixture)
    Trace(fixture " observed state changes=" seen)
}
ExitApp()
