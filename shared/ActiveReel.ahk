; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0

; One reader per ordinary, Halibut or Noiseform cast. Read the ReelController result
; for this build of Fisch. Never retain an address or a catch across casts.
class ActiveReel {
    static build := "version-c1f9d027352b4852"
    module := 0
    keys := Map()
    live := 0
    last := 0
    reel := 0
    record := 0
    retryAt := 0
    unsupported := false

    static Decimal(value) {
        return IsNumber(value) ? RTrim(RTrim(Format("{:.6f}", value), "0"), ".") : ""
    }

    Label() {
        if !(fish := this.live)
            return "어종 미확인"
        return fish.species (fish.mutation != "" ? " · " fish.mutation : "")
    }

    Detail() {
        if this.unsupported
            return "현재 버전에서 메모리 판독을 지원하지 않습니다."
        fish := this.live
        weight := fish && IsNumber(fish.kg) ? ActiveReel.Decimal(fish.kg) " kg  ·  " : ""
        points := fish && fish.matches ? ActiveReel.Decimal(fish.points) : "미확인"
        return weight "Resilience " points
    }

    Report() {
        if !(fish := this.last)
            return "source=memory | fish=? | resilience=unknown"
        return "source=memory | fish=" fish.species " | mutation=" fish.mutation " | kg=" ActiveReel.Decimal(fish.kg)
            . " | resilience=" (fish.matches ? ActiveReel.Decimal(fish.points) : "unknown") " | matches=" fish.matches
    }

    Refresh(ctx) {
        this.live := 0
        if !ctx || this.unsupported
            return 0
        if ctx.reel != this.reel {
            this.reel := ctx.reel
            this.record := 0
            this.last := 0
        }
        ; The reel can be destroyed between any two reads. Missing data
        ; must never break the input loop or publish the preceding sample.
        try this.live := this.Read(ctx)
        if this.live
            this.last := this.live
        return this.live
    }

    FindModule() {
        global OFFSETS_ROBLOX_VERSION, RBLX_PID, OFFSETS
        running := ""
        try running := GetRunningRobloxVersionHash(RBLX_PID)
        if A_PtrSize != 8 || OFFSETS_ROBLOX_VERSION != ActiveReel.build || running != ActiveReel.build
            || !OFFSETS.Has("PlayerUserId") || !OFFSETS.Has("PlayerCharacter") {
            this.unsupported := true
            return 0
        }
        if !IsInFischGame()
            return 0
        root := FindChildByClass(GetDataModel(), "ReplicatedStorage")
        for name in ["client", "legacyControllers", "ReelController"] {
            if !root
                return 0
            root := FindChildByName(root, name)
        }
        return root && ReadClassName(root) = "ModuleScript" ? root : 0
    }

    ; The module stores a one-based reference to its returned table.
    ; Resolve it again on each refresh since the array can move.
    ControllerTable() {
        if !this.module && !this.unsupported && A_TickCount >= this.retryAt {
            this.retryAt := A_TickCount + 1000
            this.module := this.FindModule()
        }
        if !this.module
            return 0
        ref := this.Block(this.module + 0x148, 12)
        state := NumGet(ref, 0, "UPtr"), slot := NumGet(ref, 8, "UInt")
        if !slot || slot > 0x100000 || !IsValidUserPointer(state) || ReadByte(state) != 9
            return 0
        root := this.Pointer(state + 32)
        registry := this.TableValue(root + 0x620)
        header := this.Block(registry, 48)
        if NumGet(header, 0, "UChar") != 6 || slot > NumGet(header, 8, "UInt")
            return 0
        array := NumGet(header, 40, "UPtr")
        return IsValidUserPointer(array) ? this.TableValue(array + (slot-1)*16) : 0
    }

    CurrentRecord(controller) {
        static controllerKeys := Map("ActiveReel",6, "__index",6, "type",5)
        published := this.Fields(controller, controllerKeys)
        if published.Get("__index", 0) != controller || !(published.Get("type", "") == "reel")
            throw ValueError("Unexpected reel controller")
        return published.Get("ActiveReel", 0)
    }

