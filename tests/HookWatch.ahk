; SPDX-License-Identifier: AGPL-3.0-only
; Passive, single-catch comparison. No mode casts or sends game input.
; --now: one snapshot. --watch: keep the rod equipped, cast once manually.
; --models: watch through the catch effect. --check-models: one model sample.
; --test: exercise the filters offline without initializing the application.
#Requires AutoHotkey v2.0
#Include HookModels.ahk
#Include HookMatchTest.ahk
if A_Args.Length = 1 && A_Args[1] = "--test" {
    HookWatchTest()
    ExitApp()
}
global watchFn := HookWatchRun
#Include ProbeReel.ahk

HookWatchTest() {
    ReelResilience.Load()
    checks := [["You just caught a Cement Bluefin Tuna at 165.3kg! (2.73%)", true, "species=Bluefin Tuna traits=Cement kg=165.3"],
        ["You just caught a Hexed Pike at 2.5kg! (0.04%)", true, "species=Pike traits=Hexed kg=2.5"],
        ["You just caught a Big Northstar Sea Bass at 6.4kg! (3.22%)", true, "species=Sea Bass traits=Big+Northstar kg=6.4"],
        ["Fish: Boots (1.5kg)", false, "species=Boots kg=1.5"],
        ["Counterfeit Mullet 1.5Kg", false, "species=Mullet traits=Counterfeit kg=1.5"],
        ["You just caught a Counterfeit Mullet at 1.5kg!", true, "species=Mullet traits=Counterfeit kg=1.5"],
        ["Sea Bass", false, "species=Sea Bass"],
        ["old message about Sea Bass", false, ""],
        ["You just caught a species not in the table at 1kg!", true, ""],
        ["Fish: Sea Bass", true, ""],
        ["You just caught a Big Sea Bass!", true, "species=Sea Bass traits=Big"],
        ["You just caught a NewPrefix Sea Bass at 6.4kg!", true, "unconfirmed_suffix=Sea Bass kg=6.4"],
        ["You just caught a Sea Bass at 2kg! (5%)", true, "species=Sea Bass kg=2"]]
    for item in checks {
        if HookWatch.Identify(item[1], item[2]) != item[3] {
            ProbeLog("filter check failed=" A_Index)
            ExitApp(1)
        }
    }
    test := HookWatch()
    test.Record("rod", "string", "unrecognized value")
    test.Record("rod", "reference", "unknown relationship")
    test.Record("rod", "name", "unrecognized text")
    if test.seen.Count
        ExitApp(1)
    HookCompareTest()
    HookMatchTest()
    HookWriteTest()
    ProbeLog("Hook identity checks passed")
}

HookCompareTest() {
    ; Replay two consecutive models with the same label. A single missed
    ; sample must not count as a disappearance, even after the notice.
    output := []
    sink := {Log: (self, message) => output.Push(message)}
    models := HookModels()
    models.height := Map()
    desc := "active parent=0 kind=Model role=_ species=Flounder"
    water := Map(6, desc), jump := Map(9, desc)
    models.Compare(sink, water, 42)
    models.Compare(sink, Map(), 150)
    models.Compare(sink, water, 250)
    models.Compare(sink, jump, 845)
    models.Compare(sink, jump, 940)
    models.Compare(sink, Map(), 6835)
    models.Compare(sink, Map(), 6915)
    if output.Length != 4 || output[1] != "appear id=6 " desc || output[2] != "appear id=9 " desc
        || output[3] != "absent id=6 first_missing_ms=845" || output[4] != "absent id=9 first_missing_ms=6835" {
        ProbeLog("model comparison failed")
        ExitApp(1)
    }
    ProbeLog("Hook model comparison passed")
}

