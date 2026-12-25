; SPDX-License-Identifier: AGPL-3.0-only
; Only inspect warningContainer.warning and the direct bar.warning variant.
; Cache identity, never a visible state or an old landing coordinate.
class HalibutWarning {
    __New() {
        this.Reset()
    }

    Reset() {
        this.bar := this.container := this.icon := this.nextSearch := 0
    }

    Sample(bar, track, now) {
        if !bar || !track || track.w <= 1 || track.h <= 0 {
            this.Reset()
            return 0
        }
        try {
            if this.bar != bar {
                this.Reset()
                this.bar := bar
            }
            if this.icon {
                if !this.Attached(this.container, this.icon) {
                    this.icon := this.container := this.nextSearch := 0
                } else if (active := this.Measure(this.container, this.icon, track))
                    return active
            }
            if now < this.nextSearch
                return 0
            ; Polling the whole child list at 1 kHz would stall the reel.
            this.nextSearch := now + 24
            this.icon := this.container := 0
            for child in ReadChildren(bar) {
                name := ReadInstanceName(child)
                if name = "warningContainer" {
                    container := child
                    icon := FindChildByName(container, "warning")
                } else if name = "warning" {
                    container := 0, icon := child
                } else
                    continue
                if !icon || !this.Attached(container, icon)
                    continue
                if (active := this.Measure(container, icon, track)) {
                    this.icon := icon, this.container := container
                    return active
                }
            }
        } catch {
            ; A failed marker read must not invalidate an otherwise good reel.
            this.icon := this.container := 0
            this.nextSearch := now + 24
        }
        return 0
    }

    Attached(container, icon) {
        return ReadParent(icon) = (container ? container : this.bar)
            && (!container || ReadParent(container) = this.bar)
    }

    Measure(container, icon, track) {
        if (container && !ReadGuiObjectVisible(container)) || !ReadGuiObjectVisible(icon)
            return 0
        imageId := Trim(ReadGuiImage(icon))
        if !imageId || RegExMatch(imageId, "i)^(?:rbxassetid://|.*[?&]id=)?0+$")
            return 0
        ; The observed icon has a UIScale animation. Prefer the stable
        ; landing container when available, otherwise use the icon itself.
        rect := container ? ReadAbsoluteRect(container) : 0
        if !this.Valid(rect, track)
            rect := ReadAbsoluteRect(icon)
        if !this.Valid(rect, track) || !this.Attached(container, icon)
            return 0
        return {x: (rect.x + rect.w/2 - track.x)/track.w, half: rect.w/(2*track.w),
            id: icon, rect: rect}
    }

    Valid(rect, track) {
        if !rect || rect.w <= 0 || rect.h <= 0 || rect.w > track.w*0.25 || rect.h > track.w*0.25
            return false
        x := rect.x + rect.w/2
        return x >= track.x && x <= track.x+track.w
            && Abs(rect.y+rect.h/2 - track.y-track.h/2) <= Max(track.h*3.5, track.w*0.10)
    }
}

; The developer dump uses the same geometry and validation as live control.
GetHalibutWarningCenter(barAddr := 0) {
    try {
        if !barAddr {
            ctx := GetReelBarContext()
            if !ctx || !ctx.bar
                return ""
            barAddr := ctx.bar
        }
        marker := HalibutWarning().Sample(barAddr, ReadAbsoluteRect(barAddr), 0)
        if marker
            return marker.x
    }
    return ""
}
