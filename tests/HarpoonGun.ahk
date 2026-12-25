; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Include ..\shared\HarpoonGun.ahk

; Only the saved GUI subtree and a simulated pointer. No process or clicks.
OnError((e,*) => (FileAppend(e.Line " " e.Message " " e.Stack Chr(10),"*"), ExitApp(2)))
global tree := Map(), Macro := {phase:"HARPOON",cycleEnabled:true,harpoon:0}, enabled := true
global equipped := "Halibut Harpoon Gun"
GetEquippedToolName() => equipped
FindPlayerGui() => 1
ReadChildren(id) => tree[id].kids
ReadParent(id) => tree[id].parent
ReadInstanceName(id) => tree[id].name
ReadClassName(id) => tree[id].cls
ReadAbsoluteRect(id) => tree[id].rect ? tree[id].rect.Clone() : 0
ReadGuiObjectVisible(id,*) => tree[id].visible
IsReelGuiVisible(id) => tree[id].visible
IsHarpoonUseEnabled() => enabled
ReadGuiText(id) => tree[id].caption
StripGuiMarkup(text) => RegExReplace(text,"<[^>]+>")
FindChildByName(id,name) {
    for child in tree[id].kids
        if tree[child].name = name
            return child
    return 0
}

Check(ok,why) {
    if !ok
        throw Error(why)
}

AddNode(parent,cls,name,visible := true,rect := 0,caption := "") {
    id := tree.Count+1
    tree[id] := {parent:parent, cls:cls, name:name, visible:visible, rect:rect, caption:caption, kids:[]}
    if parent
        tree[parent].kids.Push(id)
    return id
}

LoadShot(path) {
    tree.Clear()
    stack := Map(0,AddNode(0,"PlayerGui","PlayerGui"))
    reading := false
    for line in StrSplit(FileRead(path,"UTF-8"),Chr(10),Chr(13)) {
        if RegExMatch(line,"^  \[ScreenGui\] ")
            reading := RegExMatch(line,"^  \[ScreenGui\] (HarpoonCrosshair|harpoonMinigame) ")
        if !reading || !RegExMatch(line,"^( +)\[(\w+)\] (\S+)(.*)$",&m)
            continue
        depth := StrLen(m[1])//2
        rect := 0
        if RegExMatch(m[4]," (\d+)x(\d+) @\((-?\d+),(-?\d+)\)",&r)
            rect := {x:r[3]+0,y:r[4]+0,w:r[1]+0,h:r[2]+0}
        caption := RegExMatch(m[4],' text="(.*?)"',&v) ? v[1] : ""
        stack[depth] := AddNode(stack[depth-1],m[2],m[3],!RegExMatch(m[4]," (hid|disabled)\b"),rect,caption)
    }
}

class Pointer {
    focus := true
    x := -100, y := -100
    clicks := 0
    moves := 0
    changing := 0
    Ready() => this.focus
    Inside(r) => (this.x-r.x-r.w/2)**2 + (this.y-r.y-r.h/2)**2 <= (0.3*Min(r.w,r.h))**2
    Aim(r) {
        moved := !this.Inside(r)
        if moved {
            this.x := r.x+r.w/2, this.y := r.y+r.h/2
            this.moves++
        }
        if this.changing
            this.changing.Call()
        return moved ? "moved" : "ready"
    }
    Tap(r, logging := false, holdMs := 0) {
        if !this.focus || !this.Inside(r)
            return false
        this.clicks++
        this.holdMs := holdMs
        return logging ? {x:Round(r.x+r.w/2),y:Round(r.y+r.h/2),cursorX:Round(this.x),cursorY:Round(this.y),
            time:HarpoonLog.Stamp()} : true
    }
}

class StoppingPointer extends Pointer {
    Tap(r, logging := false, holdMs := 0) {
        pt := super.Tap(r,logging,holdMs)
        pt.downMs := pt.time.ms
        this.held := pt
        Macro.harpoon.Stop("stopped")
        return pt
    }

    Release(reason) {
        pt := this.held, this.held := 0
        pt.upMs := pt.downMs + 7
        pt.release := reason, pt.releaseInside := false
        return pt
    }
}