HookWriteTest() {
    w := HookWatch()
    w.start := ReelClockMs()
    w.path := A_Temp "\hook-write-test-" A_TickCount "-" Random(10000,99999) ".tmp"
    ; Numeric mode 1 creates a file with exclusive access.
    if FileExist(w.path)
        ExitApp(1)
    lock := FileOpen(w.path, 1, "UTF-8-RAW")
    try {
        w.Log("before")
        buffered := w.pending
        lock.Close()
        w.Log("after")
        result := FileRead(w.path, "UTF-8")
        passed := InStr(buffered, " idle before") && w.pending = ""
            && RegExMatch(result, "^\d+ idle before\n\d+ idle after\n\z")
    } finally {
        lock.Close()
        FileDelete(w.path)
    }
    ProbeLog("Hook log retry " (passed ? "passed" : "failed"))
    if !passed
        ExitApp(1)
}

HookWatchRun() {
    if A_Args.Length != 1 || !RegExMatch(A_Args[1], "^--(?:watch|now|models|check-models)\z")
        throw Error("Expected one observation mode")
    ReelResilience.Load()
    observer := HookWatch()
    try observer.Run(A_Args[1] = "--watch" || A_Args[1] = "--models", InStr(A_Args[1],"models"))
    finally observer.Flush(true)
}

class HookWatch {
    static properties := "i)^(?:(?:current|active|target|hooked|caught|total|true|final|base|effective|reel|rod|fish){0,2}(?:fish|fishname|name|species|type|rarity|weight|kg|mass|mutation|mutations|variant|size|resilience|difficulty|resistance|progressspeed|speed|strength|passiveblock|progress|control)|state|bite|casted|power|lure|time|reeling|bobber|line|hook|catch|fishinfo|fishdata|fishing|values|info|target|model|weightlabel|namelabel|label|value|shiny|sparkling)\z"
    static panels := "i)^(?:fishinfo|fishdata|fishname|currentfish|hookedfish|fishing|fishingui|fishpopup|fishingstats|catchinfo|catchui|bobber|shakeui|hook|bite)\z"
    start := 0
    known := Map()
    seen := Map()
    result := ""
    lastState := ""
    lastPct := ""
    high := 0
    samples := 0
    phase := "idle"
    hook := -1
    images := Map()
    pending := ""

    Log(msg) {
        line := Round(ReelClockMs()-this.start) " " this.phase " " msg
        if !this.HasOwnProp("path")
            return ProbeLog(line)
        this.pending .= line Chr(10)
        this.Flush()
    }

    ; Preserve sample times on a transient write error. Retry on the next
    ; event without sleeping in the observation loop.
    Flush(final := false) {
        if this.pending = ""
            return
        loop (final ? 5 : 1) {
            if A_Index > 1
                Sleep(20)
            try {
                FileAppend(this.pending, this.path, "UTF-8-RAW")
                this.pending := ""
                return
            } catch OSError {
                continue
            }
        }
        if final {
            ProbeLog("file_write_failed remaining_records_on_stdout")
            ProbeLog(RTrim(this.pending, Chr(10)))
        }
    }

    ; Only return names validated against the offline fish table. Keep
    ; known size/variant prefixes separate. Never log arbitrary strings.
    static Identify(raw, notice := false) {
        text := ReelResilience.Clean(Trim(raw))
        kg := ""
        if notice {
            info := ReelResilience.CatchInfo(text)
            if info
                kg := info.kg
            else if RegExMatch(text, "i)^You just caught\s+(?:an? |the )?(.+?)\s+at\s+(\d+(?:,\d{3})*(?:\.\d+)?)\s*kg\b", &m) {
                ; Only retain a possible suffix for manual comparison.
                ; Never use a partial name to populate the Resilience model.
                text := m[1]
                while (space := InStr(text," ")) {
                    text := SubStr(text,space+1)
                    if ReelResilience.tables["fish"].Has(text)
                        return "unconfirmed_suffix=" text " kg=" StrReplace(m[2], ",", "")
                }
                return ""
            }
        } else {
            text := RegExReplace(text, "i)^(?:Fish|Species|Fish name):\s*", "")
            if RegExMatch(text, "i)^(.+?)\s+[\[(]?([\d,]+(?:\.\d+)?)\s*kg[\])]?\z", &m)
                text := m[1], kg := StrReplace(m[2], ",", "")
            info := ReelResilience.FishName(text)
        }
        if !info
            return ""
        return "species=" info.species (info.traits != "" ? " traits=" info.traits : "") (IsNumber(kg) ? " kg=" kg : "")
    }

