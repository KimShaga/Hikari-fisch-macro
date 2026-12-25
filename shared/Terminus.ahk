; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#Include Resilience.ahk

; One sequence per explicit start. The same ScreenGui can serve all 25 fish.
; The table lives in settings/resilience.tsv, only the encounter order belongs here.
class TerminusRun {
    ; https://fischipedia.org/wiki/Terminus
    static order := [
        "Frostwyrm", "Livyatan", "Scylla", "Plesiosaur",
        "Colossal Ethereal Dragon", "Ancient Goldwraith", "Bloop Fish", "Wyvern",
        "Ancestral Pliosaur", "Elder Mossjaw", "Awakened Omnithal", "Profane Leviathan",
        "Colossus Reef Titan", "Ancient Kraken", "Skeletal Leviathan", "Ancestral Abaia",
        "Veiled Charybdis", "Photic Terrosunder", "Tidecrasher Archon", "Helios Sunray",
        "Kerauno Wyrm", "Legionnaire Lamprey", "Styx Angler", "Skolopendra",
        "Olympian Devil"]
    static gapLimit := 8000
    static resetMs := 12
    static full := 99.7

    seen := false
    lastProgress := ""
    lastProgressAt := -1
    gapAt := -1
    resetAt := -1
    clearAt := -1
    source := "estimate"
    points := ""
    fishBase := ""
    estimate := ""
    missing := ""

    __New(start := 1) {
        if !IsInteger(start) || start < 1 || start > TerminusRun.order.Length
            throw ValueError("Invalid Terminus start",, start)
        this.start := this.stage := start
        this.cleared := start - 1
        ReelResilience.Load()
        this.Equipment("", "", Map())
    }

    static Choices() {
        items := []
        for i, name in this.order
            items.Push(Format("{:02}. {}", i, name))
        return items
    }

    Species() => TerminusRun.order[this.stage]
    Final() => this.stage = TerminusRun.order.Length
    Waiting() => !this.seen || this.clearAt >= 0 || this.gapAt >= 0 || this.resetAt >= 0

    ; Unknown items and variable effects have no invented values. Still use
    ; the known contributions, including the current species' base.
    Equipment(rod, bait, opts) {
        this.rod := rod
        this.bait := bait
        this.opts := opts.Clone()
        this.missing := ""
        for key, item in Map("rod", rod, "bait", bait) {
            if this.opts.Has(key "Points") || (key = "bait" && item = "None")
                continue
            try ReelResilience.Points(key, item, Map())
            catch ValueError {
                this.opts[key "Points"] := 0
                this.missing .= (key = "rod" ? " 낚싯대" : " 미끼")
            }
        }
        for kind in ["enchant", "status"] {
            known := []
            for name in opts.Get(kind, []) {
                try {
                    ReelResilience.Points(kind, name, opts.Get("values", Map()))
                } catch ValueError {
                    if kind != "enchant" || name != "Scrapper" {
                        this.missing .= " " name
                        continue
                    }
                }
                known.Push(name)
            }
            this.opts[kind] := known
        }
        this.Recalculate()
    }

    Recalculate() {
        e := ReelResilience.Estimate(this.Species(), this.rod, this.bait, this.opts)
        this.fishBase := e.fishBase
        this.points := this.estimate := e.points
        this.source := "estimate"
    }

    ; A delayed record from a prior stage is never evidence about this one.
    Select(live) {
        if live && live.matches >= 2 && live.species = this.Species() && IsNumber(live.points) {
            this.points := live.points
            this.source := "memory"
        } else {
            this.points := this.estimate
            this.source := "estimate"
        }
        return this.points
    }

    ; Called even while the bar is hidden. Poll a completed reel until it
    ; starts over, without recasting or requiring a new ScreenGui address.
    Step(now, playable, progress) {
        valid := IsNumber(progress) && progress >= 0 && progress <= 100
        if !this.seen {
            if !playable
                return "wait"
            this.seen := true
        }
        if valid && progress >= TerminusRun.full && this.clearAt < 0 {
            this.clearAt := now
            this.resetAt := -1
        }
        if !playable {
            this.resetAt := -1
            if this.gapAt < 0
                this.gapAt := now
            if this.Final() && this.clearAt >= 0 && now - this.gapAt >= 350
                return "finish"
            if now - this.gapAt >= TerminusRun.gapLimit
                return "timeout"
            return "wait"
        }
        resumed := this.gapAt >= 0
        this.gapAt := -1

        ; A near-complete bar can vanish between two polls. Require a sharp
        ; restart, not a slow decline or GUI replacement alone. Debounce an
        ; isolated bad width without letting it overwrite the last good value.
        missed := this.lastProgress != "" && this.lastProgress >= 92
            && now - this.lastProgressAt <= TerminusRun.gapLimit
        restart := valid && (this.clearAt >= 0 ? progress <= 65 : (missed && progress <= 40))
        if restart {
            if this.resetAt < 0
                this.resetAt := now
            if now - this.resetAt < TerminusRun.resetMs
                return "wait"
            if this.Final()
                return this.clearAt >= 0 ? "finish" : "timeout"
            this.cleared := this.stage
            this.stage += 1
            this.clearAt := this.resetAt := -1
            this.lastProgress := progress
            this.lastProgressAt := now
            this.Recalculate()
            return "next"
        }
        this.resetAt := -1
        if this.clearAt >= 0 {
            if now - this.clearAt >= TerminusRun.gapLimit
                return "timeout"
            return "wait"
        }
        if valid {
            this.lastProgress := progress
            this.lastProgressAt := now
        }
        return resumed ? "resume" : "fish"
    }

    static Outcome(message) {
        ; Only completed result banners. Ignore "[Interact to start ...]".
        if !RegExMatch(message, "i)(?:Terminus\s+Challenge|터미너스\s*(?:시련|도전))\s*(Failed|Completed?|Cleared|Success(?:ful)?|실패|완료|성공)(?=[\s.!(:]|$)", &m)
            return ""
        return m[1] = "Failed" || m[1] = "실패" ? "failed" : "finish"
    }

    Label() => Format("{}/{} · {}", this.stage, TerminusRun.order.Length, this.Species())

    Detail() {
        source := this.source = "memory" ? "실측" : this.missing != "" ? "부분 추정" : "추정"
        return Format("Resilience {:.2f} ({} · 기본 {:+.0f})  /  R {:.3f}",
            this.points, source, this.fishBase, Max(0.2, this.points/100))
    }

    Status() {
        if !this.seen
            return "시련을 시작하세요. 첫 릴을 기다리는 중입니다."
        if this.clearAt >= 0
            return this.Final() ? "마지막 단계 결과 대기" : "다음 어종 대기 · " TerminusRun.order[this.stage+1]
        if this.gapAt >= 0 || this.resetAt >= 0
            return "릴 전환 확인 중"
        return this.Label() (this.Final() ? " · 마지막 단계" : "  →  " TerminusRun.order[this.stage+1])
    }
}