fixture := A_ScriptDir "\fixtures\harpoon-gun.txt"
LoadShot(A_Args.Length ? A_Args[1] : fixture)
f := HarpoonHud.Scan()
Check(f && f.buttons.Length = 1 && f.buttons[1].kind = "pull", "Expected exactly one active PULL")
Check(Abs(f.percent-73.6) < 0.0001,"Rendered progress mismatch")
b := f.buttons[1], p := Pointer()
gun := Macro.harpoon := HarpoonGun(p)
gun.Tick(0)
Check(p.clicks = 1 && gun.clicks = 1 && p.x = 1157 && p.y = 400 && gun.PercentText() = "73.6%",
    "First valid PULL must move and click on its first scan")
for at in [1,16,32,60,90,95,116]
    gun.Tick(at)
Check(p.clicks = 1,"Repeated on a subsequent frame")
FileAppend("Recorded Halibut Harpoon Gun: exactly 1 PULL at (1157,400), 73.6%" Chr(10),"*")

; A live title under a hidden button, a visible template and hit effects
; must not produce any input, even while the crosshair is visible.
tree[b.addr].visible := false
tree[FindChildByName(1,"HarpoonCrosshair")].visible := true
folder := FindChildByName(f.zone,"buttonTemplates")
for id in ReadChildren(folder)
    tree[id].visible := true
gun.Tick(150)
Check(!gun.seen.Count && p.clicks = 1 && p.moves = 1,"Hidden/template/FX click")
tree[b.addr].visible := true
tree[b.addr].rect.x -= 150
gun.Tick(171)
Check(p.x = 1007 && p.clicks = 2 && p.Inside(tree[b.addr].rect),"Reused an old position")
tree[b.addr].rect.x -= 80
gun.Tick(192)
Check(p.clicks = 2 && p.x = 1007,"Followed an already clicked button")
for i in [1,2,3,4,5]
    gun.Tick(266 + 100*i)
Check(p.clicks = 2,"Repeated a visible Halibut PULL " (p.clicks-1) " times")
FileAppend("Hidden duplicates, templates, hit effects and single-press Halibut passed" Chr(10),"*")

for pair in [["Halibut Harpoon Gun",1],["",1],["Steady Harpoon Gun",1],["Crystal Crasher",2],
    ["Shiny Relic Piercer",4],["Relic Piercer Clone",1]] {
    equipped := pair[1]
    p := Pointer(), gun := Macro.harpoon := HarpoonGun(p)
    loop 18
        gun.Tick(50*(A_Index-1))
    Check(p.clicks = pair[2],"Pull limit mismatch for " equipped)
}
equipped := "Halibut Harpoon Gun"
p := Pointer(), gun := Macro.harpoon := HarpoonGun(p)
gun.Tick(0)
gun.Tick(95)
tree[b.addr].visible := false
gun.Tick(115)
tree[b.addr].visible := true
gun.Tick(136)
p.focus := false
gun.Tick(157)
p.focus := true
gun.Tick(225)
gun.Tick(550)
Check(p.clicks = 1,"A short visibility gap or focus pause rearmed a clicked button")
; Releasing a held mouse button or returning to the game must not
; create a new attempt if the same PULL survived the pause.
p.focus := false
gun.Tick(600)
p.focus := true
gun.Tick(1550)
Check(p.clicks = 1,"A long focus pause rearmed an already clicked PULL")
tree[b.addr].visible := false
gun.Tick(1571)
tree[b.addr].visible := true
gun.Tick(1592)
Check(p.clicks = 1,"One late missing frame rearmed a persistent PULL")
; A different button may appear exactly at the same position.
tree[b.addr].visible := false
replacement := AddNode(f.zone,"ImageButton","pull",true,tree[b.addr].rect.Clone())
AddNode(replacement,"TextLabel","title",true,0,"PULL!")
gun.Tick(1613)
Check(p.clicks = 2,"An already-centered new PULL waited")
gun.Tick(1708)
Check(p.clicks = 2,"A distinct new button was suppressed at the old position")
tree[f.bar].rect.w := 500
gun.Tick(1729)
tree[f.screen].visible := false
gun.Tick(1750)
tree[f.screen].visible := true
tree[f.bar].rect.w := 0
gun.Tick(1811)
gun.Tick(1906)
Check(p.clicks = 3,"A completed shot suppressed a button in the next game")
FileAppend("Tool limits, brief gaps and focus return passed" Chr(10),"*")

