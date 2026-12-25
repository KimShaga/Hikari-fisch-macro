; SPDX-License-Identifier: AGPL-3.0-only
; Developer options. Both views use the same GUI tree, with one file per click.
DumpPlayerGuiDebug(*) => GuiDump.Save(false)
DumpFishingGuiDebug(*) => GuiDump.Save(true)

class GuiDump {
    static Save(fishingOnly) {
        static busy := false
        if busy
            return
        busy := true
        title := fishingOnly ? "낚시 GUI 덤프" : "PlayerGui 덤프"
        try {
            path := this.Capture(fishingOnly)
            try A_Clipboard := path
            try Run('notepad.exe "' path '"')
            ShowWindowsNotification(title, "저장 완료`n" path)
        } catch as err {
            ShowWindowsNotification(title " 실패", err.Message)
        } finally {
            busy := false
        }
    }

    static Capture(fishingOnly) {
        global APPDATA_DIR
        if !IsMemoryReady() || !IsInFischGame()
            throw Error("Roblox에서 Fisch에 접속한 뒤 다시 시도하세요.")
        playerGui := FindPlayerGui()
        if !playerGui
            throw Error("PlayerGui를 찾을 수 없습니다.")

        roots := fishingOnly ? this.FishingRoots(playerGui) : [{addr: playerGui, name: "PlayerGui"}]
        if !roots.Length
            throw Error("낚시 화면이 보일 때 다시 시도하세요.")

        path := APPDATA_DIR (fishingOnly ? "\fishing-gui-dump.txt" : "\playergui-dump.txt")
        ; Replace the previous report only after a complete write.
        tempPath := path "." A_TickCount ".tmp"
        out := FileOpen(tempPath, "w", "UTF-8")
        try {
            try this.WriteReport(roots, fishingOnly, out)
            finally
                out.Close()
            FileMove(tempPath, path, 1)
        } catch as err {
            try FileDelete(tempPath)
            throw err
        }
        return path
    }

    static WriteReport(roots, fishingOnly, out, snapshot := 0) {
        global ROD, g_MousePosMarks
        out.WriteLine("=== " (fishingOnly ? "Fishing GUI" : "PlayerGui") " dump " A_Now " ===")
        if fishingOnly
            out.WriteLine("ROD=" (IsSet(ROD) ? ROD : "?"))
        for index, root in roots {
            label := fishingOnly ? "PlayerGui/" root.name " (#" index ")" : "PlayerGui"
            out.WriteLine("`n========== " label " ==========")
            if fishingOnly && root.name = "reel" {
                try this.ReelDetails(root.addr, out)
                catch as err
                    out.WriteLine("[Reel] " err.Message)
            }
            this.WriteTree(root.addr, out, snapshot)
        }
        if !fishingOnly && IsSet(g_MousePosMarks) && g_MousePosMarks.Length {
            for line in FormatMousePosMarksForDump()
                out.WriteLine(line)
        }
        out.WriteLine("[DUMP COMPLETE] " A_Now)
    }

    static FishingRoots(playerGui) {
        static panels := "i)^(?:reel|harpoonMinigame|shake(?:ui|gui)?|fishing(?:ui|gui)?|fishpopup|catchinfo|catchui|TranquilityRodRhythmGame|(?:Oppressor|Parry)(?:ui|gui)?)\z"
        ; Bellona can have two distinct ScreenGuis both named "reel".
        roots := []
        for child in ReadChildren(playerGui) {
            try {
                name := ReadInstanceName(child)
                if !RegExMatch(name, panels) && !IsLikelyWindowUseGuiName(name)
                    continue
                if ReadClassName(child) = "ScreenGui" && !IsWindowUseScreenGuiEnabled(child)
                    continue
                roots.Push({addr: child, name: name})
            }
        }
        return roots
    }