    Record(scope, source, raw, key := "") {
        if !raw || StrLen(raw) > 160
            return
        info := HookWatch.Identify(raw)
        if info = "" && source != "name" {
            if RegExMatch(raw, "i)^(?:Weight:\s*)?([0-9,.]+)\s*kg\z", &m)
                info := "kg=" StrReplace(m[1], ",", "")
            else if RegExMatch(raw, "i)^(Common|Uncommon|Unusual|Rare|Legendary|Mythical|Exotic|Secret|Limited|Relic|Trash|Special|Extinct|Cement|Counterfeit|Contraband|Big|Giant|Shiny|Sparkling|Northstar|Obsidian|Greedy|Negative|Albino|Darkened|Translucent|Abyssal|Frozen|Aurora|Hexed|Mosaic|Midas|Silver|Golden)\z")
                info := "tag=" raw
            else if RegExMatch(raw, "i)^([+-]?\d+(?:\.\d+)?)%\s*(True Progress Speed|Progress Speed|Resilience)?\z", &m)
                info := "pct=" m[1]
            else if raw = "So heavy..."
                info := "display=heavy"
        }
        if info = ""
            return
        label := scope "/" source "/" (RegExMatch(key, HookWatch.properties) ? key : "other") " " info
        this.seen[label] := this.seen.Get(label, 0) + 1
    }

    ; Read only the typed values already supported by the project. Discard
    ; references, paths and unclassified strings before the logging boundary.
    static Numeric(node, kind) {
        raw := ReadHuntDumpValue(node, kind)
        if !RegExMatch(raw, " value=(true|false|-?\d+(?:\.\d+)?)\z", &m)
            return ""
        if m[1] = "true" || m[1] = "false"
            return m[1] = "true" ? 1 : 0
        return Abs(Number(m[1])) <= 1000000 ? Number(m[1]) : ""
    }

    Inspect(scope, root) {
        if !root
            return
        queue := [root], i := 1, counts := Map(), strings := 0, labels := 0, refs := 0
        while i <= queue.Length && queue.Length <= 768 {
            obj := queue[i++]
            kind := ReadClassName(obj)
            name := ReadInstanceName(obj)
            if RegExMatch(kind, "i)script|remote|event|function|player|accessory|humanoid")
                || RegExMatch(name, "i)chat|inventory|backpack|trade|friend|purchase|leaderboard|account|session|token|^owner$")
                continue
            key := StrLower(RegExReplace(name, "[ _-]", ""))
            tagged := RegExMatch(key, HookWatch.properties)
            this.Record(scope, "name", name)
            if tagged || RegExMatch(kind, "^(?:Model|StringValue|ObjectValue|NumberValue|BoolValue|IntValue|TextLabel|TextButton|BillboardGui|ImageLabel|ViewportFrame|MeshPart|Part|Beam|Attachment)$") {
                what := (tagged ? key : "_") "." kind
                counts[what] := counts.Get(what, 0)+1
            }
            if kind = "TextLabel" || kind = "TextButton" {
                labels++
                this.Record(scope, ReadGuiObjectVisible(obj) ? "text" : "hidden", Trim(StripGuiMarkup(ReadGuiText(obj))), key)
            } else if kind = "StringValue" && (tagged || scope = "rod" || scope = "reel") {
                strings++
                this.Record(scope, "string", ReadWorldStringValue(obj), key)
            } else if kind = "ObjectValue" && (tagged || scope = "rod" || scope = "reel") {
                refs++
                if RegExMatch(ReadHuntDumpValue(obj, kind), " target=(.+)\z", &m)
                    this.Record(scope, "reference", m[1], key)
            } else if tagged && RegExMatch(kind, "^(?:Number|Int|Bool)Value$") {
                val := HookWatch.Numeric(obj, kind)
                if val != ""
                    this.seen[scope "/value/" key "=" val] := 1
            } else if kind = "ImageLabel" && scope = "reel" {
                ; A changed sprite is a clue only. Do not export asset IDs.
                sprite := ReadGuiImage(obj)
                if sprite != "" {
                    if !this.images.Has(sprite)
                        this.images[sprite] := this.images.Count+1
                    this.seen["reel/image/" (tagged ? key : "_") "=sprite" this.images[sprite]] := 1
                }
            }
            for child in ReadChildren(obj)
                queue.Push(child)
        }
        summary := scope " nodes=" (i-1) " labels=" labels " strings=" strings " refs=" refs " limited=" (i <= queue.Length)
        for k,v in counts
            summary .= " " k "=" v
        this.seen[summary] := 1
    }