; A new normal PULL is ready at its first scan, including a second
; button that appears while the first is still visible.
LoadShot(fixture)
f := HarpoonHud.Scan(), b := f.buttons[1]
p := Pointer(), gun := Macro.harpoon := HarpoonGun(p)
gun.Tick(10)
Check(p.clicks = 1 && p.x = 1157,"First PULL did not fire while moving")
other := AddNode(f.zone,"ImageButton","pull",true,{x:520,y:470,w:72,h:72})
AddNode(other,"TextLabel","title",true,0,"PULL!")
gun.Tick(55)
Check(p.clicks = 2 && p.x = 556,"Second PULL inherited a first-press wait")
gun.Tick(56)
Check(p.clicks = 2,"Duplicate across overlapping PULLs")

equipped := "Crystal Crasher"
LoadShot(fixture)
p := Pointer(), gun := Macro.harpoon := HarpoonGun(p)
gun.Tick(0)
Check(p.clicks = 1,"Multi-press gun delayed its first hit")
gun.Tick(89.99)
Check(p.clicks = 1,"Second normal press fired early")
gun.Tick(90)
Check(p.clicks = 2,"Second normal press did not respect its own interval")
equipped := "Halibut Harpoon Gun"
FileAppend("Immediate first press, overlapping targets and subsequent 90 ms repeat passed" Chr(10),"*")

; The first button can already be contracting when a higher-priority
; target disappears. Do not press a known shrinking button.
LoadShot(fixture)
f := HarpoonHud.Scan(), b := f.buttons[1]
p := Pointer(), gun := Macro.harpoon := HarpoonGun(p)
dark := AddNode(f.zone,"ImageButton","darkpull",true,{x:600,y:420,w:64,h:64})
AddNode(dark,"TextLabel","title",true,0,"PULL!")
for pair in [[0,18.56],[35,12.99],[95,10.20],[200,7.4]] {
    tree[dark].visible := pair[1] = 0
    w := pair[2], tree[b.addr].rect := {x:900-w/2,y:500-w/2,w:w,h:w}
    gun.Tick(pair[1])
}
Check(!p.clicks,"Pressed a PULL already shrinking before its first press")
FileAppend("Fading terminal PULL ignored" Chr(10),"*")

; The first response can arrive after an immediate second click.
; Keep the two observations separate and never block input on diagnostics.
FeedbackReplay(kind, path := "") {
    global Macro
    LoadShot(fixture)
    frame := HarpoonHud.Scan(), previous := frame.buttons[1].addr
    mouse := Pointer(), controller := Macro.harpoon := HarpoonGun(mouse)
    if path
        controller.SetLog(path)
    if kind = "old effect"
        AddNode(frame.zone,"Frame","hitfx",true,tree[previous].rect.Clone())
    controller.Tick(95)
    Check(mouse.clicks = 1 && mouse.holdMs = 34,"Single PULL hold missing")
    if kind != "progress alone"
        tree[previous].rect := {x:1127,y:370,w:60,h:60}
    other := AddNode(frame.zone,"ImageButton","pull",true,{x:750,y:450,w:90,h:90})
    AddNode(other,"TextLabel","title",true,0,"PULL!")
    tree[frame.bar].rect.w := 375
    controller.Tick(150)
    Check(mouse.clicks = 2,"Previous PULL delayed the next click")
    if kind = "fresh effect"
        AddNode(frame.zone,"Frame","hitfx",true,{x:1095,y:338,w:124,h:124})
    if kind = "far effect"
        AddNode(frame.zone,"Frame","hitfx",true,{x:700,y:525,w:124,h:124})
    if kind != "shrink alone"
        tree[frame.bar].rect.w := kind = "rounding" ? 374.5 : 358
    hint := kind = "loss" || kind = "old effect" || kind = "far effect" || kind = "late effect"
    controller.Tick(175)
    Check((controller.feedback.Length && controller.feedback[1].loss) = hint,"Incorrect drop hint on " kind)
    if kind = "late effect" {
        AddNode(frame.zone,"Frame","hitfx",true,{x:1095,y:338,w:124,h:124})
        controller.Tick(215)
        Check(controller.feedback.Length = 1 && controller.feedback[1].id = 2,"Late hit matched the wrong PULL")
    }
    tree[previous].visible := tree[other].visible := false
    third := AddNode(frame.zone,"ImageButton","pull",true,{x:650,y:455,w:90,h:90})
    AddNode(third,"TextLabel","title",true,0,"PULL!")
    controller.Tick(240)
    Check(mouse.clicks = 3 && controller.feedback.Length <= 2,"Next PULL was delayed by feedback")
    controller.SetLog("","stopped")
}

