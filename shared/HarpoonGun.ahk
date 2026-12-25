; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#Include HarpoonLog.ahk

; PlayerGui/harpoonMinigame is independent of the spear's stab GUI,
; the Halibut fishing rod and the gun's aiming crosshair.
class HarpoonHud {
    static Visible(node, parent, name, cls := "Frame") {
        return node && ReadParent(node) = parent && ReadInstanceName(node) = name
            && ReadClassName(node) = cls && ReadGuiObjectVisible(node, cls)
    }

    static Progress(f) {
        if !f || f.gui != FindPlayerGui() || ReadParent(f.screen) != f.gui
            || ReadInstanceName(f.screen) != "harpoonMinigame" || ReadClassName(f.screen) != "ScreenGui"
            || !IsReelGuiVisible(f.screen) || !this.Visible(f.zone, f.screen, "safezone")
            || !this.Visible(f.track, f.screen, "progress") || !this.Visible(f.bar, f.track, "bar")
            return ""
        track := ReadAbsoluteRect(f.track), fill := ReadAbsoluteRect(f.bar)
        if track.w <= 1 || track.h <= 0 || fill.h <= 0 || fill.w < 0 || fill.w > track.w + 1
            return ""
        return Min(100.0, 100.0 * fill.w / track.w)
    }

    ; Only live, direct ImageButton children. A hidden pull can keep a
    ; visible title. The Folder buttonTemplates also contains real titles.
    static Rect(f, b) {
        if !this.Visible(b.addr, f.zone, b.kind, "ImageButton")
            || !this.Visible(b.title, b.addr, "title", "TextLabel")
            || !RegExMatch(Trim(StripGuiMarkup(ReadGuiText(b.title))), "i)^PULL!?$")
            return 0
        z := ReadAbsoluteRect(f.zone), r := ReadAbsoluteRect(b.addr)
        if z.w <= 0 || z.h <= 0 || Min(r.w,r.h) < 6 || r.w > z.w || r.h > z.h
            return 0
        x := r.x + r.w/2, y := r.y + r.h/2
        return x >= z.x && x < z.x+z.w && y >= z.y && y < z.y+z.h ? r : 0
    }

    static Scan() {
        gui := FindPlayerGui()
        if !gui
            return 0
        screens := ReadChildren(gui)
        ; The new minigame is normally the last ScreenGui in PlayerGui.
        loop screens.Length {
            screen := screens[screens.Length-A_Index+1]
            if ReadInstanceName(screen) != "harpoonMinigame" || ReadClassName(screen) != "ScreenGui"
                || !IsReelGuiVisible(screen)
                continue
            zone := FindChildByName(screen, "safezone"), track := FindChildByName(screen, "progress")
            if !zone || !track
                continue
            f := {gui:gui, screen:screen, zone:zone, track:track, bar:FindChildByName(track,"bar"),
                buttons:[], effects:Map()}
            f.percent := this.Progress(f)
            if !IsNumber(f.percent)
                continue
            if f.percent >= 100
                return f
            children := ReadChildren(zone)
            loop children.Length {
                addr := children[children.Length-A_Index+1]
                kind := ReadInstanceName(addr)
                ; A hit effect is evidence only. It is never a target.
                if kind = "hitfx" && this.Visible(addr,zone,"hitfx") {
                    fx := ReadAbsoluteRect(addr)
                    if fx.w > 0 && fx.h > 0
                        f.effects[addr] := fx
                    continue
                }
                if (kind != "pull" && kind != "darkpull") || ReadClassName(addr) != "ImageButton"
                    || !ReadGuiObjectVisible(addr, "ImageButton")
                    continue
                b := {addr:addr, kind:kind, title:FindChildByName(addr,"title")}
                if b.rect := this.Rect(f,b)
                    f.buttons.Push(b)
            }
            return f
        }
        return 0
    }

    ; Moving, replaced and automatically slashed buttons may disappear
    ; between hovering and pressing. Never fall back to a saved position.
    static Confirm(f, b) {
        percent := this.Progress(f)
        if f.HasOwnProp("time") {
            f.confirmPercent := percent
            f.checked := HarpoonLog.Stamp()
        }
        return IsNumber(percent) && percent < 100 ? this.Rect(f,b) : 0
    }
}

; https://fischipedia.org/wiki/Harpoon_Guns#Usage
; https://fischipedia.org/wiki/Cusk-Shot#Ability
; https://fischipedia.org/wiki/Relic_Piercer#Ability
; https://fischipedia.org/wiki/Crystal_Crasher#Ability
class HarpoonGun {
    static idleMs := 60
    static holdMs := 34
    static shrinkRatio := 0.80
    static minDrop := 0.5
    static repeatMs := 90
    static darkMs := 35
    static darkLifetimeMs := 2000
    static briefGapMs := 220
    ; Only these tools require repeated normal pulls. An unknown tool
    ; must never turn a lingering Halibut button into a double click.
    static PullLimit() {
        name := ""
        try name := Trim(RegExReplace(GetEquippedToolName(), "\s+", " "))
        if RegExMatch(name,"i)\bRelic Piercer$")
            return 4
        if RegExMatch(name,"i)\bCrystal Crasher$")
            return 2
        return 1
    }

