; SPDX-License-Identifier: AGPL-3.0-only
; Halibut Harpoon. All positions are track fractions. Keep the ordinary
; estimator's inputs physical; constrain its aim only after fitting the fish.
class HalibutGuide {
    static harpoonOverhangPx := 7

    __New() {
        this.Reset()
    }

    Reset() {
        this.mode := "none"
        this.warnX := ""
        this.warnHalf := this.marker := this.rest := this.outsideInset := 0
        this.lo := this.hi := 0
        this.changed := this.covered := this.fromOutside := false
        this.allowSettle := true
    }

    Label() {
        switch this.mode {
            case "cover": return this.covered ? "동시 포착 중" : "동시 조준"
            case "tight": return "경고 중심 조준"
            case "fish_priority": return "물고기 우선"
            case "full_width": return "전체 폭"
            default: return "물고기 추적"
        }
    }

    ; A bar with center b and half-width h covers [x-r,x+r] precisely
    ; when x+r-h <= b <= x-r+h. Clip visible extents at the track ends.
    Frame(c, warning) {
        oldMode := this.mode, oldX := this.warnX, oldId := this.marker
        wasOutside := this.fromOutside
        this.Reset()
        half := c.width / 2
        if c.width >= 0.999 {
            this.mode := "full_width"
        } else if warning {
            this.warnX := warning.x
            this.warnHalf := warning.half
            this.marker := warning.id
            f := c.fish, w := warning.x
            r := c.fishHalf, s := warning.half
            lo := Max(half, Min(1, f+r) - half)
            hi := Min(1-half, Max(0, f-r) + half)
            this.lo := Max(lo, Min(1, w+s) - half)
            this.hi := Min(hi, Max(0, w-s) + half)
            if this.lo <= this.hi + 1e-9 {
                this.mode := "cover"
            } else {
                ; A scaled warning graphic may extend past the bar. Prefer
                ; keeping the whole fish and the marker center in view.
                this.lo := Max(lo, w-half)
                this.hi := Min(hi, w+half)
                if this.lo <= this.hi + 1e-9 {
                    this.mode := "tight"
                } else {
                    this.mode := "fish_priority"
                    this.lo := lo, this.hi := hi
                }
            }
            if this.lo > this.hi {
                ; Handle an exact fit's rounding and fish wider than the bar.
                this.lo := this.hi := Max(half, Min(1-half, (this.lo+this.hi)/2))
            }
            this.covered := this.mode = "cover" && c.bar >= this.lo-1e-9 && c.bar <= this.hi+1e-9
        }
        newMarker := oldId != this.marker
            || (IsNumber(this.warnX) && (!IsNumber(oldX) || Abs(this.warnX-oldX) > 0.01))
        this.changed := oldMode != this.mode || newMarker
        ; Remember the approach until the marker changes. Crossing the edge
        ; or switching from center-only to full coverage must not undo it.
        if IsNumber(this.warnX)
            this.fromOutside := newMarker ? (Abs(this.warnX-c.bar)+this.warnHalf > half+1e-9) : wasOutside
        if this.fromOutside {
            ; Keep the 15% marker allowance and add the harpoon's overhang
            ; in screen pixels. Only the aim changes, never the measured box.
            this.outsideInset := Min(0.010, 0.30*this.warnHalf)
            if c.HasOwnProp("track") && c.track && c.track.w > 0
                this.outsideInset += HalibutGuide.harpoonOverhangPx / c.track.w
        }
    }

    Target(t, ordinary, rest) {
        this.rest := rest
        if !IsNumber(this.warnX)
            return ordinary
        if this.mode = "fish_priority" {
            ; Do not chase an unreachable landing point with the fish
            ; balanced on the edge. Approach only if the fish is closing.
            dir := this.warnX > t.fish ? 1 : -1
            gap := Abs(this.warnX-t.fish) + this.warnHalf - t.width
            closing := (ordinary-t.fish)*dir
            if closing <= 0 || closing < gap
                return ordinary
            return Max(this.lo, Min(this.hi, ordinary + dir*Min(0.04, t.width/8)))
        }

        ; Project the usual aim onto the safe interval. Leave braking room
        ; at both ends without forcing a return to the midpoint.
        lo := this.lo, hi := this.hi
        margin := Min((hi-lo)/2, 0.012 + 0.08*Abs(t.fishV) + 0.04*Abs(t.barV))
        left := lo+margin, right := hi-margin
        if this.fromOutside {
            ; Bring the marker farther inside using only room left after
            ; protecting the fish and both walls. Keep measured bounds intact.
            radius := this.mode = "cover" ? this.warnHalf : 0
            reach := Max(0, t.width/2 - radius - margin - this.outsideInset)
            left := Min(right, Max(left, this.warnX-reach))
            right := Max(left, Min(right, this.warnX+reach))
        }
        this.allowSettle := this.covered && rest >= left && rest <= right && t.bar >= left && t.bar <= right
        return Max(left, Min(right, ordinary))
    }

    ; Every step still checks speed, stopping error, walls and marker state.
    ; If R is unknown, the short center dwell depends on geometry alone.
    DwellMs(r, nearCenter, stableFish := true) {
        if !stableFish || !this.allowSettle || this.changed
            return 0
        if this.covered
            return 80
        return nearCenter ? (r ? Min(75,75*r) : 70) : 0
    }
}
