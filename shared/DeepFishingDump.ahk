; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#Include GuiDump.ahk
#Include FishingTraceFile.ahk
#Include BlackFairyHud.ahk

; IDs are local to the log. Siblings may have identical names, as may
; the two reels on Bellona. A reordered child list is not a change.
class DeepFishingDump {
    previous := Map()
    nextId := 0
    tick := 0
    events := 0
    takes := 0
    missed := 0
    lastAt := 0
    interval := 0
    source := ""
    rodState := "unknown"
    oppressor := false
    blackFairy := false
    lastRight := -1
    nextSample := 0
    pending := ""

    __New(file, now) {
        this.file := file
        this.start := now
    }

    WriteLine(line) {
        this.pending .= line "`r`n"
    }

    Add(addr, parent, node) {
        old := this.previous.Get(addr, 0)
        node.id := old && old.cls == node.cls ? old.id : ++this.nextId
        node.parent := parent ? this.frame[parent].id : 0
        node.path := (parent ? this.frame[parent].path : "PlayerGui") "/" node.name "#" node.id
        node.motion := (parent && this.frame[parent].motion)
            || RegExMatch(node.name, "i)^(fish|playerbar|progress|progresscontainers|shine|ticker)$")
        if (this.oppressor || this.blackFairy) && node.rect {
            if parent && this.frame[parent].name = "reel" && node.name = "bar"
                this.track := addr
            if parent && parent = this.track {
                if node.name = "playerbar"
                    this.player := addr
                if node.name = "fish"
                    this.fish := addr
                if node.name = "progress"
                    this.progress := addr
            }
            if parent && parent = this.progress && node.name = "bar"
                this.fill := addr
            if this.blackFairy {
                if parent && parent = this.track && node.name = "skillcheck" && node.cls = "Frame" && node.state = "vis"
                    this.panel := addr
                if parent && parent = this.panel && node.cls = "ImageLabel" && !this.trails {
                    if node.name = "Knife"
                        this.knife := addr
                    else if node.name = "Indicator" {
                        this.indicator := addr
                        this.markerCount++
                    } else if node.name = "bgGlow"
                        this.trails := true
                }
            }
        }
        if this.oppressor && node.rect {
            ; Record the visual state of temporary markers even below a
            ; moving container. Ordinary bar/fish motion is sampled below.
            if RegExMatch(node.name,"i)parry|projectile|target|glow|oppressor|landing|impact|warning")
                node.motion := false
            node.tint := ""
            if node.state = "vis" && node.cls != "TextBox" {
                try {
                    if rgb := ReadBackgroundColor3(addr)
                        node.tint := Format("{:02X}{:02X}{:02X}",Round(255*rgb.R),Round(255*rgb.G),Round(255*rgb.B))
                }
            }
        }
        this.frame[addr] := node
    }

    ; Ignore ordinary reel motion and subpixel drift. Compare to the last
    ; reported rectangle so that many small steps still reveal a large move.
    static Changes(old, node) {
        what := ""
        if old.parent != node.parent || !(old.name == node.name)
            what .= "PATH,"
        if old.state != node.state
            what .= "VISIBLE,"
        if !(old.text == node.text)
            what .= "TEXT,"
        if !(old.img == node.img)
            what .= "IMAGE,"
        if old.HasOwnProp("tint") && node.HasOwnProp("tint") && old.tint != node.tint
            what .= "COLOR,"
        a := old.rect, b := node.rect
        if a && b && node.state != "hid" {
            if !node.motion && Max(Abs(b.x-a.x),Abs(b.y-a.y)) >= 8
                what .= "MOVE,"
            if (!node.motion && Max(Abs(b.w-a.w),Abs(b.h-a.h)) >= 8)
                || (node.name = "playerbar" && Abs(b.w-a.w) >= 4)
                what .= "SIZE,"
            if what = ""
                node.rect := a
        }
        return RTrim(what, ",")
    }

    Event(kind, node, before := 0) {
        line := this.prefix " event=" kind " path=" node.path
        if before
            line .= " old=" (before.parent != node.parent ? before.path " " : "") GuiDump.Describe(before) " ->"
        this.WriteLine(line " " GuiDump.Describe(node))
        this.events++
    }

    Stamp(now) => Format("t={:.3f}ms tick={} atMs={:.3f} dtMs={:.3f}", now-this.start, this.tick, now, this.interval)

