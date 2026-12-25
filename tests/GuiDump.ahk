; SPDX-License-Identifier: AGPL-3.0-only
; Offline GUI fixtures. Never launch the app, open Notepad or touch the clipboard.
#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Include ..\shared\GuiDump.ahk
OnError((e, *) => (FileAppend(e.Line " " e.Message " " e.Stack Chr(10), "*"), ExitApp(2)))
global APPDATA_DIR := A_Temp "\Hikari-GuiDump-" A_TickCount "-" Random(1000,9999)
global ROD := "Halibut Harpoon", g_MousePosMarks := [1], connected := true
global guiRoot := 1, failMarks := false
global nodes := Map(
    1, ["PlayerGui","PlayerGui",[2,3,4,5,6,7,8,9,17,18,19,20]],
    2, ["ScreenGui","Menu",[10,11]],
    3, ["ScreenGui","reel",[12]], 4, ["ScreenGui","reel",[13]],
    5, ["ScreenGui","shakeui",[]], 6, ["ScreenGui","TranquilityRodRhythmGame",[]],
    7, ["ScreenGui","stab",[]], 8, ["ScreenGui","reel",[14]],
    9, ["ScreenGui","CutsceneDialog",[]],
    10, ["TextLabel","settings",[]], 11, ["TextBox","input",[]],
    12, ["Frame","bar",[15]], 13, ["Frame","bar",[16]],
    14, ["Frame","disabledTemplate",[]],
    15, ["ImageLabel","warning",[12]], 16, ["ImageButton","sign",[]],
    17, ["ScreenGui","FishingUI",[]], 18, ["ScreenGui","FishingSettings",[]],
    19, ["ScreenGui","harpoonMinigame",[]], 20, ["ScreenGui","HarpoonCrosshair",[]])
IsMemoryReady() => connected
IsInFischGame() => true
FindPlayerGui() => guiRoot
ReadInstanceName(id) => nodes[id][2]
ReadClassName(id) => nodes[id][1]
ReadChildren(id) => nodes[id][3]
IsLikelyWindowUseGuiName(name) => name = "stab"
IsWindowUseScreenGuiEnabled(id) => id != 8
ReadAbsoluteRect(*) => {x:1,y:2,w:47,h:45}
ReadGuiObjectVisible(*) => true
ReadGuiImage(id) => "image-" id
ReadGuiText(id) => id = 11 ? "private-input" : "설정" Chr(10) "메뉴"
BuildReelContext(id) => {bar: id+9, fish: 1, playerbar: 2}
ReadFramePosition(*) => {X:0.3}
ReadFrameSize(*) => {X:0.4}
GetHalibutWarningCenter(bar) => bar = 12 ? 0.42 : ""
GetStellarwaveSignbar(reel) => reel = 4 ? 16 : 0
GetStellarwaveSignContainer(bar) => bar = 13 ? 13 : 0
CollectStellarwaveTopSigns(*) => [{img:"a",x:1,filled:false}]
CollectStellarwaveBottomButtons(*) => Map("b",16)
GetStellarwaveTopToBottomMap() => Map("a","b")
CountStellarwaveFilledStars(*) => 0
ShowWindowsNotification(*) => 0
FormatMousePosMarksForDump() {
    if failMarks
        throw Error("fixture write interrupted")
    return ["F6 marker"]
}
Check(condition, message) {
    if !condition
        throw Error(message)
}
CheckFailure(fishingOnly, path, previous) {
    try GuiDump.Capture(fishingOnly)
    catch {
        Check(FileRead(path) = previous, "Failed capture overwrote previous report")
        Check(!FileExist(path ".*.tmp"), "Incomplete temp file")
        return
    }
    throw Error("Expected capture to fail")
}

DirCreate(APPDATA_DIR)
try {
    allPath := GuiDump.Capture(false), fishPath := GuiDump.Capture(true)
    allText := FileRead(allPath), fishText := FileRead(fishPath)
    Check(allPath = APPDATA_DIR "\playergui-dump.txt" && fishPath = APPDATA_DIR "\fishing-gui-dump.txt", "Wrong paths")
    for term in ["[PlayerGui] PlayerGui","설정 메뉴","CutsceneDialog","F6 marker","disabledTemplate","[TextBox] input","FishingSettings"] {
        Check(InStr(allText,term), "Missing from PlayerGui " term)
        Check(!InStr(fishText,term), "Unexpected in fishing dump " term)
    }
    Check(!InStr(allText,"private-input"), "Leaked typed text")
    Check(InStr(fishText,"[ScreenGui] harpoonMinigame") && !InStr(fishText,"HarpoonCrosshair"), "Harpoon dump scope")
    for term in ["[ScreenGui] shakeui","[ScreenGui] stab","TranquilityRodRhythmGame","FishingUI","warning 47x45 @(1,2) vis img=image-15","[DUMP COMPLETE]"]
        Check(InStr(allText,term) && InStr(fishText,term), "Missing GUI item " term)
    for term in ["ROD=Halibut Harpoon","warnCenterX=0.42","fishCenterX=0.5000","playerbar L=0.3000 W=0.4000","Stellarwave filledPrefix=0","[OK] <<NEXT>>"]
        Check(InStr(fishText,term), "Missing reel information " term)
    StrReplace(fishText,"[ScreenGui] reel",,,&reels)
    Check(reels=2, "Expected two distinct enabled reels")
    FileAppend("GUI scope, dual reels, symbols, private inputs and cycle handling passed" Chr(10),"*")
    nodes[1][3] := [2,8]
    CheckFailure(true,fishPath,fishText)
    failMarks := true
    CheckFailure(false,allPath,allText)
    failMarks := false, guiRoot := 0
    CheckFailure(false,allPath,allText)
    guiRoot := 1, connected := false
    CheckFailure(true,fishPath,fishText)
    connected := true, nodes[1][3] := [5]
    Check(GuiDump.Capture(true)=fishPath && !InStr(FileRead(fishPath),"warnCenterX="), "Stale reel on shake-only capture")
    FileAppend("Absent GUI, disconnect, interrupted save and replacement passed" Chr(10),"*")
} finally {
    for filename in ["playergui-dump.txt","fishing-gui-dump.txt"]
        try FileDelete(APPDATA_DIR "\" filename)
    try DirDelete(APPDATA_DIR)
}
ExitApp()
