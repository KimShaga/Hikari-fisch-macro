; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0

; reel/bar/skillcheck is normally invisible even though its children
; individually report Visible. The original Indicator is a persistent
; sibling of Knife. Later siblings with that name are fading trails.
class BlackFairyHud {
    static Matches(rod) => !!RegExMatch(RegExReplace(rod,"<[^>]+>",""), "i)\bBlack\s+Fairy\s*\z")

    __New() => this.Reset()

    Reset() {
        this.bar := this.panel := this.knife := this.indicator := this.nextScan := 0
        this.shown := false
    }

    Discover() {
        knife := indicator := count := 0
        ; All recorded layouts put the original before bgGlow. If joining
        ; mid-sweep, never choose the nearest of the identical trail images.
        for child in ReadChildren(this.panel) {
            name := ReadInstanceName(child)
            if name = "bgGlow"
                break
            if name = "Knife" && ReadClassName(child) = "ImageLabel"
                knife := child
            if name = "Indicator" && ReadClassName(child) = "ImageLabel" {
                indicator := child
                count++
            }
        }
        if !knife || count != 1
            return false
        this.knife := knife, this.indicator := indicator
        return true
    }

    Sample(bar, track, now) {
        this.shown := false
        if !bar || !track || track.w <= 0 || track.h <= 0
            return 0
        try {
            if this.bar != bar || (this.panel && ReadParent(this.panel) != bar) {
                this.Reset()
                this.bar := bar
            }
            if !this.panel {
                if now < this.nextScan
                    return 0
                this.nextScan := now+40
                for child in ReadChildren(bar) {
                    if ReadInstanceName(child) = "skillcheck" && ReadClassName(child) = "Frame" {
                        this.panel := child
                        break
                    }
                }
                if !this.panel
                    return 0
            }
            this.shown := ReadGuiObjectVisible(this.panel,"Frame")
            ; Cache both objects while hidden, before any clones exist.
            if !this.knife || (this.shown && !this.Attached()) {
                if !this.Discover()
                    return 0
            }
            return this.shown ? this.Measure(track) : 0
        } catch {
            ; An incomplete read is never an instruction to click.
            return 0
        }
    }

    Attached() => ReadParent(this.knife) = this.panel && ReadParent(this.indicator) = this.panel

    Measure(track) {
        if !this.panel || !this.indicator || !this.knife || ReadParent(this.panel) != this.bar
            || !this.Attached() || !ReadGuiObjectVisible(this.panel,"Frame")
            || !ReadGuiObjectVisible(this.knife,"ImageLabel") || !ReadGuiObjectVisible(this.indicator,"ImageLabel")
            return 0
        panel := ReadAbsoluteRect(this.panel)
        knife := ReadAbsoluteRect(this.knife)
        marker := ReadAbsoluteRect(this.indicator)
        return BlackFairyHud.Geometry(track,panel,knife,marker)
    }

    static Geometry(track,p,k,m) {
        if !p || !k || !m || !track || track.w <= 0 || track.h <= 0
            return 0
        w := p.w
        if w < track.w*0.28 || w > track.w*0.94 || p.h <= 0 || k.h <= 0 || m.h <= 0
            || k.w < 0.78*w || k.w > 1.02*w || m.w < 0.39*w || m.w > 0.55*w
            return 0
        x := k.x+k.w/2, y := k.y+k.h/2
        dx := m.x+m.w/2-x
        if Abs(x-p.x-w/2) > 0.035*w || Abs(y-p.y-p.h/2) > 0.06*w
            || Abs(y-m.y-m.h/2) > 0.06*w || Abs(dx) > 0.56*w
            return 0
        return {offset:dx/w, dx:dx, span:w}
    }

    ; These objects are the game's own result notifications. They can
    ; outlive the panel. Observe creation only, once per object.
    static Signals(reel) {
        items := Map()
        for child in ReadChildren(reel) {
            switch ReadInstanceName(child) {
                case "blackFairyKnifeDrop": kind := "drop"
                case "blackFairyHit": kind := "hit"
                case "blackFairyFail": kind := "fail"
                default: continue
            }
            if ReadClassName(child) = "Sound" && ReadParent(child) = reel
                items[child] := kind
        }
        return items
    }
}

; A single sweep independently of the rod's left-button controller.
; Distances are fractions of the live skillcheck panel, from either side.
class BlackFairySweep {
    static early := 0.014
    static late := 0.024

    __New(now) {
        this.start := now
        this.used := false
        this.last := 0
        this.lastAt := -1
        this.side := this.peak := this.advances := 0
    }

    Near(s) {
        if !s || !this.side
            return false
        remaining := s.offset*this.side
        return remaining <= BlackFairySweep.early && remaining >= -BlackFairySweep.late
    }

    Observe(s, now) {
        if this.used || !s
            return false
        if now < this.lastAt || now-this.lastAt > 120 {
            this.last := 0
            this.advances := this.side := this.peak := 0
        }
        if !this.side && Abs(s.offset) >= 0.045
            this.side := s.offset < 0 ? -1 : 1
        remaining := s.offset*this.side
        if this.side && this.last && now > this.lastAt {
            change := (this.last.offset-s.offset)*this.side
            ; A replacement or snapped animation can jump straight to
            ; center. Require fresh approach evidence after a discontinuity.
            if change > 0.12 || change < -0.025 {
                this.last := 0
                this.advances := this.side := this.peak := 0
                return false
            }
            if change > 0.002
                this.advances++
        }
        this.last := s, this.lastAt := now
        this.peak := Max(this.peak,remaining)
        ; The recorded speed is about 2/3 panel per second. Enter the
        ; central window roughly one input frame early. Never wait on a timer.
        return this.advances >= 2 && this.peak-remaining >= 0.04 && this.Near(s)
    }
}
