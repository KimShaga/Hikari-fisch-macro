; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Include ..\shared\ActiveReel.ahk

; Offline, synthetic records only. No process handles, game input or raw dumps.
OnError((e, *) => (FileAppend(e.Line " " e.Message " " e.Stack Chr(10), "*"), ExitApp(2)))
Check(ok, message) {
    if !ok
        throw Error(message)
}

global OFFSETS_ROBLOX_VERSION := ActiveReel.build, RBLX_PID := 1
global OFFSETS := Map("PlayerUserId", 16, "PlayerCharacter", 24)
global game := Fixture()
GetRunningRobloxVersionHash(*) => game.version
IsInFischGame() => true
GetDataModel() => 101
GetLocalPlayer() => 106
FindChildByClass(p, k) => p = 101 && k = "ReplicatedStorage" ? 102 : 0
FindChildByName(p, k) => Map("102/client",103, "103/legacyControllers",104, "104/ReelController",game.module).Get(p "/" k, 0)
ReadClassName(p) => p = game.module ? "ModuleScript" : p = 107 ? "Tool" : ""
ReadParent(p) => game.parents.Get(p, 0)
ReadInt64(p) => p = 106+16 ? game.owner : 0
ReadByte(p) => p = game.state ? 9 : 0
ReadPointer(p) => game.refs.Get(p, 0)
IsValidUserPointer(p) => p >= 0x10000 && p < 0x10000000
IsReelGuiVisible(p) => game.visible && p = game.ctx.reel
ReadBytes(p, n) {
    b := game.blocks.Get(p, 0)
    if p = game.swapAt && !--game.remaining
        NumPut("UInt", 0, b, 12)
    return b && b.Size >= n ? b : 0
}

class Fixture {
    version := ActiveReel.build
    module := 0x10000
    state := 0x11000
    owner := 7654321
    visible := true
    blocks := Map()
    refs := Map()
    parents := Map(107,0x12000, 108,106, 109,108, 110,109, 111,110, 112,110)
    ctx := {gui:108, reel:109, bar:110, playerbar:111, fish:112}
    next := 0x20000
    swapAt := 0

    __New() {
        this.refs[106+24] := 0x12000
        this.refs[this.state+32] := 0x13000
        NumPut("UPtr", this.state, "UInt", 4, this.Put(this.module+0x148,12))
        this.Value(this.Put(0x13000+0x620,16), 0, 6, 0x14000)
        this.Array(0x14000, 4, 0x15000)
        this.Value(this.Put(0x15000+3*16,16), 0, 6, 0x16000)
        this.refs[0x17000+16] := 0x16000
        this.published := this.Table(0x16000, 2, [["ActiveReel",6,0x17000], ["__index",6,0x16000], ["type",5,"reel"]])
        this.reel := this.Table(0x17000, 4, [["rod",8,107], ["reel",8,109], ["reel_bar",8,110],
            ["reel_playerbar",8,111], ["active",1,1], ["fish",6,0x18000], ["stats",6,0x19000],
            ["resilience",3,126.66], ["_active_modifiers",6,0x1A000], ["Resilience",3,75]])
        this.fish := this.Table(0x18000, 2, [["Name",5,"Red Snapper"], ["Weight",3,10.2],
            ["CaughtBy",3,this.owner], ["Mutation",5,"Translucent"]])
        this.stats := this.Table(0x19000, 1, [["Resilience",3,126.66], ["resilience",3,75]])
        this.Table(0x1A000, 0, [["resilience",6,0x1B000]])
        this.Table(0x1B000, 0, [["add",6,0x1C000]])
        this.Array(0x1C000, 1, 0x1D000)
        this.Value(this.Put(0x1D000,16), 0, 3, 126.66)
    }

    Put(at, n) => this.blocks[at] := Buffer(n, 0)

    Value(buf, i, tag, value) {
        if tag = 5 {
            ptr := this.next += 0x100
            bytes := StrPut(value, "UTF-8")
            header := this.Put(ptr, 24)
            NumPut("UChar", 5, header)
            NumPut("UInt", bytes-1, header, 20)
            StrPut(value, this.Put(ptr+24, bytes), "UTF-8")
            value := ptr
        } else if tag = 8 {
            ptr := this.next += 0x100
            header := this.Put(ptr, 24)
            NumPut("UChar", 8, header)
            NumPut("UInt", 16, header, 4)
            NumPut("UPtr", value, header, 16)
            value := ptr
        }
        NumPut(tag = 3 ? "Double" : "UPtr", value, buf, i)
        NumPut("UInt", tag, buf, i+12)
    }

