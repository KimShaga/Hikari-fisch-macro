; SPDX-License-Identifier: AGPL-3.0-only
; Offline estimates, in percentage points until the final division by 100.
; See settings/resilience.md for sources, assumptions and unsupported cases.
class ReelResilience {
    static Load() {
        static loaded := false
        if loaded
            return
        SplitPath(A_LineFile, , &dir)
        rows := FileRead(dir "\..\settings\resilience.tsv", "UTF-8")
        tables := Map()
        for kind in ["fish", "rod", "bait", "enchant", "status", "progress"] {
            tables[kind] := Map()
            tables[kind].CaseSense := "Off"
        }
        loop parse rows, "`n", "`r" {
            if A_Index = 1 || A_LoopField = ""
                continue
            cols := StrSplit(A_LoopField, "`t")
            if cols.Length != 4 || !tables.Has(cols[1]) || cols[2] = "" || tables[cols[1]].Has(cols[2])
                throw ValueError("Invalid resilience table row",, A_Index)
            raw := RTrim(cols[3], "%")
            tables[cols[1]][cols[2]] := IsNumber(raw) ? Number(raw) : raw
            if cols[1] = "fish"
                tables["progress"][cols[2]] := Number(RTrim(cols[4], "%"))
        }
        this.tables := tables
        loaded := true
    }

    static Clean(name) => StrReplace(Trim(name), "’", "'")

    ; Strip only known prefixes. An unknown new species might otherwise be
    ; mistaken for a registered fish whose name is a suffix.
    static FishName(raw) {
        this.Load()
        name := this.Clean(raw), traits := ""
        while name != "" {
            if this.tables["fish"].Has(name)
                return {species: name, traits: traits}
            if !RegExMatch(name, "i)^(Big|Giant|Shiny|Sparkling|Northstar|Cement|Counterfeit|Contraband|Obsidian|Greedy|Negative|Albino|Darkened|Translucent|Mythical|Abyssal|Frozen|Aurora|Hexed|Mosaic|Midas|Silver|Golden)\s+(.+)$", &rest)
                break
            traits .= (traits = "" ? "" : "+") rest[1]
            name := rest[2]
        }
        return 0
    }

    static CatchInfo(announcement) {
        if !RegExMatch(Trim(announcement), "i)^You just caught\s+(?:an? |the )?(.+?)(?:\s+at\s+(\d+(?:,\d{3})*(?:\.\d+)?)\s*kg\b|!(?:\s|\z)|\z)", &m)
            return 0
        info := this.FishName(m[1])
        if info
            info.kg := StrReplace(m[2], ",", "")
        return info
    }

    static Species(announcement) {
        info := this.CatchInfo(announcement)
        return info ? info.species : ""
    }

    static Points(kind, name, stacks) {
        name := this.Clean(name)
        if !this.tables[kind].Has(name)
            throw ValueError("Unknown " kind,, name)
        amount := this.tables[kind][name]
        if IsNumber(amount)
            return amount
        if amount = "1.1×"
            return 1.1
        ; Variable effects require their actual value, never an assumed midpoint.
        if !RegExMatch(amount, "^\+?([\d.]+)[%×]?\s*[-–]\s*\+?([\d.]+)×?$", &m)
            throw ValueError("Unsupported " kind,, name)
        n := stacks.Get(name, "")
        if !IsNumber(n) || n < Min(m[1], m[2]) || n > Max(m[1], m[2])
            throw ValueError("Missing or invalid active value",, name)
        return Number(n)
    }

    ; opts contains only *confirmed* effects. When called from the HUD the
    ; result is a partial estimate, never an authoritative value for control.
    static Estimate(fish, rod, bait, opts := unset) {
        this.Load()
        if !IsSet(opts)
            opts := Map()
        stacks := opts.Get("values", Map())
        base := this.Points("fish", fish, stacks)
        if opts.Get("greedyTriggered", false)
            base *= 0.5
        gear := opts.Has("rodPoints") ? opts["rodPoints"] : this.Points("rod", rod, stacks)
        ; An empty label is an unknown bait. "None" explicitly means no bait.
        bonus := opts.Has("baitPoints") ? opts["baitPoints"] : (bait = "None" ? 0 : this.Points("bait", bait, stacks))
        if !IsNumber(gear) || !IsNumber(bonus)
            throw ValueError("Invalid equipment stat")
        if rod = "Resourceful Rod"
            bonus *= 2
        if rod = "Leprechaun Line"
            bonus *= 0.1
        if rod = "Halibut Harpoon" && opts.Get("limitedMastery", false)
            bonus *= 1.15
        if opts.Get("glove", false)
            bonus *= 1.1
        extra := opts.Get("weather", "") = "Stormy" ? -15 : 0
        mult := opts.Get("soulScourgeZone", false) ? 1/3 : 1
        for kind in ["enchant", "status"] {
            applied := Map()
            applied.CaseSense := "Off"
            for name in opts.Get(kind, []) {
                if applied.Has(name)
                    continue
                applied[name] := true
                if kind = "enchant" && name = "Scrapper" {
                    bonus *= 1.25
                    continue
                }
                value := this.Points(kind, name, stacks)
                if kind = "status" && (name = "Fruity Blessing" || name = "Suppression")
                    mult *= value
                else
                    extra += value
            }
        }
        points := (base + gear + bonus + extra) * mult
        r := Max(0.2, points / 100)
        return {points: points, r: r, meanSeconds: 2.15 * r, fishBase: base, rod: gear, bait: bonus, extra: extra, multiplier: mult}
    }
}
