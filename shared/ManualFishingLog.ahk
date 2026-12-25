; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#Include OppressorHud.ahk
#Include BlackFairyHud.ahk
; A passive session belongs to a particular GUI, never to the macro's
; controller. All input timestamps here are observations at sample time.
class ManualFishingLog {
    sessions := Map()
    count := 0

    __New(file) {
        this.file := file
    }

    static Token(value) => value = "" ? "unknown" : RegExReplace(value, "\s+", "_")

    ; Catch popups and equipment panels are useful in a dump, but must
    ; never turn on button sampling outside a playing minigame.
    static Playable(roots, gui) {
        playing := []
        for root in roots {
            if root.name = "reel" || root.name = "TranquilityRodRhythmGame" || root.name = "harpoonMinigame"
                || IsLikelyWindowUseGuiName(root.name)
                playing.Push(root)
            else if RegExMatch(root.name, "i)^shake(?:ui|gui)?\z") {
                ; The screen can linger after its last button is gone.
                try {
                    if FishingHud.ShakeButton(gui, root.addr)
                        playing.Push(root)
                }
            }
        }
        return playing
    }

    static Time() => FormatTime(, "yyyy-MM-dd HH:mm:ss.") SubStr(A_MSec+1000, 2, 3)

    Start(root, ctx, now, rod) {
        this.count++
        s := {number:this.count, start:now, name:root.name, rod:rod, ctx:ctx, left:-1, right:-1,
            samples:0, nextStats:0, lastProgress:"", lastLine:"", lastAt:0, stats:""}
        if ctx
            s.observation := ActiveReel()
        this.sessions[root.addr] := s
        this.file.Append(ManualFishingLog.Time() " event=START source=manual session=" s.number
            " gui=" s.name " rod=" ManualFishingLog.Token(rod) "`r`n", now, true)
        return s
    }

    End(addr, now, reason) {
        s := this.sessions.Delete(addr)
        text := ManualFishingLog.Time() " event=END session=" s.number " reason=" reason
            . " durationMs=" Round(now-s.start) " samples=" s.samples
            . " lastProgress=" (IsNumber(s.lastProgress) ? Format("{:.2f}", s.lastProgress) : "unknown")
        this.file.Append(text "`r`n", now, true)
    }

    ; Use only the project's existing, validated reel observation. A failed
    ; refresh clears every field, even if a previous fish was identified.
    static Stats(s, now) {
        if now < s.nextStats
            return s.stats
        s.nextStats := now+100
        fish := s.observation.Refresh(s.ctx)
        s.stats := " species=" (fish ? this.Token(fish.species) : "unknown")
            . " liveResilience=" (fish && fish.matches >= 2 ? ActiveReel.Decimal(fish.points) : "unknown")
        if fish {
            if fish.mutation != ""
                s.stats .= " mutation=" this.Token(fish.mutation)
            if IsNumber(fish.kg)
                s.stats .= " kg=" ActiveReel.Decimal(fish.kg)
        }
        return s.stats
    }

    static ReelFields(s, c, now) {
        ctx := s.ctx
        progress := ctx.progressBar ? ReadProgressBarPercent(ctx.progressBar) : ""
        if IsNumber(progress)
            s.lastProgress := progress
        fields := Format(" geom=ok trackW={:.2f} barW={:.5f} rectBarN={:.5f} rectFishN={:.5f} rectErr={:+.5f} rectInside={}",
            c.track.w, c.width, c.bar, c.fish, c.fish-c.bar, Abs(c.fish-c.bar) <= c.width/2 ? 1 : 0)
        fields .= " progress=" (IsNumber(progress) ? Format("{:.2f}", progress) : "unknown")
        if IsHalibutHarpoonRodText(s.rod) {
            x := GetHalibutWarningCenter(ctx.bar)
            fields .= " warn=" (IsNumber(x) ? Format("{:.5f}", x) : "-")
        } else if IsNoiseformRodText(s.rod) {
            if !s.HasOwnProp("beam")
                s.beam := NoiseformBeam()
            frame := s.beam.Sample(ctx.bar, c.track, now)
            if frame {
                fields .= " laser=" (frame.laser ? 1 : 0) " flash=" frame.flash " zones=" frame.zones.Length
                for i, zone in frame.zones
                    if zone.HasOwnProp("x")
                        fields .= Format(" zone{}={:.5f},{:.5f}", i, zone.x, 2*zone.half)
            }
        } else if OppressorHud.Matches(s.rod) {
            if !s.HasOwnProp("parry")
                s.parry := OppressorHud()
            marker := s.parry.Sample(ctx.bar, c.track, now)
            if marker
                fields .= Format(" landing={} targetX={:.5f} shotGap={:.3f} parryReady={}",
                    marker.phase, marker.x, marker.gap, marker.ready ? 1 : 0)
            if s.parry.outcome != ""
                fields .= " parryResult=" s.parry.outcome
        } else if BlackFairyHud.Matches(s.rod) {
            if !s.HasOwnProp("fairy")
                s.fairy := BlackFairyHud()
            if marker := s.fairy.Sample(ctx.bar,c.track,now)
                fields .= Format(" fairyOffset={:+.5f} fairyDxPx={:+.1f}",marker.offset,marker.dx)
        }
        return fields this.Stats(s, now)
    }

    Observe(roots, now, rod, left, right, rodState := "unknown") {
        seen := Map()
        for root in roots {
            addr := root.addr
            ctx := 0, sample := 0
            if root.name = "reel" {
                ; Reels can close between discovery and the first sample.
                ; A torn frame must not disable recording for the next cast.
                try {
                    ctx := BuildReelContext(addr)
                    if !ctx || !ctx.fish || !ctx.playerbar || !(sample := ReadReelCenters(ctx))
                        continue
                } catch {
                    continue
                }
            }
            seen[addr] := true
            s := this.sessions.Get(addr, 0)
            if s && (s.name != root.name || (ctx && (s.ctx.bar != ctx.bar
                || s.ctx.fish != ctx.fish || s.ctx.playerbar != ctx.playerbar))) {
                this.End(addr, now, "replaced")
                s := 0
            }
            if !s
                s := this.Start(root, ctx, now, rod)
            s.ctx := ctx
            if rod != ""
                s.rod := rod
            try data := ctx ? ManualFishingLog.ReelFields(s, sample, now) : " geom=unavailable"
            catch
                data := " geom=unavailable"
            data .= " rodState=" rodState
            elapsed := now-s.start
            edge := s.left != -1 && s.left != left ? Format("{:.3f}:{}", elapsed, left ? "D" : "U") : "-"
            ; Do not spam duplicate display frames. Preserve transitions and
            ; at least one stationary sample per 50 ms for offline replay.
            if s.left = left && s.right = right && data == s.lastLine && now-s.lastAt < 50
                continue
            line := ManualFishingLog.Time() " event=SAMPLE source=manual session=" s.number " gui=" s.name
                . " rod=" ManualFishingLog.Token(s.rod) Format(" inputMs={:.3f} atMs={:.3f}", elapsed, now)
                . " held=" left " rightHeld=" right " inputEvents=" edge data
            this.file.Append(line "`r`n", now)
            s.samples++, s.lastLine := data, s.lastAt := now, s.left := left, s.right := right
        }
        for addr in this.sessions.Clone()
            if !seen.Has(addr)
                this.End(addr, now, "gui_closed")
    }

    Gap(now, reason) {
        for addr in this.sessions.Clone()
            this.End(addr, now, reason)
    }

    Stop(now, reason) {
        this.Gap(now, reason)
        this.file.Close()
    }
}
