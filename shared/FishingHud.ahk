; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#Include RodState.ahk

; One snapshot for each cast tick, shared with the totem/buff boundary.
; Only a visible, playable GUI can select a minigame or authorize Enter.
class FishingHud {
    ready := false
    phase := ""
    button := 0
    context := 0
    incomplete := false
    closing := false
    waiting := false
    static transitionMs := 300

    static ShakeButton(gui, screen) {
        zone := FindChildByName(screen, "safezone")
        if !zone || ReadClassName(zone) != "Frame" || !ReadGuiObjectVisible(zone)
            return 0
        ; A replaced button can coexist with its hidden predecessor.
        for addr in ReadChildren(zone) {
            if ReadInstanceName(addr) != "default" || ReadClassName(addr) != "ImageButton"
                continue
            title := FindChildByName(addr, "title")
            if !title || ReadClassName(title) != "TextLabel"
                continue
            b := {gui:gui, screen:screen, zone:zone, addr:addr, title:title}
            if this.CanShake(b)
                return b
        }
        return 0
    }

    ; Recheck immediately before input. A disappearing button must not send
    ; Enter to the next UI, even if it was present at the start of the tick.
    static CanShake(b) {
        try {
            if !b || ReadParent(b.screen) != b.gui || ReadParent(b.zone) != b.screen
                || ReadParent(b.addr) != b.zone || ReadParent(b.title) != b.addr
                || !IsReelGuiVisible(b.screen) || !ReadGuiObjectVisible(b.zone)
                || !ReadGuiObjectVisible(b.addr) || !ReadGuiObjectVisible(b.title)
                || Trim(ReadGuiText(b.title)) != "SHAKE"
                return false
            z := ReadAbsoluteRect(b.zone), r := ReadAbsoluteRect(b.addr)
            return z.w > 0 && z.h > 0 && r.w > 0 && r.h > 0
                && r.x < z.x+z.w && r.x+r.w > z.x && r.y < z.y+z.h && r.y+r.h > z.y
        } catch {
            return false
        }
    }

    static ActiveBar(ctx) {
        return ctx && ctx.fish && ctx.playerbar && ReadParent(ctx.bar) = ctx.reel
            && ReadParent(ctx.fish) = ctx.bar && ReadParent(ctx.playerbar) = ctx.bar
            && ReadReelCenters(ctx)
    }

    ; At startup the previous reel may still be drawn for ~0.8 seconds
    ; after state returns to 3. Never join and count that completed catch.
    static Closing(progress, code) {
        return IsNumber(progress) && (progress >= ReelCompletionThreshold() || (code = 9 && progress >= 99.5))
    }

    static Scan(rod, code, normal, reelOnly := false, skipFull := false) {
        hud := FishingHud()
        try {
            gui := FindPlayerGui()
            if !gui
                return hud
            children := ReadChildren(gui)
            if !children.Length
                return hud
            ; New ScreenGuis usually appear at the end. A real reel always
            ; wins over a SHAKE button, regardless of their order.
            loop children.Length {
                screen := children[children.Length-A_Index+1]
                name := ReadInstanceName(screen)
                if name != "reel" && (reelOnly || (name != "shakeui" && name != "TranquilityRodRhythmGame"))
                    continue
                if ReadClassName(screen) != "ScreenGui" || ReadParent(screen) != gui || !IsReelGuiVisible(screen)
                    continue
                if name = "shakeui" {
                    if !hud.button
                        hud.button := this.ShakeButton(gui, screen)
                    if !hud.button
                        hud.incomplete := true
                    continue
                }
                if name = "TranquilityRodRhythmGame" {
                    if IsTranquilityRodText(rod) && (root := GetTranquilityRoot(screen))
                        && (lanes := GetTranquilityLaneContainer(root)) && ReadGuiObjectVisible(lanes) {
                        hud.phase := "TRANQUILITY"
                        break
                    }
                    continue
                }
                if IsTranquilityRodText(rod)
                    continue
                ctx := BuildReelContext(screen)
                if IsLullabyRodText(rod) && IsMetronomeActive() {
                    hud.phase := "LULLABY"
                    break
                }
                if !this.ActiveBar(ctx) {
                    hud.incomplete := true
                    continue
                }
                if skipFull && ReadReelCompletionPercent(ctx) >= 99.7
                    continue
                if normal && this.Closing(ReadReelCompletionPercent(ctx), code) {
                    hud.closing := true
                    continue
                }
                ctx.gui := gui
                hud.context := ctx
                hud.phase := IsBellonaRodText(rod) ? "BELLONA" : IsLullabyRodText(rod) ? "LULLABY" : "FISHING"
                break
            }
            if !hud.phase && hud.button
                hud.phase := "SHAKE"
            hud.ready := true
        } catch {
            ; Never act on half a snapshot.
            return FishingHud()
        }
        return hud
    }

    ; Do not keep extending the deadline on each poll of a stuck signal.
    Guard(code, since, now) {
        if this.phase || (!this.incomplete && !RodState.InTransition(code))
            return 0
        if !since
            since := now
        this.waiting := now-since < FishingHud.transitionMs
        return since
    }

    Busy() => !this.ready || this.phase != "" || this.closing || this.waiting
}

; Reuse the exact entry checks when a cached bar disappears. A live stream
; must still be able to observe its last frame at 100%.
FindActiveReelContext(skipFull := false) => FishingHud.Scan("", 0, false, true, skipFull).context