    ; Stream one line per instance. Preserve sibling order and isolate stale
    ; children so a closing window cannot hide every tree that follows it.
    static WriteTree(root, out, snapshot := 0) {
        stack := [[root, "", 0]], seen := Map()
        while stack.Length {
            item := stack.Pop(), addr := item[1], indent := item[2]
            if !addr || seen.Has(addr)
                continue
            seen[addr] := true
            try {
                node := this.ReadNode(addr)
                if snapshot
                    snapshot.Add(addr, item[3], node)
                if out
                    out.WriteLine(indent (snapshot ? "#" node.id " " : "") this.Describe(node))
            } catch as err {
                if snapshot
                    throw err
                out.WriteLine(indent "[READ ERROR] " err.Message)
            }
            try children := ReadChildren(addr)
            catch as err {
                if snapshot
                    throw err
                out.WriteLine(indent "  [CHILDREN ERROR] " err.Message)
                continue
            }
            loop children.Length
                stack.Push([children[children.Length-A_Index+1], out ? indent "  " : "", addr])
            if !Mod(seen.Count, 500)
                Sleep(-1)
        }
    }

    ; Read once so the first dump and the comparison baseline describe the
    ; same frame, even when a short-lived warning changes during a write.
    static ReadNode(addr) {
        cls := ReadClassName(addr)
        node := {cls: cls, name: ReadInstanceName(addr), state: "", rect: 0, text: "", img: ""}
        if cls = "ScreenGui" {
            try node.state := IsWindowUseScreenGuiEnabled(addr) ? "enabled" : "disabled"
        } else if cls = "Frame" || cls = "ScrollingFrame" || cls = "CanvasGroup"
            || cls = "ViewportFrame" || cls = "VideoFrame" || cls = "TextBox"
            || cls = "TextLabel" || cls = "TextButton" || cls = "ImageLabel" || cls = "ImageButton" {
            try node.rect := ReadAbsoluteRect(addr)
            try node.state := ReadGuiObjectVisible(addr) ? "vis" : "hid"
            ; Include the TextBox layout without exporting typed input.
            if cls = "TextLabel" || cls = "TextButton" {
                try node.text := RegExReplace(ReadGuiText(addr), "[\r\n\t]+", " ")
            } else if cls = "ImageLabel" || cls = "ImageButton" {
                try node.img := ReadGuiImage(addr)
            }
        }
        return node
    }

    static Describe(node) {
        line := "[" node.cls "] " node.name
        if (r := node.rect)
            line .= Format(" {}x{} @({},{})", Round(r.w), Round(r.h), Round(r.x), Round(r.y))
        if node.state != ""
            line .= " " node.state
        if node.text != ""
            line .= ' text="' node.text '"'
        if node.img != ""
            line .= " img=" node.img
        if node.HasOwnProp("tint") && node.tint != ""
            line .= " bg=" node.tint
        return line
    }

    ; Keep the useful parts of the old Halibut and Stellarwave reports next
    ; to their own reel, without changing the controller's current bar cache.
    static ReelDetails(reel, out) {
        ctx := BuildReelContext(reel)
        if !ctx
            return
        warnX := GetHalibutWarningCenter(ctx.bar)
        out.WriteLine("warnCenterX=" (IsNumber(warnX) ? Format("{:.5f}", warnX) : "(none)"))
        if ctx.fish {
            pos := ReadFramePosition(ctx.fish), size := ReadFrameSize(ctx.fish)
            out.WriteLine(Format("fishCenterX={:.4f}", pos.X + size.X/2))
        }
        if ctx.playerbar {
            pos := ReadFramePosition(ctx.playerbar), size := ReadFrameSize(ctx.playerbar)
            out.WriteLine(Format("playerbar L={:.4f} W={:.4f}", pos.X, size.X))
        }
        signbar := GetStellarwaveSignbar(reel)
        container := GetStellarwaveSignContainer(ctx.bar)
        if !signbar && !container
            return
        tops := CollectStellarwaveTopSigns(signbar)
        bottoms := CollectStellarwaveBottomButtons(container)
        pairs := GetStellarwaveTopToBottomMap()
        filled := CountStellarwaveFilledStars(tops)
        out.WriteLine("Stellarwave filledPrefix=" filled)
        for i, sign in tops {
            want := pairs.Get(sign.img, "?")
            state := sign.filled ? "done" : (bottoms.Has(want) ? "OK" : "MISS")
            out.WriteLine(Format("  T{:02d} img={} x={} → {} [{}]{}", i, sign.img, Round(sign.x),
                want, state, i = filled+1 ? " <<NEXT>>" : ""))
        }
    }
}