    Array(ptr, n, first) {
        head := this.Put(ptr, 48)
        NumPut("UChar", 6, head)
        NumPut("UInt", n, head, 8)
        NumPut("UPtr", first, head, 40)
    }

    Table(ptr, logSize, rows) {
        head := this.Put(ptr, 40)
        NumPut("UChar", 6, head)
        NumPut("UChar", logSize, head, 4)
        NumPut("UPtr", ptr+256, head, 32)
        b := this.Put(ptr+256, 32 << logSize)
        for i, row in rows {
            this.Value(b, (i-1)*32, row[2], row[3])
            this.Value(b, (i-1)*32+16, 5, row[1])
            NumPut("UInt", 0xF5, b, (i-1)*32+28)
        }
        return b
    }
}

r := ActiveReel(), ctx := game.ctx
f := r.Refresh(ctx)
Check(f && f.species == "Red Snapper" && f.kg = 10.2 && f.mutation == "Translucent", "Missing local fish")
Check(f.points = 126.66 && f.matches = 3, "Wrong applied resilience")
Check(r.Label() == "Red Snapper · Translucent" && InStr(r.Detail(), "10.2 kg") && InStr(r.Detail(),"126.66"), "Display")
Check(!InStr(r.Report(), game.owner) && InStr(r.Report(), "source=memory") && InStr(r.Report(), "kg=10.2 |"), "Log fields")
Check(!r.Refresh(0) && !r.live && r.last = f, "Closing frame must hide live data and retain final sample for log")
game.owner += 1
Check(!r.Refresh(ctx) && !r.live, "Other player")
game.owner -= 1
for id in [107,108,109,110,111,112] {
    parent := game.parents[id]
    game.parents[id] := 0
    Check(!r.Refresh(ctx), "Detached UI or rod")
    game.parents[id] := parent
}
game.visible := false
Check(!r.Refresh(ctx), "Hidden reel")
game.visible := true
NumPut("UInt", 0, game.reel, 4*32)
Check(!r.Refresh(ctx), "Inactive reel")
NumPut("UInt", 1, game.reel, 4*32)
NumPut("Double", 121.66, game.stats)
f := r.Refresh(ctx)
Check(f && f.matches = 0 && f.points = "" && InStr(r.Detail(), "미확인"), "Conflicting numbers")
NumPut("UInt", 0, game.stats, 12)
Check(!r.Refresh(ctx).matches, "Wrong tag")
NumPut("UInt", 3, game.stats, 12)
NumPut("UInt", 2, game.blocks[0x1C000], 8)
for points in [0, -60, 1095, 27.125] {
    NumPut("Double", points, game.reel, 7*32)
    NumPut("Double", points, game.stats)
    f := r.Refresh(ctx)
    Check(f && f.matches = 2 && f.points = points, "Do not sum or clamp a modifier list")
    Check(InStr(r.Detail(), "Resilience " points), "Lost precision in display")
}
game.Value(game.fish, 0, 5, "Unlisted Fish")
NumPut("UInt", 0, game.fish, 3*32+12)
f := r.Refresh(ctx)
Check(f.species == "Unlisted Fish" && f.mutation = "" && !InStr(r.Label(), "Snapper"), "No species lookup or stale mutation")
game.swapAt := 0x16000+256, game.remaining := 2
Check(!r.Refresh(ctx) && !r.live, "ActiveReel changed between reads")
Check(!r.Refresh(ctx), "No active record")
game.swapAt := 0
NumPut("UInt", 6, game.published, 12)
Check(r.Refresh(ctx), "Read failed to recover")
NumPut("UChar", 31, game.blocks[0x17000], 4)
Check(!r.Refresh(ctx), "Unbounded node count")
NumPut("UChar", 4, game.blocks[0x17000], 4)
game.blocks.Delete(0x18000)
Check(!r.Refresh(ctx), "Failed read reused previous fish")
Check(!r.Refresh({reel:123}) && !r.last && InStr(r.Report(), "unknown"), "Replacement retained previous catch")
game.version := "unknown"
r := ActiveReel()
Check(!r.Refresh(ctx) && r.unsupported && !r.last, "Unsupported version")
FileAppend("Active reel identity, values, display, resets and read failures passed" Chr(10), "*")