for variant in ["loss","old effect","far effect","fresh effect","late effect","shrink alone","progress alone","rounding"]
    FeedbackReplay(variant)
FileAppend("Late hit and drop hints preserved across immediate consecutive pulls" Chr(10),"*")


; Only Cusk-Shot's visible Dark PULL gets rapid input. Its normal button
; must become eligible again when the dark bonus expires.
LoadShot(fixture)
f := HarpoonHud.Scan(), b := f.buttons[1]
p := Pointer(), gun := Macro.harpoon := HarpoonGun(p)
dark := AddNode(f.zone,"ImageButton","darkpull",true,{x:600,y:420,w:64,h:64})
AddNode(dark,"TextLabel","title",true,0,"PULL!")
gun.Tick(0)
Check(p.x = 632 && p.y = 452 && gun.status = "DARK PULL","Dark priority")
gun.Tick(21)
gun.Tick(42)
Check(p.clicks = 1,"Rapid-click pacing")
gun.Tick(63)
Check(p.clicks = 2,"Dark button not repeated")
gun.Tick(2000)
Check(p.x = 1157 && p.y = 400 && p.clicks = 3,"Expired Dark PULL did not give way immediately")
gun.Tick(2021)
Check(p.clicks = 3,"Repeated normal button after Dark PULL")
FileAppend("DARK PULL priority, pacing, two-second window and return passed" Chr(10),"*")

ChangeAtHover(kind) {
    global enabled
    switch kind {
        case "disable": tree[f.screen].visible := false
        case "new screen": tree[f.screen].parent := 999
        case "hidden zone": tree[f.zone].visible := false
        case "reparent": tree[b.addr].parent := f.track
        case "hidden button": tree[b.addr].visible := false
        case "fake": tree[b.addr].name := "shake"
        case "wrong class": tree[b.addr].cls := "Frame"
        case "hidden text": tree[b.title].visible := false
        case "replaced text": tree[b.title].caption := "BUY"
        case "empty": tree[b.addr].rect.w := 0
        case "fading": tree[b.addr].rect := {x:1127,y:370,w:60,h:60}
        case "off zone": tree[b.addr].rect.x := 1500
        case "moved": tree[b.addr].rect.x -= 100
        case "completed": tree[f.bar].rect.w := 500
        case "missing bar": tree[f.bar].parent := 999
        case "focus": p.focus := false
        case "stop": Macro.cycleEnabled := false
        case "toggle": enabled := false
        case "other phase": Macro.phase := "FISHING"
        case "new session": Macro.harpoon := HarpoonGun(p)
    }
}

for kind in ["disable","new screen","hidden zone","reparent","hidden button","fake","wrong class",
    "hidden text","replaced text","empty","fading","off zone","moved","completed","missing bar",
    "focus","stop","toggle","other phase","new session"] {
    LoadShot(fixture)
    enabled := Macro.cycleEnabled := true, Macro.phase := "HARPOON"
    f := HarpoonHud.Scan(), b := f.buttons[1]
    p := Pointer(), gun := Macro.harpoon := HarpoonGun(p)
    p.changing := ChangeAtHover.Bind(kind)
    gun.Tick(0)
    Check(!p.clicks && !gun.clicks,"Clicked after " kind)
}
FileAppend("20 target, visibility, geometry, focus and cancellation races passed" Chr(10),"*")

enabled := Macro.cycleEnabled := true, Macro.phase := "HARPOON"

LoadShot(fixture)
f := HarpoonHud.Scan()
p := Pointer(), gun := Macro.harpoon := HarpoonGun(p)
tree[f.screen].visible := false
gun.Tick(0)
Check(!p.moves && gun.status = "발사 대기","Aimed outside minigame")
tree[f.screen].visible := true, p.focus := false
gun.Tick(80)
Check(!p.moves && !p.clicks,"Background operation")
p.focus := true
gun.Tick(160)
gun.Tick(255)
tree[f.bar].rect.w := 500
gun.Tick(300)
Check(gun.PercentText() = "100.0%" && p.clicks = 1 && !gun.seen.Count,"Completion still clicked")
tree[f.screen].visible := false
gun.Tick(400)
Check(gun.PercentText() = "---" && gun.status = "발사 대기","Stale progress")
tree[f.screen].visible := true
tree[f.bar].rect.w := 0
gun.Tick(500)
Check(p.clicks = 2,"New game did not click on the first scan")
gun.Tick(595)
Check(gun.PercentText() = "0.0%" && p.clicks = 2 && gun.clicks = 1,"Could not join the next shot")
FileAppend("Aim wait, focus recovery, completion and consecutive games passed" Chr(10),"*")