ReadReelCenters(ctx) {
    try {
        ; Parent visibility does not propagate to a child's Visible property.
        ; Check all three objects, including cached frames on every reel poll.
        if !ReadGuiObjectVisible(ctx.bar, "Frame") || !ReadGuiObjectVisible(ctx.playerbar, "Frame")
            || !ReadGuiObjectVisible(ctx.fish, "Frame")
            return 0
        track := ReadAbsoluteRect(ctx.bar)
        bar := ReadAbsoluteRect(ctx.playerbar)
        fish := ReadAbsoluteRect(ctx.fish)
        if (track.w <= 0 || bar.w <= 0 || fish.w <= 0 || bar.w > track.w || fish.w > track.w
            || track.h <= 0 || bar.h <= 0 || fish.h <= 0
            || bar.x+bar.w < track.x || bar.x > track.x+track.w
            || fish.x+fish.w < track.x || fish.x > track.x+track.w)
            return 0
        return {barAddr: ctx.playerbar, fishAddr: ctx.fish, track: track, fishHalf: fish.w/(2*track.w),
            bar: (bar.x+bar.w/2-track.x)/track.w,
            fish: (fish.x+fish.w/2-track.x)/track.w, width: bar.w/track.w}
    } catch {
        return 0
    }
}

; Use the same unrounded threshold on mid-cast entry and in the active loop.
ReelCompletionThreshold() {
    global MAIN, Controller
    return Controller is NormalFishingController && Controller.useOrdinaryPreset
        ? NormalFishingController.completePercent : MAIN["completion_threshold"] + 0.0
}

ReadCastHud() {
    global Macro, ROD, Controller
    code := Macro.rodState.Sample()
    hud := FishingHud.Scan(ROD, code, Controller is NormalFishingController)
    Macro.castGuardAt := hud.Guard(code, Macro.castGuardAt, A_TickCount)
    return hud
}

; CASTING = preparing/charging. CASTED = released, waiting for UI.
; SHAKE is only true for a tick with the real on-screen button.
UpdateCastPhase(hud := 0) {
    global Macro, MAIN, Controller
    owner := Controller
    if !hud
        hud := ReadCastHud()
    if !Macro.cycleEnabled || Controller != owner
        || (Macro.phase != "CASTING" && Macro.phase != "CASTED" && Macro.phase != "SHAKE")
        return
    if !hud.ready {
        ReleaseMouse(true)
        if Macro.phase = "SHAKE"
            Macro.phase := "CASTED"
        return
    }
    if TrySyncIntoActiveCatchPhase(hud)
        return

    now := A_TickCount
    Macro.progressPercent := ""
    if !Macro.castStartedAt
        Macro.castStartedAt := now

    if hud.phase = "SHAKE" || Macro.phase != "CASTING" {
        ReleaseMouse(true)
        Macro.powerPercent := ""
        if !Macro.castReleasedAt
            Macro.castReleasedAt := now
        Macro.phase := hud.phase = "SHAKE" ? "SHAKE" : "CASTED"
        if now - Macro.castReleasedAt >= Macro.castWaitTimeoutMs && !hud.waiting {
            HandleCastTimeout()
            return
        }
        if Macro.phase != "SHAKE" || now - Macro.castReleasedAt < MAIN["post_cast_delay_ms"]
            || (Macro.lastShakedAt && now - Macro.lastShakedAt < Macro.shakingIntervalMs)
            return
        ; Focus, parent links and visibility can change during a tick.
        if !FishingHud.CanShake(hud.button) {
            if Macro.cycleEnabled && Controller = owner && Macro.phase = "SHAKE"
                Macro.phase := "CASTED"
            return
        }
        if Macro.cycleEnabled && Controller = owner && Macro.phase = "SHAKE" && SendShakeInput()
            Macro.lastShakedAt := A_TickCount
        return
    }

    elapsed := now - Macro.castStartedAt
    if elapsed >= Macro.castWaitTimeoutMs && !hud.waiting {
        HandleCastTimeout()
        return
    }
    if hud.closing {
        ReleaseMouse(true)
        return
    }
    if (hud.waiting && !Macro.isHolding) || elapsed < GetCycleStartDelayMs()
        return

    EnsureFishingCursorCentered()
    resolved := ResolvePowerBarPath()
    if !Macro.cycleEnabled || Controller != owner || Macro.phase != "CASTING"
        return
    if !resolved.bar {
        Macro.powerPercent := "---"
        ; A missing power bar is never evidence of an active SHAKE button.
        ; Bound a blind hold, then wait silently for a real GUI or timeout.
        if elapsed >= 2500 {
            ReleaseMouse(true)
            Macro.castReleasedAt := A_TickCount
            Macro.phase := "CASTED"
        } else if !hud.waiting
            HoldMouse()
        return
    }

    HoldMouse()
    Macro.castBarSeen := true
    percent := ReadPowerBarPercent(resolved.bar)
    Macro.powerPercent := Format("{:.1f}", percent)
    if percent >= Macro.castThreshold {
        ReleaseMouse()
        Macro.castReleasedAt := A_TickCount
        Macro.phase := "CASTED"
    }
}

; A rod value cannot select a controller. Only the HUD can join a catch.
TrySyncIntoActiveCatchPhase(hud) {
    global Macro, Controller
    if !hud.ready || hud.phase = "" || hud.phase = "SHAKE"
        return false
    ReleaseMouse(true)
    ReleaseRightMouse(true)
    PrepareCatchPhaseEntry()
    Macro.phase := hud.phase
    if Controller is NormalFishingController && !Macro.reelObservation
        Macro.reelObservation := ActiveReel()
    return true
}