    screen := 0
    zone := 0
    seen := Map()
    serial := 0
    limit := 1
    lastSingle := 0
    feedback := []
    effects := Map()
    clicks := 0
    progress := ""
    status := "발사 대기"
    nextRead := 0
    nextUi := 0
    trace := 0
    pending := 0
    logError := false

    __New(input) {
        this.input := input
    }

    Current() {
        global Macro
        return Macro.cycleEnabled && Macro.phase = "HARPOON" && Macro.harpoon = this
            && IsHarpoonUseEnabled()
    }

    ; Log toggles must not rearm a button or change the current target.
    SetLog(path := "", reason := "disabled") {
        if path = "" {
            this.Record("Close",reason)
            this.trace := 0
            this.logError := false
        } else if !this.trace && !this.logError
            this.trace := HarpoonLog(path)
    }

    Stop(reason) {
        ; A stop hotkey or OnExit can run inside Tap. Finish the matching
        ; CLICK before closing the log, even if the caller never resumes.
        pt := 0
        try pt := this.input.Release(reason)
        if pt && (dispatch := this.pending) && this.trace {
            dispatch.sent.point := pt
            dispatch.frame.sent := dispatch.sent
            this.Record("Observe",dispatch.frame,this.limit)
        }
        this.SetLog("",reason)
    }

    Record(method, args*) {
        if !this.trace
            return
        try this.trace.%method%(args*)
        catch {
            ; A full or unwritable log folder cannot abort or retry a shot.
            this.logError := true
            this.trace := 0
        }
    }

    Clear(status, reason := "read_error") {
        this.Record("End",reason)
        this.feedback := []
        this.effects.Clear()
        this.seen.Clear()
        this.screen := this.zone := 0
        this.progress := ""
        this.status := status
    }

    ; Keep only this frame's live instances. A newly revealed button may
    ; reuse a hidden object. Ordinary movement does not reset its cooldown.
    Select(f, now) {
        if f.screen != this.screen || f.zone != this.zone {
            this.seen.Clear()
            this.feedback := []
            this.effects.Clear()
            this.clicks := 0
            this.limit := HarpoonGun.PullLimit()
            this.screen := f.screen
            this.zone := f.zone
        }
        this.progress := f.percent
        if f.percent >= 100
            this.lastSingle := 0, this.feedback := []
        live := Map(), normal := 0, dark := 0, darkActive := false
        for b in f.buttons {
            old := this.seen.Get(b.addr,0), last := this.lastSingle
            if !old || old.kind != b.kind {
                ; A redraw can replace the title or drop a sample while
                ; the same just-clicked ImageButton is still on screen.
                if last && b.kind = "pull" && this.limit = 1 && last.addr = b.addr
                    && last.screen = f.screen && last.zone = f.zone && now-last.at < HarpoonGun.briefGapMs
                    && Abs(last.x-b.rect.x) < b.rect.w/2 && Abs(last.y-b.rect.y) < b.rect.h/2
                    old := last.record
                else
                    old := {id:++this.serial, kind:b.kind, first:now, next:now, taps:0, aiming:false,
                        initial:f.percent, peakWidth:b.rect.w}
            }
            ; Measure a missing frame from the last sighting, even when
            ; a clicked button remains animated for a long time.
            if last && last.record = old
                last.at := now, last.x := b.rect.x, last.y := b.rect.y
            b.id := old.id
            live[b.addr] := old
            old.peakWidth := Max(old.peakWidth,b.rect.w)
            if b.kind = "darkpull" {
                ; Cusk-Shot extends the normal button while Dark PULL is active.
                if now-old.first < HarpoonGun.darkLifetimeMs {
                    darkActive := true
                    if !dark && now >= old.next
                        dark := b
                }
            } else if (this.limit > 1 || b.rect.w > old.peakWidth*HarpoonGun.shrinkRatio)
                && now >= old.next && old.taps < this.limit
                && (!normal || old.first < live[normal.addr].first)
                normal := b
        }
        this.seen := live
        this.status := f.percent >= 100 ? "완료" : darkActive ? "DARK PULL"
            : live.Count ? "PULL" : "다음 버튼 대기"
        target := darkActive ? dark : normal
        this.CheckFeedback(f,target,now)
        return target
    }