    Read(ctx) {
        global OFFSETS
        static reelKeys := Map("active",1, "reel",8, "reel_bar",8, "reel_playerbar",8,
            "rod",8, "fish",6, "resilience",3, "stats",6, "_active_modifiers",6)
        static fishKeys := Map("Name",5, "Mutation",5, "Weight",3, "CaughtBy",3)
        static statKeys := Map("Resilience",3)
        controller := this.ControllerTable()
        if !controller || !(current := this.CurrentRecord(controller))
            return 0
        if current != this.record {
            this.record := current
            this.last := 0
        }
        if this.Pointer(current + 16) != controller
            return 0
        data := this.Fields(current, reelKeys)
        if !data["active"] || data["reel"] != ctx.reel || data["reel_bar"] != ctx.bar
            || data["reel_playerbar"] != ctx.playerbar
            return 0

        player := GetLocalPlayer()
        if !player || ReadParent(ctx.gui) != player || ReadParent(ctx.reel) != ctx.gui
            return 0
        character := this.Pointer(player + OFFSETS["PlayerCharacter"])
        if ReadParent(data["rod"]) != character || ReadClassName(data["rod"]) != "Tool"
            return 0
        fish := this.Fields(data["fish"], fishKeys)
        owner := ReadInt64(player + OFFSETS["PlayerUserId"])
        if owner <= 0 || fish["CaughtBy"] != owner || fish["Name"] = ""
            return 0

        ; Keep the final value separate from additive modifiers. A list
        ; with several terms cannot be compared to a single final value.
        points := "", matches := 0
        try {
            stats := this.Fields(data["stats"], statKeys)
            if Abs(stats["Resilience"] - data["resilience"]) < 0.000001 {
                points := data["resilience"]
                matches := 2
                if this.MatchesSingleAdd(data["_active_modifiers"], points)
                    matches := 3
            }
        }
        ; Discard a sample that straddled an end-of-cast or GUI replacement.
        if this.ControllerTable() != controller || this.CurrentRecord(controller) != current
            || ReadParent(ctx.bar) != ctx.reel || ReadParent(ctx.playerbar) != ctx.bar || ReadParent(ctx.fish) != ctx.bar
            || ReadParent(data["rod"]) != character || !IsReelGuiVisible(ctx.reel)
            return 0
        kg := fish.Get("Weight", "")
        return {species: fish["Name"], mutation: fish.Get("Mutation", ""),
            kg: IsNumber(kg) && kg >= 0 ? kg : "", points: points, matches: matches}
    }

    MatchesSingleAdd(modifiers, points) {
        static mods := Map("resilience",6), adds := Map("add",6)
        effect := this.Fields(modifiers, mods)["resilience"]
        add := this.Fields(effect, adds)["add"]
        head := this.Block(add, 48)
        if NumGet(head, 0, "UChar") != 6 || NumGet(head, 8, "UInt") != 1
            return false
        term := this.Block(NumGet(head, 40, "UPtr"), 16)
        return NumGet(term, 12, "UInt") = 3 && Abs(NumGet(term, 0, "Double") - points) < 0.000001
    }

    ; Read small typed tables in one block each. Key order changes with
    ; rehashing. Only decode the requested values, using case-sensitive keys.
    Fields(table, wanted) {
        header := this.Block(table, 40)
        logSize := NumGet(header, 4, "UChar")
        if NumGet(header, 0, "UChar") != 6 || logSize > 8
            throw ValueError("Unexpected reel table")
        nodes := this.Block(NumGet(header, 32, "UPtr"), 32 << logSize)
        found := Map()
        loop 1 << logSize {
            i := (A_Index - 1) * 32
            tag := NumGet(nodes, i+12, "UInt")
            if !tag || (NumGet(nodes, i+28, "UInt") & 15) != 5
                continue
            key := NumGet(nodes, i+16, "UPtr")
            if !this.keys.Has(key)
                this.keys[key] := this.Text(key)
            name := this.keys[key]
            if !wanted.Has(name) || wanted[name] != tag
                continue
            value := NumGet(nodes, i, "UPtr")
            switch tag {
                case 1: found[name] := NumGet(nodes, i, "UInt") = 1
                case 3:
                    number := NumGet(nodes, i, "Double")
                    if Abs(number) < 1e15
                        found[name] := number
                case 5: found[name] := this.Text(value)
                case 6: found[name] := value
                case 8:
                    item := this.Block(value, 24)
                    if NumGet(item, 0, "UChar") = 8 && NumGet(item, 4, "UInt") = 16
                        found[name] := NumGet(item, 16, "UPtr")
            }
        }
        return found
    }

    Text(ptr) {
        head := this.Block(ptr, 24)
        size := NumGet(head, 20, "UInt")
        if NumGet(head, 0, "UChar") != 5 || !size || size > 128
            return ""
        text := StrGet(this.Block(ptr+24, size), size, "UTF-8")
        return RegExMatch(text, "[\x00-\x1F|]") ? "" : Trim(text)
    }

    TableValue(at) {
        value := this.Block(at, 16)
        if NumGet(value, 12, "UInt") != 6
            throw ValueError("Missing reel table")
        return NumGet(value, 0, "UPtr")
    }

    Pointer(at) {
        ptr := ReadPointer(at)
        if !IsValidUserPointer(ptr)
            throw ValueError("Missing reel reference")
        return ptr
    }

    Block(at, size) {
        if !IsValidUserPointer(at) || !(result := ReadBytes(at, size))
            throw ValueError("Incomplete reel read")
        return result
    }
}
