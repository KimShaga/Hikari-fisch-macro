; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0

; Oppressor, reel/bar/Frame. The first and reflected landings have different
; HUDs but share a Projectile. Afterimages, slash effects and progress glows
; do not identify a parry. Only cache identities, never an actionable read.
class OppressorHud {
    static Matches(rod) {
        ; Allow enchants and display markup, but not labels for other rods.
        return !!RegExMatch(RegExReplace(rod, "<[^>]+>"), "i)\bOppressor\s*\z")
    }

    __New() {
        this.Reset()
    }

    Reset() {
        this.bar := this.layer := this.cue := this.nextScan := 0
        this.outcome := ""
        this.lastResult := this.flight := 0
    }

    Sample(bar, track, now) {
        this.outcome := ""
        if !bar || !track || track.w <= 1 || track.h <= 0
            return 0
        try {
            if this.bar != bar {
                this.Reset()
                this.bar := bar
            }
            if this.layer && ReadParent(this.layer) != bar {
                this.Reset()
                this.bar := bar
            }
            if this.cue {
                if sample := this.Measure(track, now)
                    return sample
                this.cue := this.nextScan := 0
            }
            if now < this.nextScan
                return 0
            this.nextScan := now + 24
            if !this.layer {
                for child in ReadChildren(bar) {
                    if ReadInstanceName(child) = "Frame" && ReadClassName(child) = "Frame" {
                        this.layer := child
                        break
                    }
                }
            }
            if !this.layer || !ReadGuiObjectVisible(this.layer, "Frame")
                return 0
            this.cue := this.Discover(now)
            return this.cue ? this.Measure(track, now) : 0
        } catch {
            ; A disappearing marker must not abort the reel or cause a click.
            this.cue := 0
            this.nextScan := now + 16
            return 0
        }
    }

    Discover(now) {
        projectile := marker := bang := shadow := rim := result := 0
        for child in ReadChildren(this.layer) {
            switch name := ReadInstanceName(child) {
                case "Projectile": projectile := child
                case "Marker": marker := child
                case "Exclamation": bang := child
                case "LandingShadow": shadow := child
                case "LandingRim": rim := child
                case "ParryText", "MissText":
                    if ReadClassName(child) = "TextLabel" && ReadGuiObjectVisible(child, "TextLabel")
                        && ReadGuiText(child) = (name = "ParryText" ? "PARRY!" : "MISS") {
                        result := child
                        if child != this.lastResult
                            this.outcome := name = "ParryText" ? "parry" : "miss"
                    }
            }
        }
        this.lastResult := result
        if !projectile || ReadClassName(projectile) != "Frame"
            return 0
        if marker && bang && !shadow && !rim {
            target := marker, pair := bang, cls := "Frame", phase := "first"
        } else if shadow && rim && !marker && !bang {
            target := shadow, pair := rim, cls := "ImageLabel", phase := "bounce"
        } else
            return 0
        if ReadClassName(target) != cls || ReadClassName(pair) != cls
            return 0
        ; Reuse flight history for a single torn read only. A later throw
        ; can reuse all the same GUI addresses and still needs its own tap.
        prior := this.flight
        if prior && prior.target = target && prior.pair = pair && prior.shot = projectile
            && prior.phase = phase && now >= prior.seen && now-prior.seen <= 100
            return prior
        return {target:target, pair:pair, cls:cls, shot:projectile, phase:phase,
            id:phase "-" target "-" projectile "-" now, at:now, peak:0}
    }

    Attached(cue) {
        return ReadParent(this.layer) = this.bar && ReadGuiObjectVisible(this.layer, "Frame")
            && ReadParent(cue.target) = this.layer && ReadGuiObjectVisible(cue.target, cue.cls)
            && ReadParent(cue.pair) = this.layer && ReadGuiObjectVisible(cue.pair, cue.cls)
            && ReadParent(cue.shot) = this.layer && ReadGuiObjectVisible(cue.shot, "Frame")
    }

    Measure(track, now) {
        cue := this.cue
        if !cue || !this.Attached(cue)
            return 0
        target := ReadAbsoluteRect(cue.target), pair := ReadAbsoluteRect(cue.pair)
        shot := ReadAbsoluteRect(cue.shot)
        sample := OppressorHud.Geometry(cue, track, target, pair, shot, now)
        if sample {
            cue.seen := now
            this.flight := cue
        }
        return sample
    }

    static Geometry(cue, track, target, pair, shot, now) {
        if !target || !pair || !shot || now < cue.at || track.w <= 1 || track.h <= 0
            return 0
        bounce := cue.phase = "bounce"
        w := track.w, h := shot.h
        if h < 0.10*w || h > 0.45*w || Abs(shot.w-h) > 0.16*h
            || target.w <= 0 || target.w > (bounce ? 0.42 : 0.27)*w
            || target.h <= 0 || target.h > 0.20*w || pair.h <= 0 || pair.w <= 0
            return 0
        x := target.x+target.w/2, y := target.y+target.h/2
        if x < track.x || x > track.x+w || Abs(y-track.y-track.h/2) > track.h
            || Abs(x-pair.x-pair.w/2) > 0.02*w || Abs(y-pair.y-pair.h/2) > track.h
            return 0
        ; Use the projectile's centre relative to the landing in projectile
        ; heights. The returning projectile starts near the bar and travels
        ; UP first. Require flight above the track and a contracted target.
        gap := (y-shot.y-h/2)/h
        dx := (shot.x+shot.w/2-x)/h
        cue.peak := Max(cue.peak, gap)
        ; At 775 px the successful RMB samples included first drops
        ; 131 px and returns 79-107 px above centre (202 px projectile).
        ; Use a geometric gate, independent of the time a marker appeared.
        descending := cue.peak >= 1.25 && cue.peak-gap > 0.20
        ready := descending && gap >= -0.08 && gap <= (bounce ? 0.56 : 0.75)
            && Abs(dx) <= 0.40 && target.w <= (bounce ? 0.55 : 0.34)*h
        return {id:cue.id, phase:cue.phase, at:cue.at, x:(x-track.x)/w,
            half:Min(target.w,target.h)/(2*w), gap:gap, dx:dx, descending:descending, ready:ready}
    }
}
