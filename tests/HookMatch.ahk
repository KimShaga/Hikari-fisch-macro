; SPDX-License-Identifier: AGPL-3.0-only
; One cast, no game access. A match is a hypothesis for the observer log,
; never a proof of ownership or an input to the reel controller.
class HookMatch {
    ; Provisional diagnostic limits, not measured properties of Fisch.
    static enterRadius := 3, guardRadius := 6
    static onsetMs := 300, maxGapMs := 350, minSamples := 3
    before := Map()
    gaps := Map()
    anchorId := 0
    started := false
    closed := false
    candidate := 0
    species := ""
    count := 0
    missing := 0
    current := 0
    atClose := 0
    status := "waiting"

    static Valid(p) {
        if !(p is Map)
            return false
        for axis in ["x","y","z"] {
            if !p.Has(axis) || !IsNumber(p[axis]) || !(Abs(p[axis]) < 1e6)
                return false
        }
        return p["x"] || p["y"] || p["z"]
    }

    static Gap(anchor, pos) {
        dx := pos["x"]-anchor["x"], dz := pos["z"]-anchor["z"], dy := pos["y"]-anchor["y"]
        return {xz: Sqrt(dx*dx+dz*dz), dy: dy, d: Sqrt(dx*dx+dz*dz+dy*dy)}
    }

    Hold(reason) {
        this.status := reason
        this.current := this.count := 0
        return 0
    }

    Stop(reason) {
        this.closed := true
        return this.Hold(reason)
    }

    ; rows contains only local ordinals and transient data for direct active
    ; models. The notice text is deliberately not part of this decision.
    Step(ms, state, reel, finished, bobber, rows, complete := true) {
        this.gaps.Clear()
        if this.closed
            return 0
        if finished || state = 9 || (this.started && (state = 2 || state = 3)) {
            if this.current && ms >= this.lastMs && ms-this.lastMs <= HookMatch.maxGapMs
                this.atClose := this.current
            return this.Stop("finished")
        }
        anchored := bobber && HookMatch.Valid(bobber.pos)
        if !this.started && !reel && (state = 3 || state = 4 || state = 5) {
            for id in rows
                this.before[id] := true
            this.anchorId := complete && anchored && state = 5 ? bobber.id : 0
            this.lastMs := ms
            return this.Hold(this.anchorId ? "baseline" : "waiting")
        }
        if state != 7 && state != 8
            return this.started ? this.Stop("state_lost") : this.Hold("waiting")
        if !this.anchorId
            return this.Stop("no_baseline")
        if !complete || !anchored || bobber.id != this.anchorId
            return this.Stop(!complete ? "incomplete" : "bobber_lost")
        if ms < this.lastMs || ms-this.lastMs > HookMatch.maxGapMs
            return this.Stop("sample_gap")
        this.lastMs := ms
        if !this.started
            this.started := true, this.onset := ms
        age := ms-this.onset
        near := 0, unknown := false, conflict := false
        for id, row in rows {
            if this.before.Has(id)
                continue
            if !HookMatch.Valid(row.pos) {
                unknown := true
                continue
            }
            gap := HookMatch.Gap(bobber.pos, row.pos)
            this.gaps[id] := gap
            if gap.d > HookMatch.guardRadius
                continue
            if near || (this.candidate && id != this.candidate)
                conflict := true
            near := id
        }
        if conflict
            return this.Stop("overlap")
        if this.candidate && !rows.Has(this.candidate) {
            if ++this.missing >= 2
                return this.Stop("model_lost")
            return this.Hold("missing")
        }
        this.missing := 0
        if unknown
            return this.Hold("position_unknown")
        if !this.candidate && age > HookMatch.onsetMs
            return this.Stop("late")
        if !near || this.gaps[near].d > HookMatch.enterRadius
            return this.Hold(near ? "too_far" : "no_nearby_model")
        row := rows[near]
        if !row.shaped || row.species = ""
            return this.Hold("shape_or_species_unknown")
        if !this.candidate {
            this.candidate := near
            this.species := row.species
        } else if row.species != this.species
            return this.Stop("identity_changed")
        ; Do not count duplicate reads in the same observation interval.
        if !this.count || ms-this.lastCount >= 40
            this.count++, this.lastCount := ms
        if this.count < HookMatch.minSamples || age < HookMatch.onsetMs || !reel {
            this.status := "checking"
            this.current := 0
            return 0
        }
        this.status := "estimate"
        return this.current := near
    }
}
