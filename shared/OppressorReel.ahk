; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0

; Preserve the real fish trajectory and the existing left-button controller.
; Only the constrained braking target changes while a landing is pending.
class OppressorGuide {
    __New() {
        this.Reset()
    }

    Reset() {
        this.mode := "track"
        this.marker := 0
        this.changed := this.covered := this.both := false
        this.lo := this.hi := 0
        this.taken := 0
    }

    static Covers(c, x) {
        ; Allow a landing exactly on either wall. Else keep a small inset
        ; to avoid triggering on a just-touching edge of a moving bar.
        pad := Min(0.0025, c.width/12, x, 1-x)
        return x >= 0 && x <= 1 && Abs(c.bar-x)+pad <= c.width/2 + 1e-6
    }

    Frame(c, marker) {
        prev := this.mode, old := this.marker
        this.marker := marker
        this.both := this.covered := false
        this.mode := "track"
        if marker {
            x := marker.x
            this.covered := OppressorGuide.Covers(c, x)
            this.mode := this.taken = marker.id ? "done" : marker.ready ? "ready" : "approach"
            half := c.width/2
            ; The impact point matters, not the full shrinking artwork.
            ; Leave clearance where possible. Use a smaller inset if it
            ; keeps the fish in the bar too. Hold coverage until removal.
            pad := Min(half*0.4, Max(0.010,marker.half))
            room := c.width - Abs(x-c.fish) - c.fishHalf
            if room >= 0.010
                pad := Min(pad,room)
            this.lo := Max(half, Min(1,x+pad)-half)
            this.hi := Min(1-half, Max(0,x-pad)+half)
            lo := Max(this.lo, Min(1,c.fish+c.fishHalf)-half)
            hi := Min(this.hi, Max(0,c.fish-c.fishHalf)+half)
            if lo <= hi + 1e-9 {
                this.lo := lo, this.hi := Max(lo,hi)
                this.both := true
            }
        }
        this.changed := prev != this.mode || (marker && (!old || old.id != marker.id))
    }

    Pending() => this.mode = "ready" || this.mode = "approach"

    Consume() {
        this.taken := this.marker.id
        this.mode := "done"
        this.changed := true
    }

    Target(t, ordinary, rest) {
        if !this.marker
            return ordinary
        slack := Min((this.hi-this.lo)/2, 0.012 + 0.04*Abs(t.barV))
        return Max(this.lo+slack, Min(this.hi-slack, ordinary))
    }

    DwellMs(r, nearCenter, stableFish) {
        return !this.marker && nearCenter && stableFish ? Min(45, 45*r) : 0
    }
}