    SampleOppressor(now, right) {
        if !this.track || !this.player || !this.fish
            return
        t := this.frame[this.track].rect, p := this.frame[this.player].rect, f := this.frame[this.fish].rect
        if t.w <= 0 || p.w <= 0
            return
        edge := this.lastRight != right
        if now < this.nextSample && !edge && this.interval < 100
            return
        this.nextSample := now + 40
        this.lastRight := right
        fill := this.fill && this.progress && this.frame[this.progress].rect.w > 0
            ? Format("{:.2f}",100*this.frame[this.fill].rect.w/this.frame[this.progress].rect.w) : "unknown"
        this.WriteLine(this.prefix Format(" event=OPPRESSOR trackX={:.1f} trackY={:.1f} trackW={:.1f} bar={:.5f} width={:.5f} fish={:.5f} progress={} right={}",
            t.x,t.y,t.w,(p.x+p.w/2-t.x)/t.w,p.w/t.w,(f.x+f.w/2-t.x)/t.w,fill,right))
    }

    ; Use the rectangles already read this tick. The general MOVE filter
    ; omits changes smaller than 8 px, enough to span the center of a sweep.
    SampleBlackFairy(right) {
        if !this.track || !this.panel
            return
        p := this.frame[this.panel]
        sample := 0
        if this.knife && this.markerCount = 1 && this.frame[this.knife].state = "vis"
            && this.frame[this.indicator].state = "vis"
            sample := BlackFairyHud.Geometry(this.frame[this.track].rect,p.rect,
                this.frame[this.knife].rect,this.frame[this.indicator].rect)
        fill := this.fill && this.progress && this.frame[this.progress].rect.w > 0
            ? Format("{:.2f}",100*this.frame[this.fill].rect.w/this.frame[this.progress].rect.w) : "unknown"
        pos := sample ? Format(" offset={:+.5f} dxPx={:+.1f} widthPx={:.1f}",sample.offset,sample.dx,sample.span)
            : " offset=unknown"
        this.WriteLine(this.prefix " event=BLACK_FAIRY panel=" p.id pos " progress=" fill " right=" right)
    }

    Observe(roots, now, source, rodState := "unknown", oppressor := false, right := -1, blackFairy := false) {
        this.tick++
        this.interval := this.lastAt ? now-this.lastAt : 0
        this.lastAt := now
        if !roots.Length
            return this.Gap(now, "gui_closed")
        this.prefix := this.Stamp(now)
        this.pending := ""
        this.frame := Map()
        this.oppressor := oppressor, this.blackFairy := blackFairy
        this.panel := this.knife := this.indicator := this.markerCount := this.trails := 0
        this.track := this.player := this.fish := this.progress := this.fill := 0
        first := !this.previous.Count
        try {
            if first {
                this.WriteLine("=== SNAPSHOT " (this.takes+1) " " this.prefix " source=" source " rodState=" rodState " ===")
                GuiDump.WriteReport(roots, true, this, this)
            } else {
                for root in roots
                    GuiDump.WriteTree(root.addr, 0, this)
            }
        } catch as err {
            ; A GUI can disappear while walking it. Never publish a partial
            ; baseline or turn a missed frame into a cascade of removals.
            this.pending := ""
            this.frame := 0
            this.missed++
            if this.missed = 10
                ShowWindowsNotification("딥 덤프", "낚시 화면을 다시 확인하는 중입니다. " err.Message)
            return
        }
        if this.missed {
            this.WriteLine(this.prefix " event=RESUME skipped=" this.missed)
            this.missed := 0
        }
        ; Changes() can replace a moving rectangle with the previous event
        ; baseline. Sample this frame's coordinates before filtering.
        if oppressor
            this.SampleOppressor(now, right)
        if blackFairy
            this.SampleBlackFairy(right)
        if first
            this.takes++
        else {
            if this.rodState != rodState {
                this.WriteLine(this.prefix " event=ROD_STATE old=" this.rodState " rodState=" rodState)
                this.events++
            }
            if this.source != source
                this.WriteLine(this.prefix " event=SOURCE source=" source)
            for addr, old in this.previous {
                if !this.frame.Has(addr) || this.frame[addr].id != old.id
                    this.Event("REMOVE", old)
            }
            for addr, node in this.frame {
                old := this.previous.Get(addr, 0)
                if !old || old.id != node.id
                    this.Event("ADD", node)
                else if (change := DeepFishingDump.Changes(old, node)) != ""
                    this.Event(change, node, old)
            }
        }
        this.file.Append(this.pending, now, first)
        this.previous := this.frame
        this.source := source
        this.rodState := rodState
    }

    Gap(now, reason) {
        this.missed := 0
        this.lastAt := this.nextSample := 0
        this.lastRight := -1
        if !this.previous.Count
            return
        this.file.Append(this.Stamp(now) " event=END reason=" reason "`r`n", now, true)
        this.previous := Map()
        this.frame := 0
    }

    Stop(now, reason) {
        this.Gap(now, reason)
        if this.takes
            this.file.Append(this.Stamp(now) " event=STOP snapshots=" this.takes " changes=" this.events "`r`n", now, true)
        this.file.Close()
    }
}