    ; The next PULL can now be clicked on the same scan that first shows
    ; it. Keep its predecessor for one more response, without delaying input.
    CheckFeedback(f,target,now) {
        oldEffects := this.effects, this.effects := f.effects
        if !this.feedback.Length
            return
        pending := []
        for prev in this.feedback {
            if now-prev.at > 500 || this.limit != 1
                continue
            hit := false
            for addr, r in f.effects {
                if !oldEffects.Has(addr) && Abs(r.x+r.w/2-prev.cx) <= prev.w*0.25
                    && Abs(r.y+r.h/2-prev.cy) <= prev.h*0.25 {
                    oldEffects[addr] := r
                    if f.HasOwnProp("time") {
                        if !f.HasOwnProp("hits")
                            f.hits := []
                        f.hits.Push({id:prev.id, elapsed:now-prev.at, rect:r})
                    }
                    hit := true
                    break
                }
            }
            if hit
                continue
            pending.Push(prev)
            for b in f.buttons {
                if b.id = prev.id && b.rect.w <= prev.w*HarpoonGun.shrinkRatio
                    prev.shrunk := true
            }
            if !prev.next && target && target.kind = "pull" {
                next := this.seen[target.addr]
                if !next.taps && next.first > prev.at
                    prev.next := next
            }
            if !prev.shrunk || prev.loss || !prev.next || prev.next.initial-f.percent < HarpoonGun.minDrop
                continue
            prev.loss := true
            if f.HasOwnProp("time")
                f.loss := {id:prev.id, next:prev.next.id, drop:prev.next.initial-f.percent}
        }
        this.feedback := pending
    }

    ; One live sample per call. Replay tests may supply a virtual clock.
    Tick(now := unset) {
        start := IsSet(now) ? now : ReelClockMs()
        if !this.Current() || start < this.nextRead
            return 0
        if !this.input.Ready() {
            ; Reacquire unpressed buttons without rearming a previous click.
            keep := Map()
            for addr, record in this.seen
                if record.taps || record.kind = "darkpull"
                    keep[addr] := record
            this.seen := keep
            this.feedback := []
            this.Record("End","paused")
            this.status := "Roblox 활성화 대기"
            this.progress := ""
            this.nextRead := start + HarpoonGun.idleMs
            return 0
        }
        f := HarpoonHud.Scan()
        if !f {
            this.Clear("발사 대기","closed")
            this.nextRead := start + HarpoonGun.idleMs
            return 0
        }
        if this.trace
            f.time := HarpoonLog.Stamp()
        if !IsSet(now)
            now := f.HasOwnProp("time") ? f.time.ms : ReelClockMs()
        b := this.Select(f,now)
        if b && this.Current() && this.input.Ready()
            this.Pull(f,b,now)
        if f.HasOwnProp("time")
            this.Record("Observe",f,this.limit)
    }

    Pull(f,b,now) {
        record := this.seen[b.addr]
        aim := this.input.Aim(b.rect)
        if !aim
            return 0
        single := b.kind = "pull" && this.limit = 1
        ; Ordinary PULL confirms the new position and clicks on this same
        ; scan. DARK PULL still has its own initial hover and repeat rules.
        if b.kind = "darkpull" && aim = "moved" && !record.aiming {
            record.aiming := true
            return 0
        }
        fresh := HarpoonHud.Confirm(f,b)
        if !fresh || !this.Current() || !this.input.Ready() {
            if b.kind = "pull" && !record.taps
                this.seen.Delete(b.addr)
            return 0
        }
        if single && fresh.w <= record.peakWidth*HarpoonGun.shrinkRatio
            return 0
        logging := f.HasOwnProp("time")
        if logging {
            sent := {id:b.id, press:record.taps+1, rect:fresh}
            if single
                this.pending := {frame:f, sent:sent}
        }
        try point := this.input.Tap(fresh, logging, single ? HarpoonGun.holdMs : 0)
        finally this.pending := 0
        if !point
            return 0
        record.aiming := false
        if !single
            record.next := now + (b.kind = "darkpull" ? HarpoonGun.darkMs : HarpoonGun.repeatMs)
        record.taps++
        if single {
            this.lastSingle := {addr:b.addr,screen:f.screen,zone:f.zone,at:now,x:fresh.x,y:fresh.y,record:record}
            sentAt := IsObject(point) && point.HasOwnProp("downMs") ? point.downMs : now
            if this.feedback.Length >= 2
                this.feedback.RemoveAt(1)
            this.feedback.Push({id:b.id, at:sentAt, cx:fresh.x+fresh.w/2, cy:fresh.y+fresh.h/2,
                w:fresh.w, h:fresh.h, next:0, shrunk:false, loss:false})
        } else
            this.feedback := []
        this.clicks++
        if logging
            sent.point := point, f.sent := sent
        return 0
    }

    PercentText() => IsNumber(this.progress) ? Format("{:.1f}%", this.progress) : "---"
}