    Snapshot() {
        this.seen := Map()
        this.Inspect("rod", this.tool)
        ; A bobber may be parented outside the rod. Only accept exact
        ; ownership by local character name, never other world objects.
        active := GetActiveFolder()
        if active {
            own := ReadInstanceName(this.char)
            if own != "" {
                for pattern in ["bobber_" own, own "_bobber"] {
                    if bobber := FindChildByNameCI(active, pattern)
                        this.Inspect("local_bobber", bobber)
                }
            }
        }
        reel := GetReelGui()
        if reel && IsReelGuiVisible(reel)
            this.Inspect("reel", reel)
        gui := FindPlayerGui()
        hud := FindChildByNameCI(gui, "hud")
        safe := hud ? FindChildByNameCI(hud, "safezone") : 0
        for scope, root in Map("character",this.char,"gui",gui,"hud",hud,"safe",safe,"local",GetLocalPlayer()) {
            if !root
                continue
            for node in ReadChildren(root) {
                name := StrLower(ReadInstanceName(node))
                if RegExMatch(name, HookWatch.panels)
                    this.Inspect(scope "/" name, node)
            }
        }
        for label,count in this.seen
            if this.known.Get(label,0) != count
                this.Log("+ " label " x" count)
        for label in this.known
            if !this.seen.Has(label)
                this.Log("- " label)
        this.known := this.seen
        this.Log("checked=" this.seen.Count " progress=" this.lastPct)
    }

    PollNotice() {
        msg := ReelObservation.Announcement()
        if this.hook < 0 {
            this.previous := msg
            return
        }
        if msg = "" || msg = this.previous || msg = this.result
            return
        if !RegExMatch(msg, "i)^You just caught ")
            return
        parsed := HookWatch.Identify(msg, true)
        this.Log("notice progress=" this.lastPct " " (parsed != "" ? parsed : "unclassified"))
        this.result := msg
    }

