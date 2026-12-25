; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#Include FishingTraceFile.ahk
#Include ReelClock.ahk

; Positions come from the same HUD samples used for control. Only completed
; dispatches contribute cursor coordinates. An input is not proof of a hit.
class HarpoonLog {
    screen := 0
    zone := 0

    __New(path) {
        this.file := FishingTraceFile(path)
    }

    static Stamp() {
        return {wall:FormatTime(, "yyyy-MM-dd HH:mm:ss.") SubStr(A_MSec+1000,2,3), ms:ReelClockMs()}
    }

    static Geometry(r) {
        return Format(" cx={:.2f} cy={:.2f} w={:.2f} h={:.2f}", r.x+r.w/2, r.y+r.h/2, r.w, r.h)
    }

    Write(t, event, fields, flush := false) {
        line := t.wall " event=" event " session=" this.session Format(" tMs={:.3f}",t.ms-this.start)
            . fields "`r`n"
        this.file.Append(line,t.ms,flush)
    }

    Begin(f, limit) {
        this.start := f.time.ms
        this.session := Round(this.start*1000)
        this.screen := f.screen, this.zone := f.zone
        this.buttons := Map(), this.visible := Map()
        this.clicks := this.repeats := this.drops := this.lastClick := 0
        this.value := this.peak := Round(f.percent,2)
        this.Write(f.time,"START",Format(" progress={:.2f} normalLimit={} firstPullMs=0 singleHoldMs={} hover=relative",
            this.value,limit,HarpoonGun.holdMs))
    }

    Progress(t, value) {
        if !IsNumber(value) || (value := Round(value,2)) = this.value
            return
        delta := value-this.value
        this.drops += delta < 0
        this.peak := Max(this.peak,value)
        this.Write(t,"PROGRESS",Format(" before={:.2f} progress={:.2f} delta={:+.2f} clicks={}",
            this.value,value,delta,this.clicks))
        this.value := value
    }

    ; Write only after the click decision, so file I/O cannot delay the
    ; final position check. Keep all visible buttons, including non-targets.
    Observe(f, limit) {
        if this.screen && (this.screen != f.screen || this.zone != f.zone)
            this.End("replaced",f.time)
        if !this.screen
            this.Begin(f,limit)
        this.Progress(f.time,f.percent)
        visible := Map()
        for b in f.buttons {
            state := this.buttons.Get(b.id,0)
            if !state {
                state := {first:f.time.ms, taps:0, geometry:"", key:" button=" b.id " kind=" b.kind}
                this.buttons[b.id] := state
            }
            visible[b.id] := state
            geometry := HarpoonLog.Geometry(b.rect)
            if !this.visible.Has(b.id) || geometry != state.geometry {
                this.Write(f.time,this.visible.Has(b.id) ? "MOVE" : "SHOW",
                    state.key geometry Format(" progress={:.2f}",this.value))
                state.geometry := geometry
            }
        }
        for id, state in this.visible {
            if !visible.Has(id)
                this.Write(f.time,"HIDE",state.key " clicks=" state.taps)
        }
        this.visible := visible
        if f.HasOwnProp("hits") {
            for fx in f.hits
                this.Write(f.time,"HITFX",Format(" button={} afterMs={:.3f}",fx.id,fx.elapsed)
                    . HarpoonLog.Geometry(fx.rect))
        }
        if f.HasOwnProp("loss") {
            loss := f.loss
            this.Write(f.time,"DROP_HINT",Format(" button={} nextButton={} drop={:.2f}",
                loss.id,loss.next,loss.drop))
        }
        if f.HasOwnProp("checked")
            this.Progress(f.checked,f.confirmPercent)
        if f.HasOwnProp("sent") {
            c := f.sent, pt := c.point, state := this.buttons[c.id]
            this.clicks++, state.taps++
            this.repeats += state.taps > 1
            gap := this.lastClick ? Format(" gapMs={:.3f}",pt.time.ms-this.lastClick) : ""
            this.lastClick := pt.time.ms
            hold := pt.HasOwnProp("upMs") ? Format(" holdMs={:.3f} upAtMs={:.3f} release={} releaseInside={}",
                pt.upMs-pt.downMs,pt.upMs-this.start,pt.release,pt.releaseInside ? 1 : 0) : ""
            hover := pt.HasOwnProp("hoverMoves") ? Format(" relativeMoves={} hoverChanges={}",
                pt.hoverMoves,pt.hoverChanges) : ""
            this.Write(pt.time,"CLICK",state.key " press=" c.press " click=" this.clicks
                . HarpoonLog.Geometry(c.rect)
                . Format(" targetX={} targetY={} cursorX={} cursorY={} ageMs={:.3f} progress={:.2f}",
                    pt.x,pt.y,pt.cursorX,pt.cursorY,pt.time.ms-state.first,this.value) gap hold hover)
        }
        ; A stationary UI can leave a partial batch pending.
        this.file.Append("",f.time.ms)
    }

    End(reason, t := 0) {
        if !this.screen
            return
        if !t
            t := HarpoonLog.Stamp()
        untouched := 0
        for id, state in this.buttons
            untouched += !state.taps
        this.Write(t,"END"," reason=" reason
            . Format(" progress={:.2f} peak={:.2f} buttons={} clicks={} repeats={} noClick={} drops={}",
                this.value,this.peak,this.buttons.Count,this.clicks,this.repeats,untouched,this.drops),true)
        this.screen := this.zone := 0
        this.buttons := this.visible := 0
    }

    Close(reason) {
        this.End(reason)
        this.file.Close()
    }
}