; Move the target during the final confirmation. A stale position must
; be rejected, then reacquired on the next valid scan without a timer.
cases := 0
for size in [40,72,120] {
    for step in [16,21,33,50] {
        for speed in [180,480,1100] {
            for sign in [-1,1] {
                LoadShot(fixture)
                f := HarpoonHud.Scan(), b := f.buttons[1]
                p := Pointer(), gun := Macro.harpoon := HarpoonGun(p)
                r := tree[b.addr].rect := {x:920,y:340,w:size,h:size}
                p.changing := (*) => (r.x += sign*step*speed/1000)
                gun.Tick(0)
                inside := p.Inside(r)
                Check(p.clicks = (inside ? 1 : 0),"Stale moving target click")
                p.changing := 0
                gun.Tick(step)
                Check(p.clicks = 1 && p.Inside(r),"Moving target " size "/" step "/" speed)
                cases++
            }
        }
    }
}
FileAppend(cases " moving PULL cases passed" Chr(10),"*")

; Verify the file written by the controller with two different HUD samples
; in a tick. This simulates movement and a progress change while aiming.
ChangeBeforeTap() {
    tree[f.bar].rect.w := 380
    tree[b.addr].rect.x += 2
}

testDir := A_Temp "\Hikari-Harpoon-" A_TickCount "-" Random(1000,9999)
DirCreate(testDir)
logPath := testDir "\harpoon-debug.log"
try {
    LoadShot(fixture)
    f := HarpoonHud.Scan(), b := f.buttons[1]
    p := Pointer(), gun := Macro.harpoon := HarpoonGun(p)
    gun.SetLog(logPath)
    tree[f.screen].visible := false
    gun.Tick(0)
    Check(!FileExist(logPath),"Logged while waiting for the manual shot")
    tree[f.screen].visible := true
    p.changing := (*) => (p.x := 400) ; Pointer left the target before the first attempt.
    gun.Tick(80)
    tree[b.addr].rect.x += 8
    tree[f.bar].rect.w := 378
    p.changing := ChangeBeforeTap
    gun.Tick(175)
    p.changing := 0
    tree[f.bar].rect.w := 370
    gun.Tick(201)
    loop 30
        gun.Tick(201 + A_Index*21)
    tree[b.addr].visible := false
    gun.Tick(860)
    tree[f.bar].rect.w := 500
    gun.Tick(881)
    tree[f.screen].visible := false
    gun.Tick(902)
    Check(!gun.logError && p.clicks = 1,"Trace logging failed or changed input")
    contents := FileRead(logPath,"UTF-8")
    Check(RegExMatch(contents,"^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3} event=START session=\d+ tMs=0\.000 progress=73\.60 normalLimit=1"),"Start time or limit missing")
    Check(RegExMatch(contents,"event=SHOW .*button=1 kind=pull cx=1157\.00 cy=400\.00 w=120\.00 h=120\.00"),"Missing PULL position")
    Check(RegExMatch(contents,"event=MOVE .*button=1 kind=pull cx=1165\.00"),"Missing movement")
    Check(InStr(contents,"before=73.60 progress=75.60 delta=+2.00 clicks=0")
        && InStr(contents,"before=75.60 progress=76.00 delta=+0.40 clicks=0"),"Scan and confirmation progress not distinguished")
    Check(RegExMatch(contents,"event=CLICK .*button=1 kind=pull press=1 click=1 cx=1167\.00 cy=400\.00 .*targetX=1167 targetY=400 cursorX=1165 cursorY=400 ageMs=[\d.]+ .*progress=76\.00"),"Stale click position, cursor or progress")
    Check(InStr(contents,"before=76.00 progress=74.00 delta=-2.00 clicks=1")
        && RegExMatch(contents,"event=HIDE .*button=1 kind=pull clicks=1"),"Progress loss or disappearance missing")
    Check(InStr(contents,"reason=closed progress=100.00 peak=100.00 buttons=1 clicks=1 repeats=0 noClick=0 drops=1"),"Incorrect completed session")
    Check(StrSplit(Trim(contents,Chr(13) Chr(10)),Chr(10)).Length = 11,"Unchanged ticks should not duplicate events")
    FileAppend("Harpoon file trace: movement, dispatch timing, pre-click progress, negative deltas and completion passed" Chr(10),"*")

    ; Disabling and enabling logging must not reset click protection.
    LoadShot(fixture)
    f := HarpoonHud.Scan(), b := f.buttons[1]
    gun.Tick(1000)
    gun.Tick(1095)
    gun.SetLog()
    afterToggle := FileRead(logPath,"UTF-8")
    Check(InStr(afterToggle,"reason=disabled") && p.clicks = 2,"Disable did not flush")
    tree[f.bar].rect.w := 400
    gun.Tick(1200)
    Check(FileRead(logPath,"UTF-8") = afterToggle && p.clicks = 2,"Logging continued while disabled")
    gun.SetLog(logPath)
    gun.Tick(1400)
    p.focus := false
    gun.Tick(1421)
    paused := SubStr(FileRead(logPath,"UTF-8"), StrLen(afterToggle)+1)
    Check(p.clicks = 2 && InStr(paused,"reason=paused progress=80.00")
        && !InStr(paused,"event=CLICK"),"Rearmed or logged a phantom click after a toggle")

    ; Two simultaneous buttons must have separate identities. Repeated
    ; dark presses are intentional and remain visible in the summary.
    dark := AddNode(f.zone,"ImageButton","darkpull",true,{x:600,y:420,w:64,h:64})
    AddNode(dark,"TextLabel","title",true,0,"PULL!")
    p := Pointer(), gun := Macro.harpoon := HarpoonGun(p)
    gun.SetLog(logPath)
    gun.Tick(0)
    gun.Tick(21)
    gun.Tick(42)
    gun.Tick(63)
    gun.SetLog("","stopped")
    darkText := SubStr(FileRead(logPath,"UTF-8"), StrLen(afterToggle)+StrLen(paused)+1)
    Check(InStr(darkText,"button=1 kind=darkpull press=2 click=2")
        && InStr(darkText,"button=2 kind=pull") && InStr(darkText,"reason=stopped")
        && InStr(darkText,"buttons=2 clicks=2 repeats=1 noClick=1 drops=0"),"Dark repeat accounting")

    LoadShot(fixture)
    f := HarpoonHud.Scan(), b := f.buttons[1]
    p := Pointer(), gun := Macro.harpoon := HarpoonGun(p)
    gun.SetLog(logPath)
    p.changing := ChangeAtHover.Bind("completed")
    gun.Tick(0)
    gun.SetLog("","exit")
    Check(!p.clicks && InStr(FileRead(logPath,"UTF-8"),"reason=exit progress=100.00 peak=100.00 buttons=1 clicks=0 repeats=0 noClick=1 drops=0"),
        "A cancelled press or a final progress update was misreported")

    ; An invalid output path must not interrupt input or retry a click.
    LoadShot(fixture)
    p := Pointer(), gun := Macro.harpoon := HarpoonGun(p)
    gun.SetLog(testDir)
    gun.Tick(0)
    gun.Tick(21)
    gun.Tick(200)
    Check(gun.logError && !gun.trace && p.clicks = 1,"Log failure changed macro behavior")
    gun.SetLog()
    gun.SetLog(logPath)
    gun.Tick(500)
    gun.SetLog()
    Check(!gun.logError && p.clicks = 1,"Log recovery rearmed a clicked button")
    FileAppend("Harpoon log toggles, focus, dark repeats, final confirmation, cancellation and failed file writes passed" Chr(10),"*")

    ; Run both controllers on the same changing HUD. Compare the actual
    ; pointer targets and count on every tick, not just the final totals.
    for tool in ["Halibut Harpoon Gun","Crystal Crasher","Relic Piercer",""] {
        equipped := tool
        LoadShot(fixture)
        f := HarpoonHud.Scan(), b := f.buttons[1]
        dark := AddNode(f.zone,"ImageButton","darkpull",false,{x:620,y:510,w:60,h:60})
        AddNode(dark,"TextLabel","title",true,0,"PULL!")
        plain := HarpoonGun(Pointer()), logged := HarpoonGun(Pointer())
        beforeSize := FileGetSize(logPath)
        logged.SetLog(logPath)
        loop 240 {
            i := A_Index
            tree[b.addr].rect.x := 540 + Mod(i*9,720)
            tree[b.addr].visible := Mod(i,40) != 0
            tree[dark].visible := i >= 90 && i < 130
            tree[f.bar].rect.w := Mod(i*3,500)
            for controller in [plain,logged] {
                Macro.harpoon := controller
                controller.input.focus := i != 48
                controller.Tick(i*21)
            }
            Check(plain.input.x = logged.input.x && plain.input.y = logged.input.y
                && plain.input.clicks = logged.input.clicks && !logged.logError,"Logging changed target or timing at " i)
        }
        logged.SetLog("","stopped")
        reader := FileOpen(logPath,"r","UTF-8")
        try {
            reader.Pos := beforeSize
            trace := reader.Read()
        } finally {
            reader.Close()
        }
        Check(StrSplit(trace,"event=CLICK ").Length-1 = logged.input.clicks && InStr(trace," gapMs="),
            "Not every dispatched click was recorded for " tool)
    }
    FileAppend("960 paired HUD ticks with logging on and off produced identical pointer targets and click counts" Chr(10),"*")

    ; Check actual SHOW → CLICK timestamps separately from virtual ticks.
    LoadShot(fixture)
    equipped := "Halibut Harpoon Gun"
    beforeSize := FileGetSize(logPath)
    p := Pointer(), gun := Macro.harpoon := HarpoonGun(p)
    gun.SetLog(logPath)
    gun.Tick()
    Check(p.clicks = 1,"First real-clock scan did not issue the click")
    gun.Tick()
    gun.SetLog("","stopped")
    reader := FileOpen(logPath,"r","UTF-8")
    try {
        reader.Pos := beforeSize
        timed := reader.Read()
    } finally {
        reader.Close()
    }
    if A_Args.Has(2) && A_Args[2] = "--show-trace"
        FileAppend(timed,"*")
    Check(p.clicks = 1 && InStr(timed,"firstPullMs=0") && InStr(timed,"clicks=1 repeats=0")
        && RegExMatch(timed,"event=CLICK .*ageMs=([\d.]+)",&elapsed) && elapsed[1] >= 0 && elapsed[1] < 90,
        "Unexpected real-time first press or repeat")
    FileAppend("Real-clock PULL issued after " elapsed[1] " ms" Chr(10),"*")

    FeedbackReplay("loss",logPath)
    FeedbackReplay("fresh effect",logPath)
    notes := FileRead(logPath,"UTF-8")
    Check(InStr(notes,"singleHoldMs=34 hover=relative") && !InStr(notes,"event=RECOVERY")
        && RegExMatch(notes,"event=DROP_HINT .*button=1 nextButton=2 drop=3\.40")
        && RegExMatch(notes,"event=HITFX .*button=1 afterMs=80\.000 cx=1157\.00 cy=400\.00"),
        "Feedback log missed the matched effect or drop hint")

    LoadShot(fixture)
    p := StoppingPointer(), gun := Macro.harpoon := HarpoonGun(p)
    gun.SetLog(logPath)
    gun.Tick(0)
    gun.Tick(95)
    stopped := SubStr(FileRead(logPath,"UTF-8"), StrLen(notes)+1)
    Check(!gun.pending && !gun.trace && !p.held && p.clicks = 1 && StrSplit(stopped,"event=CLICK ").Length = 2
        && RegExMatch(stopped,"holdMs=7\.000 upAtMs=[\d.]+ release=stopped releaseInside=0")
        && InStr(stopped,"reason=stopped progress=73.60 peak=73.60 buttons=1 clicks=1 repeats=0 noClick=0"),
        "Stopping inside a press lost or duplicated the last CLICK")
    FileAppend("Interrupted press logged once before the end of the session" Chr(10),"*")
} catch as e {
    ; Let cleanup finish before the top-level error handler exits.
    traceFailure := e
} finally {
    if FileExist(logPath)
        FileDelete(logPath)
    DirDelete(testDir)
}
if IsSet(traceFailure)
    throw traceFailure
