; SPDX-License-Identifier: AGPL-3.0-only
#Include Resilience.ahk

; Optional ordinary-reel diagnostics. Keep table loading, species matching and
; file I/O out of the control loop. No estimate is carried to the next fish.
class ReelObservation {
    static Bait() {
        folder := FindChildByName(GetHotbarGui(), "Folder")
        if !folder
            return ""
        label := FindGuiDescendantByName(folder, "bait", 40)
        if !label
            return ""
        return this.ParseBait(StripGuiMarkup(ReadGuiText(label)))
    }

    static ParseBait(text) {
        return RegExMatch(text, "i)^\s*Current Bait:\s*(.+?)\s*(?:\[[×x]?[\d,]+\])?\s*$", &m)
            ? Trim(m[1]) : ""
    }

    ; Use the exact equipment cards, never the shop's current preview.
    static CardStat(safe, groups, item, isRod) {
        if !safe || item = ""
            return ""
        node := safe
        for group in groups {
            node := FindChildByNameCI(node, group)
            if !node
                return ""
        }
        node := FindChildByNameCI(node, item)
        node := FindChildByNameCI(node, "Stats")
        node := FindChildByNameCI(node, "Resilience")
        if isRod
            node := FindChildByNameCI(node, "Label")
        if !node || ReadClassName(node) != "TextLabel"
            return ""
        stat := StripGuiMarkup(ReadGuiText(node))
        return RegExMatch(stat, "i)^\s*(?:Resilience:\s*)?([+-]?[\d.]+)%?\s*$", &m) && IsNumber(m[1]) ? Number(m[1]) : ""
    }

    static CardStats(snap) {
        hud := FindChildByNameCI(FindPlayerGui(), "hud")
        safe := FindChildByNameCI(hud, "safezone")
        return {rod: this.CardStat(safe, ["equipment","Container","Rods","Main","ScrollingFrame"], snap.rod, true),
            bait: this.CardStat(safe, ["equipment","Right","Container","Baits","ScrollingFrame"], snap.bait, false)}
    }

    static Announcement() {
        if (root := FindHudAnnouncementsRoot())
            if (frame := FindChildByNameCI(root, "catch"))
                if (label := FindChildByNameCI(frame, "Main"))
                    return Trim(StripGuiMarkup(ReadHuntGuiText(label)))
        return ""
    }

    static Capture(includeCatch := true) {
        global ROD
        seen := []
        root := FindHudStatusesRoot()
        if root {
            for node in ReadChildren(root) {
                if ReadClassName(node) != "Frame" || !ReadGuiObjectVisible(node)
                    continue
                ; Permanent construct statuses have empty timers, so the
                ; timed potion/shell filter intentionally skips them.
                key := RegExReplace(ReadInstanceName(node), "i)[0-9a-f]{32}$")
                seen.Push(RegExReplace(key, "i)^Construct"))
            }
        }
        toolName := GetEquippedToolName()
        return {rod: toolName != "" ? toolName : ROD, bait: this.Bait(), weather: GetCurrentWeather(),
            hotbar: GetHotbarRodDisplayText(), statuses: seen, before: includeCatch ? this.Announcement() : ""}
    }

    static Equipment(snap, cards := unset) {
        ReelResilience.Load()
        active := [], names := "", enchants := []
        for name in snap.statuses {
            for canonical in ReelResilience.tables["status"] {
                if StrReplace(name, " ", "") = StrReplace(canonical, " ", "") {
                    active.Push(canonical)
                    names .= (names = "" ? "" : ",") canonical
                    break
                }
            }
        }
        ; Match whole enchant names strictly before the equipped tool name.
        display := RegExReplace(snap.hotbar, "\s+", " ")
        pos := InStr(display, snap.rod)
        if pos > 1 {
            prefix := Trim(SubStr(display, 1, pos-1))
            if ReelResilience.tables["enchant"].Has(prefix) || prefix = "Scrapper" {
                enchants.Push(prefix)
                names .= (names = "" ? "" : ",") prefix
            }
        }
        opts := Map("weather",snap.weather,"status",active,"enchant",enchants)
        info := "rod=" snap.rod " | bait=" snap.bait " | weather=" snap.weather " | matched=" names
        if IsSet(cards) {
            for key in ["rod", "bait"] {
                if !IsNumber(cards.%key%)
                    continue
                opts[key "Points"] := cards.%key%
                info .= " | " key "HUD=" cards.%key%
            }
        }
        return {opts: opts, info: info}
    }

    static Describe(snap, announcement, cards := unset) {
        gear := this.Equipment(snap, cards?)
        opts := gear.opts, info := gear.info
        caught := announcement != snap.before ? ReelResilience.CatchInfo(announcement) : 0
        fish := caught ? caught.species : ""
        if !fish
            return info " | fish=? | R=unknown"
        info .= " | fish=" fish
        if caught.traits != ""
            info .= " | traits=" caught.traits
        if caught.kg != ""
            info .= " | kg=" caught.kg
        try {
            est := ReelResilience.Estimate(fish, snap.rod, snap.bait, opts)
            return info Format(" | partial points={:.2f} R={:.4f} mean_s={:.3f}", est.points, est.r, est.meanSeconds)
        } catch ValueError as err {
            return info " | R=unknown (" err.Message ")"
        }
    }

    static Finish(snap, attempt := 0) {
        global APPDATA_DIR
        if !snap || !IsReelDebugEnabled() || !IsReelDebugLogEnabled()
            return
        announcement := this.Announcement()
        ; The popup may lag behind the reel. Never borrow the next reel's popup.
        if attempt && IsReelGuiVisible()
            return
        if (announcement = snap.before || !ReelResilience.Species(announcement)) && attempt < 5 {
            SetTimer(ObjBindMethod(this, "Retry", snap, attempt+1), -150)
            return
        }
        msg := this.Describe(snap, announcement, this.CardStats(snap))
        FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " | " msg "`r`n", APPDATA_DIR "\resilience-debug.log", "UTF-8")
    }

    static Retry(snap, attempt) {
        try this.Finish(snap, attempt)
    }
}
