; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Include ..\shared\Terminus.ahk

OnError((e, *) => (FileAppend(e.Line " " e.Message " " e.Extra " " e.Stack Chr(10), "*"), ExitApp(2)))
Check(ok, msg) {
    if !ok
        throw Error(msg)
}

names := StrSplit("Frostwyrm|Livyatan|Scylla|Plesiosaur|Colossal Ethereal Dragon|Ancient Goldwraith|Bloop Fish|Wyvern|Ancestral Pliosaur|Elder Mossjaw|Awakened Omnithal|Profane Leviathan|Colossus Reef Titan|Ancient Kraken|Skeletal Leviathan|Ancestral Abaia|Veiled Charybdis|Photic Terrosunder|Tidecrasher Archon|Helios Sunray|Kerauno Wyrm|Legionnaire Lamprey|Styx Angler|Skolopendra|Olympian Devil", "|")
bases := [-20,-50,1,-10,-100,-50,-40,-50,-15,-50,-50,-50,-80,1,-100,12,-70,-50,-5,-50,-100,-10,-10,-100,-150]
Check(TerminusRun.Choices().Length = 25, "Choice count")
for invalid in [0, 26, 1.5] {
    try TerminusRun(invalid)
    catch ValueError
        continue
    throw Error("Invalid start was accepted")
}
Check(TerminusRun.Outcome("Terminus Challenge Failed. (13/25)") = "failed", "Failure")
Check(TerminusRun.Outcome("Terminus Challenge Completed!") = "finish", "Completion")
Check(TerminusRun.Outcome("터미너스 시련 실패 (2/25)") = "failed", "Korean failure")
for note in ["[Interact to start the Terminus Challenge]", "Failed. (13/25)", "Catch completed", "Terminus Challenge Failure"]
    Check(!TerminusRun.Outcome(note), "Unrelated notice")

t := TerminusRun()
Check(t.fishBase = -20 && t.estimate = -20 && t.missing != "", "Base if equipment is unavailable")
t.Equipment("Halibut Harpoon", "", Map("status", ["Exalted","Wisdom"], "enchant", ["Starforged Spirit"]))
Check(t.estimate = 61 && InStr(t.missing, "Wisdom") && InStr(t.missing, "미끼"), "Partial HUD")
t.Equipment("Halibut Harpoon", "Obsidian-Bone", Map("status", ["Exalted"], "enchant", ["Starforged Spirit"]))
Check(t.estimate = 116 && t.missing = "", "Equipment and bonuses")
Check(t.Select({species:"Frostwyrm", points:126.66, matches:2}) = 126.66 && t.source = "memory", "Same fish")
Check(t.Select({species:"Livyatan", points:999, matches:3}) = 116 && t.source = "estimate", "Wrong fish")
Check(t.Select({species:"Frostwyrm", points:999, matches:1}) = 116, "Unverified reading")
Check(t.Step(0, false, 100) = "wait" && !t.seen, "Hidden stale progress on arm")
now := 1000
for index, fish in names {
    Check(t.stage = index && t.Species() = fish && t.fishBase = bases[index], "Order and table " index)
    Check(t.estimate = 136 + bases[index] && t.source = "estimate", "Estimate " index)
    Check(t.Step(now, true, 30) = "fish", "Active " index)
    Check(t.Step(now+30, true, 96) = "fish", "Ordinary gain")
    Check(t.Step(now+40, true, 0) = "wait", "Debounce bad sample")
    Check(t.Step(now+45, true, 97) = "fish" && t.stage = index, "Rejected transient zero")
    Check(t.Step(now+50, true, 99.6) = "fish" && t.clearAt < 0, "No rounding")
    Check(t.Step(now+80, true, 100) = "wait", "Release at completion")
    Check(t.Step(now+110, true, 100) = "wait" && t.stage = index, "Repeated 100")
    if index = 25
        break
    if Mod(index, 2) = 0
        Check(t.Step(now+150, false, "") = "wait", "Inter-wave gap")
    Check(t.Step(now+400, true, 25) = "wait", "New bar")
    Check(t.Step(now+420, true, 25) = "next" && t.cleared = index, "Restart")
    now += 1000
}
Check(t.Step(now+120, false, "") = "wait" && t.Step(now+550, false, "") = "finish", "Last fish")
Check(t.stage = 25 && t.Final(), "No wrap")
t := TerminusRun(25)
t.Step(100, true, 99.9)
Check(t.Step(8200, true, 99.9) = "timeout", "No victory from a stalled bar")
t := TerminusRun(14)
Check(t.Species() = "Ancient Kraken" && t.cleared = 13, "Mid-run start")
t.Step(10, true, 50)
Check(t.Step(30, false, "") = "wait" && t.Step(800, true, 15) = "resume" && t.stage = 14, "Blink")
t.Step(900, true, 98)
t.Step(1000, false, "")
t.Step(1100, true, 25)
Check(t.Step(1120, true, 26) = "next" && t.stage = 15, "Missed final frame")
for v in [98, 91, 83, 64, 55, 30, 20, 10, 0]
    Check(t.Step(1200+A_Index*100, true, v) = "fish" && t.stage = 15, "Gradual decline")
Check(t.Step(2200, false, "") = "wait" && t.Step(10201, false, "") = "timeout", "Never recast on lost GUI")
FileAppend("Terminus order, equipment, validation and 25-wave transitions passed`n", "*")
ExitApp(0)
