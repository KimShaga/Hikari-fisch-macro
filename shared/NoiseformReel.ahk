; SPDX-License-Identifier: AGPL-3.0-only
; Only latency observations survive a cast, never a symbol or screen object.
class NoiseformTiming {
    ; Observed 2026-12-24: about 2.12 s from zone appearance to Laser.
    ; Start a frame early until the first complete local observation.
    static initialMs := 2100
    static beamMs := 150

    __New() {
        this.samples := []
        this.delay := NoiseformTiming.initialMs
    }

    Observe(ms) {
        ; Exclude pre-existing effects, very late joins and a later wave.
        if ms < 300 || ms > 3300
            return false
        this.samples.Push(ms)
        if this.samples.Length > 5
            this.samples.RemoveAt(1)
        sorted := []
        for value in this.samples {
            i := 1
            while i <= sorted.Length && sorted[i] < value
                i++
            sorted.InsertAt(i,value)
        }
        n := sorted.Length
        this.delay := (sorted[(n+1)//2] + sorted[(n+2)//2])/2
        return true
    }
}

class NoiseformGuide {
    __New(timing := 0, report := 0) {
        this.timing := timing ? timing : NoiseformTiming()
        this.report := report
        this.wave := 0
        this.Reset()
    }

    Reset() {
        if this.wave
            this.Finish("reset",this.lastAt)
        this.lastAt := -1
        this.armed := this.laserWasOn := false
        this.pending := this.trailing := ""
        this.pendingUntil := -1
        this.mode := "fish"
        this.previous := 0
        this.active := this.changed := this.zone := this.covered := this.both := this.joint := false
        this.rest := this.lo := this.hi := this.waitMs := this.travelMs := 0
    }

    Label() {
        switch this.mode {
            case "hint": return "구역 대기"
            case "search": return "문양 확인 중"
            case "wait": return Format("물고기 추적 · 이동까지 {:.1f}초", this.waitMs/1000)
            case "zone": return this.covered ? "정답 구역 유지" : "정답 구역 이동"
            case "both": return this.both ? "물고기·구역 동시 유지" : "물고기·구역 동시 조준"
            case "laser": return this.covered ? "레이저 · 구역 안" : "레이저 · 구역 밖"
            case "return": return "물고기 복귀"
            case "full_width": return "전체 폭"
            default: return this.timing.samples.Length
                ? Format("물고기 추적 · 레이저 실측 {:.2f}초", this.timing.delay/1000)
                : "물고기 추적 · 레이저 측정 대기"
        }
    }

    Begin(now, fresh) {
        hint := now <= this.pendingUntil ? this.pending : ""
        this.pending := ""
        this.wave := {start:now, ids:Map(), key:hint, zone:0, fresh:fresh,
            estimate:this.timing.delay, sampleCount:this.timing.samples.Length,
            flash:0, flashMs:[-1,-1,-1], matchMs:-1, departMs:-1, arriveMs:-1,
            laserMs:-1, onLaser:-1, fishOnLaser:-1, learned:false, committed:false,
            travelMs:-1, retargets:0, lastMatch:-1}
        this.armed := false
    }

    Finish(reason, now) {
        w := this.wave
        this.wave := 0
        this.pending := ""
        if !w
            return
        w.duration := Max(0,now-w.start)
        w.nextMs := this.timing.delay
        w.reason := reason
        if this.report
            try this.report.Call(w)
    }

    static Summary(w) {
        status := w.learned ? "ok" : w.laserMs < 0 ? "no_laser"
            : !w.fresh ? "partial" : w.onLaser < 0 ? "unmatched" : "out_of_range"
        line := Format("end={} durationMs={} estimateMs={} flash={} matchMs={} departMs={} travelMs={} arriveMs={} laserMs={} onLaser={} fishOnLaser={} learned={} retargets={}",
            w.reason, Round(w.duration), Round(w.estimate), w.flash, Round(w.matchMs),
            Round(w.departMs), Round(w.travelMs), Round(w.arriveMs), Round(w.laserMs),
            w.onLaser, w.fishOnLaser, w.learned ? 1 : 0, w.retargets)
            . Format(" samples={} nextMs={} flash1Ms={} flash2Ms={} flash3Ms={}", w.sampleCount,
                Round(w.nextMs), Round(w.flashMs[1]), Round(w.flashMs[2]), Round(w.flashMs[3]))
        if w.committed
            line .= Format(" departDx={:+.4f} departV={:+.4f}",w.departDx,w.departV)
        if w.onLaser >= 0
            line .= Format(" laserDx={:+.4f} barW={:.4f}",w.laserDx,w.barW)
        return line " timing=" status
    }

    Match(frame, now) {
        w := this.wave
        ids := Map(), shared := false
        for z in frame.zones {
            ids[z.id] := true
            if w && w.ids.Has(z.id)
                shared := true
        }
        ; A replacement set without an empty frame cannot inherit a symbol.
        if w && !shared
            this.Finish("replaced",now)
        if !this.wave
            this.Begin(now,this.armed)
        w := this.wave, w.ids := ids
        w.flash := Max(w.flash, frame.flash)
        if frame.flash && w.flashMs[frame.flash] < 0
            w.flashMs[frame.flash] := now-w.start
        if frame.conflict
            w.key := ""
        else if frame.key != "" && frame.key != this.trailing
            w.key := frame.key
        ; A warning can blink off between its three pulses. Retain the
        ; symbol for this wave only, but recheck the visible zones each time.
        match := 0, fading := false
        for z in frame.zones {
            if w.zone && z.id = w.zone.id && z.key = "" && w.zone.key = w.key
                fading := true
            if w.key = "" || z.key != w.key
                continue
            if match {
                match := 0, fading := false
                break
            }
            match := z
        }
        if match {
            if w.zone && w.zone.id != match.id {
                w.retargets++
                w.arriveMs := -1
            }
            if w.matchMs < 0
                w.matchMs := now-w.start
            w.lastMatch := now
        }
        ; A fading symbol on the same zone can bridge a render transition
        ; only if the beam appears within 60 ms of the last verified match.
        if match || !fading
            w.zone := match
        return match
    }

    Frame(c, frame, now) {
        this.previous := this.active ? this.zone : 0
        this.changed := this.active
        this.zone := this.active := this.covered := this.both := this.joint := false
        this.waitMs := this.travelMs := this.lo := this.hi := 0
        this.mode := "fish"
        if !frame || c.width >= 0.999 || now < this.lastAt {
            wasActive := this.changed
            this.Reset()
            this.changed := wasActive
            this.mode := c.width >= 0.999 ? "full_width" : "fish"
            return
        }
        if this.lastAt >= 0 && now-this.lastAt > 120 {
            this.armed := false
            this.pending := ""
            if this.wave {
                if now-this.lastAt > 3500
                    this.Finish("gap",this.lastAt)
                else
                    this.wave.fresh := false
            }
        }
        ; Track the edge across idle frames too. A laser left visible from
        ; the previous wave must not force a departure on the next warning.
        rising := frame.laser && !this.laserWasOn
        this.laserWasOn := frame.laser
        this.lastAt := now
        if frame.key = "" || frame.key != this.trailing
            this.trailing := ""
        confirmed := frame.zones.Length && this.Match(frame,now)
        w := this.wave
        if !w {
            ; A clean idle observation is required before timing a new wave.
            this.armed := !frame.laser
            if frame.conflict
                this.pending := ""
            else if frame.key != "" && frame.key != this.trailing && !frame.laser {
                this.pending := frame.key
                this.pendingUntil := now+1200
            }
            if this.pending != "" && now <= this.pendingUntil
                this.mode := "hint"
            return
        }

        age := now-w.start
        if !frame.zones.Length && (frame.conflict || (frame.key != "" && frame.key != w.key))
            w.zone := 0
        ; A late join may already be in the strike.
        if rising && w.laserMs < 0 && (!w.fresh || age >= 300) {
            w.laserMs := age
            if w.zone && now-w.lastMatch <= 60 {
                w.laserDx := w.zone.x-c.bar
                w.barW := c.width
                w.onLaser := Abs(w.laserDx) <= c.width/2 ? 1 : 0
                w.fishOnLaser := Abs(c.bar-c.fish) <= c.width/2 ? 1 : 0
                if w.fresh
                    w.learned := this.timing.Observe(age)
            }
        }
        ; The laser may replace the zone frames on its first render.
        firing := w.laserMs >= 0 && age-w.laserMs < NoiseformTiming.beamMs
        if !frame.zones.Length && !firing {
            ; Some layouts can remove the zones one frame before showing
            ; the beam. Follow the fish during the gap, never a stale zone.
            if w.laserMs < 0 && w.zone && now-w.lastMatch < 60 {
                this.mode := "return"
                return
            }
            this.Finish("hidden",now)
            this.trailing := frame.key
            this.armed := !frame.laser
            this.mode := "return"
            return
        }
        if (w.laserMs >= 0 && !firing) || age > 3500 {
            this.mode := "return"
            return
        }
        if !w.zone || (!confirmed && (!firing || w.start+w.laserMs-w.lastMatch > 60)) {
            this.mode := "search"
            return
        }
        this.zone := w.zone
        this.covered := Abs(c.bar-this.zone.x) <= c.width/2
        this.both := this.covered && Abs(c.bar-c.fish) <= c.width/2
        this.mode := firing ? "laser" : "wait"
        this.Plan(c)
    }

    Plan(c) {
        h := c.width/2, z := this.zone
        ; All positions are centers in track coordinates. Keep the bar
        ; centered on the correct symbol, covering the zone when it fits.
        ; At a wall the nearest reachable center is still valid.
        radius := Min(0.80*z.half, Max(0,h-z.half), 0.65*h)
        lo := Max(h, Min(1-h, z.x-radius))
        hi := Max(h, Min(1-h, z.x+radius))
        bothLo := Max(lo, Min(1,c.fish+c.fishHalf)-h)
        bothHi := Min(hi, Max(0,c.fish-c.fishHalf)+h)
        this.joint := bothLo <= bothHi
        this.lo := this.joint ? bothLo : lo
        this.hi := this.joint ? bothHi : hi
    }

    ; Predict travel to the safe part of the zone. Bar velocity is signed
    ; along the approach. The run-up and brake use the fitted reel scale.
    static Travel(t, target, rest) {
        d := target-t.bar
        room := Min(t.width*0.26,0.075)
        if Abs(d) <= room && Abs(target-rest) <= room
            return 0
        v := (d >= 0 ? 1 : -1)*t.barV
        distance := Max(0,Abs(d)-room)
        sec := 0.19 + 1.38*Sqrt(distance/t.scale)
        sec += Max(0,-v)*0.65 - Min(Max(0,v)*0.45,sec*0.55)
        return Max(100, Min(2200,1000*sec))
    }

    DepartureMs(estimate, travel, dt) {
        ; Allow for a render frame and the uncertainty before the first
        ; measured strike. Keep following the fish during the opening cue.
        reserve := (this.wave.sampleCount ? 160 : 195) + Min(40,dt*1000)
        earliest := Min(300,estimate*0.12)
        return Max(earliest,estimate-travel-reserve)
    }

    Target(t, ordinary, rest) {
        this.rest := rest
        if !this.zone
            return ordinary
        z := this.zone, w := this.wave, age := this.lastAt-w.start
        margin := Min((this.hi-this.lo)/2, 0.010+0.04*Abs(t.barV))
        desired := this.joint ? ordinary : z.x
        goal := Max(this.lo+margin, Min(this.hi-margin, desired))
        ; The first flash only identifies the target. Continue the usual
        ; fish trajectory until the latest safe departure, then commit.
        if !w.committed {
            this.travelMs := NoiseformGuide.Travel(t,goal,rest)
            this.waitMs := Max(0, this.DepartureMs(w.estimate,this.travelMs,t.dt)-age)
            if this.waitMs && w.laserMs < 0
                return ordinary
            w.committed := true
            w.departMs := age
            w.departDx := z.x-t.bar
            w.departV := t.barV
            w.travelMs := this.travelMs
        }
        this.waitMs := 0
        this.active := true
        if this.covered && w.arriveMs < 0
            w.arriveMs := age
        this.changed := !this.previous || this.previous.id != z.id || Abs(this.previous.x-z.x) > 0.01
        if w.laserMs < 0
            this.mode := this.joint ? "both" : "zone"
        return goal
    }

    DwellMs(r, nearCenter, stableFish := true) {
        ; While aiming only at a stationary zone, a distant fish can no
        ; longer trigger rapid reversals. Stop error and speed still apply.
        if this.changed || (!stableFish && (!this.active || this.joint))
            return 0
        if !this.active
            return nearCenter ? Min(45,45*r) : 0
        return this.covered && this.rest >= this.lo && this.rest <= this.hi ? 90 : 0
    }
}