    Run(watch, models := false) {
        this.start := ReelClockMs()
        if watch {
            this.path := A_Temp "\hook-watch-" FormatTime(, "yyyyMMdd-HHmmss") ".log"
            ProbeLog("file=" RegExReplace(this.path, "^.*\\"))
        }
        this.char := GetCharacterModel()
        this.tool := FindChildByClass(this.char, "Tool")
        if !this.tool || !ReelResilience.tables["rod"].Has(ReadInstanceName(this.tool)) || !IsRodEquipped()
            return this.Log("stop=no_known_rod")
        values := FindChildByNameCI(this.tool, "values")
        state := values ? FindChildByNameCI(values, "state") : 0
        snap := ReelObservation.Capture()
        this.previous := snap.before
        if !watch && this.previous != "" {
            cached := HookWatch.Identify(this.previous, true)
            this.Log("prior_popup_only " (cached != "" ? cached : "unclassified"))
        }
        if !ReelResilience.tables["bait"].Has(snap.bait)
            snap.bait := "unknown"
        if !RegExMatch(snap.weather, "i)^(?:Clear|Windy|Foggy|Rainy|Rain|Stormy|None)\z")
            snap.weather := "unknown"
        cards := ReelObservation.CardStats(snap)
        this.phase := "setup"
        this.Log(ReelObservation.Describe(snap, "", cards))
        this.phase := "idle"
        nextScan := nextNotice := nextSample := nextModel := 0, lost := 0
        if models
            observer := HookModels()
        while ReelClockMs()-this.start < 480000 {
            now := ReelClockMs()-this.start
            if ReadParent(this.tool) != this.char
                return this.Log("stop=rod_changed")
            ctx := GetReelBarContext()
            c := ctx && HasActiveFishingContext(ctx) ? ReadReelCenters(ctx) : 0
            if c {
                if lost
                    this.phase := this.high >= 99.7 ? "finishing" : "reeling"
                lost := 0
                pct := GetFishingCompletionPercent()
                if IsNumber(pct)
                    this.lastPct := Round(pct,3), this.high := Max(this.high,pct)
                if this.hook < 0 {
                    this.hook := now, this.phase := "reeling"
                    this.Log("first_frame width=" Round(c.width,5))
                    nextScan := nextNotice := nextSample := nextModel := 0
                }
                if this.high >= 99.7 && this.phase != "finishing"
                    this.phase := "finishing", nextScan := nextNotice := 0
                if now >= nextSample {
                    this.samples++
                    this.Log(Format("frame fish={:.7f} bar={:.7f} width={:.6f} pct={}",c.fish,c.bar,c.width,this.lastPct))
                    nextSample := now+80
                }
            } else if this.hook >= 0 {
                if !lost
                    lost := now, this.phase := "closing", nextNotice := nextModel := 0
                if now-lost >= 300
                    break
            }
            this.stateRead := false
            if state && ReadClassName(state) = "IntValue" {
                n := HookWatch.Numeric(state, "IntValue")
                this.stateRead := n != ""
                if n != "" && this.lastState != n {
                    if this.hook < 0 && this.lastState != ""
                        this.phase := "prehook"
                    this.lastState := n
                    this.Log("state=" n " progress=" this.lastPct)
                    nextScan := nextModel := nextNotice := 0
                }
            }
            if now >= nextNotice {
                this.PollNotice()
                nextNotice := now+(this.lastPct != "" && this.lastPct > 88 ? 30 : 100)
            }
            if models && now >= nextModel {
                observer.Sample(this)
                nextModel := now + (this.phase = "idle" ? 250 : this.high >= 88 ? 50 : 100)
            }
            if now >= nextScan {
                this.Snapshot()
                nextScan := now + (this.hook < 0 ? 3000 : 1000)
            }
            if !watch
                return
            if this.hook < 0 && now > 360000
                return this.Log("stop=idle_timeout")
            Sleep(15)
        }
        if !lost
            return this.Log("stop=observation_timeout")
        this.phase := "after"
        nextModel := 0
        this.Log("reel_hidden first_missing_ms=" Round(lost))
        this.lastPct := ""
        for delay in [350, 1600, 5000, 10000] {
            while ReelClockMs()-this.start-lost < delay {
                if IsReelGuiVisible()
                    return this.Log("stop=next_reel")
                this.PollNotice()
                if models && ReelClockMs() >= nextModel {
                    nextModel := ReelClockMs()+60
                    observer.Sample(this)
                }
                Sleep(models ? 30 : 80)
            }
            if ReadParent(this.tool) = this.char
                this.Snapshot()
        }
        this.Log("end samples=" this.samples " peak=" Round(this.high,3) " elapsed=" Round(lost-this.hook))
        if this.result != ""
            this.Log(ReelObservation.Describe(snap, this.result, cards))
    }
}
