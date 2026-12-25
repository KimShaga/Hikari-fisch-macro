; SPDX-License-Identifier: AGPL-3.0-only
; Only look at the current reel and its bar. The live game flashes
; BeamWarning1/2/3 and shows a Symbol under each beamZone.
class NoiseformBeam {
    __New() {
        this.Reset()
    }

    Reset() {
        this.bar := this.last := this.nextAt := 0
    }

    static ImageKey(value) {
        img := Trim(value)
        if !img
            return ""
        ; Match the asset, not a version number or dimensions in the URL.
        if RegExMatch(img, "i)^(?:rbxassetid://)?(\d+)$|[?&]id=(\d+)(?:[&#]|$)", &m) {
            digits := LTrim(m[1] m[2], "0")
            return digits = "" ? "" : "id:" digits
        }
        return RegExMatch(img, "i)^rbxasset://.+") ? img : ""
    }

    static Zone(id, track, frame) {
        box := ReadAbsoluteRect(id)
        symbol := 0
        for child in ReadChildren(id) {
            name := ReadInstanceName(child)
            if name = "Symbol"
                symbol := child
            else if name = "Laser" && !frame.laser
                frame.laser := this.VisibleLaser(child,id)
        }
        zone := {id:id, key:""}
        ; Keep the zone identity while it is animating or waiting for an
        ; image. Only a complete sample may become a control target.
        if !symbol || ReadParent(symbol) != id || !ReadGuiObjectVisible(symbol)
            return zone
        if !box || box.w <= 0 || box.h <= 0 || box.w > track.w/2
            return zone
        x := (box.x + box.w/2 - track.x) / track.w
        if x < 0 || x > 1 || Abs(box.y+box.h/2-track.y-track.h/2) > Max(3*track.h,box.h)
            return zone
        zone.x := x
        zone.half := box.w / (2*track.w)
        zone.key := this.ImageKey(ReadGuiImage(symbol))
        return zone
    }

    static VisibleLaser(id, parent) {
        if !id || ReadParent(id) != parent || ReadClassName(id) != "Frame" || !ReadGuiObjectVisible(id)
            return false
        box := ReadAbsoluteRect(id)
        return box && box.w > 0 && box.h > 0
    }

    Sample(bar, track, now) {
        if !bar || !track || track.w <= 1 || track.h <= 0 {
            this.Reset()
            return 0
        }
        ; Reuse for at most 12 ms between controller frames. A failed read
        ; never prolongs a previous target. A new reel bypasses this limit.
        if this.bar = bar && now < this.nextAt && now >= this.nextAt-12
            return this.last
        this.bar := bar
        this.nextAt := now + 12
        this.last := 0
        try {
            reel := ReadParent(bar)
            if !reel
                return 0
            frame := {zones:[], key:"", conflict:false, flash:0, laser:false}
            for parent in [bar,reel] {
                for id in ReadChildren(parent) {
                    name := ReadInstanceName(id)
                    if parent = bar && name = "beamZone" {
                        if ReadClassName(id) != "Frame" || !ReadGuiObjectVisible(id)
                            continue
                        zone := NoiseformBeam.Zone(id, track, frame)
                        if ReadParent(id) != bar
                            return 0
                        frame.zones.Push(zone)
                    } else if name = "Laser" {
                        frame.laser := frame.laser || NoiseformBeam.VisibleLaser(id, parent)
                    } else if RegExMatch(name, "i)^BeamWarning([1-3])?$", &m)
                        && ReadClassName(id) = "ImageLabel" && ReadGuiObjectVisible(id)
                        && ReadParent(id) = parent {
                        key := NoiseformBeam.ImageKey(ReadGuiImage(id))
                        if key = ""
                            continue
                        ; Do not let child order decide when flashes overlap.
                        if frame.key != "" && frame.key != key
                            frame.conflict := true
                        frame.key := key
                        ; Suffix of the warning object, not a countdown.
                        frame.flash := Max(frame.flash, m[1] = "" ? 1 : m[1]+0)
                    }
                }
            }
            if ReadParent(bar) != reel
                return 0
            return this.last := frame
        } catch {
            return 0
        }
    }
}
