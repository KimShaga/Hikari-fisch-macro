; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
#Include DeepFishingDump.ahk
#Include ManualFishingLog.ahk

; One optional, read-only timer for both views. Runs independently of
; MacroLoop (including when idle). Never starts a controller or sends input.
class FishingRecorder {
    manual := 0
    deep := 0
    busy := false
    gui := 0
    pid := 0
    nextUI := 0
    lastDeep := ""
    static periodMs := 10

    __New(onChange := 0, stateReader := 0) {
        this.onChange := onChange
        this.stateReader := stateReader
        this.timer := ObjBindMethod(this, "Poll")
    }

    Configure() {
        SetTimer(this.timer, this.manual || this.deep ? FishingRecorder.periodMs : 0)
        if this.manual || this.deep
            this.Poll()
        this.Notify()
    }

    Notify() {
        if this.onChange
            this.onChange.Call()
    }

    SetManual(enabled) {
        global APPDATA_DIR
        if enabled && !this.manual
            this.manual := ManualFishingLog(FishingTraceFile(APPDATA_DIR "\manual-fishing.log"))
        else if !enabled && this.manual
            this.StopOne("manual", "disabled")
        this.Configure()
    }

    ToggleDeep(*) {
        global APPDATA_DIR, g_DeepReelRecorder
        if this.deep
            this.StopOne("deep", "stopped")
        else {
            this.lastDeep := ""
            stem := APPDATA_DIR "\fishing-deep-" A_Now "-" A_TickCount
            path := stem ".log"
            while FileExist(path)
                path := stem "-" A_Index ".log"
            this.deep := DeepFishingDump(FishingTraceFile(path), ReelClockMs())
            g_DeepReelRecorder := this
        }
        this.Configure()
    }

    StopOne(which, reason) {
        global g_DeepReelRecorder
        logger := this.%which%
        if !logger
            return
        this.%which% := 0
        if which = "deep" && IsSet(g_DeepReelRecorder) && g_DeepReelRecorder = this
            g_DeepReelRecorder := 0
        try {
            logger.Stop(ReelClockMs(), reason)
            if which = "deep" && logger.takes {
                this.lastDeep := logger.file.path
                if reason = "stopped"
                    ShowWindowsNotification("딥 덤프 저장 완료", this.lastDeep)
            }
        } catch as err {
            ShowWindowsNotification("낚시 기록 저장 실패", err.Message)
        }
    }

    Shutdown(*) {
        SetTimer(this.timer, 0)
        this.StopOne("manual", "exit")
        this.StopOne("deep", "exit")
    }

    Status() {
        if !this.deep
            return this.lastDeep != "" ? "저장 완료 · 로그 폴더에서 확인하세요." : "첫 화면과 이후 변경 사항을 기록합니다."
        if this.deep.missed >= 10
            return "낚시 화면 다시 확인 중"
        if !this.deep.previous.Count
            return "낚시 화면 대기 중"
        return "기록 중 · 화면 " this.deep.takes "회 · 변화 " this.deep.events "건"
    }

    static MacroIdle() {
        global Macro
        return !Macro.cycleEnabled && Macro.phase = "OFF" && !Macro.reelSession
            && !Macro.isHolding && !Macro.isHoldingRight
    }

    Foreground() {
        global RBLX_PID
        return RBLX_PID && WinActive("ahk_pid " RBLX_PID)
    }

    Buttons() => [GetKeyState("LButton", "P") ? 1 : 0, GetKeyState("RButton", "P") ? 1 : 0]

    ; Errors in one file must not disable the other or escape into the app.
    Failed(which, err) {
        this.StopOne(which, "error")
        ShowWindowsNotification((which = "manual" ? "직접 낚시 로그" : "딥 덤프") " 중지", err.Message)
        this.Configure()
    }

    Gap(now, reason) {
        for which in ["manual","deep"] {
            if logger := this.%which% {
                try logger.Gap(now, reason)
                catch as err
                    this.Failed(which, err)
            }
        }
        this.gui := this.pid := 0
        if this.stateReader
            this.stateReader.Reset()
    }

    Poll(fromReel := false) {
        global RBLX_PID, ROD, Macro
        ; The live reel pumps its own observer. Never run a second scan
        ; from the timer while that loop owns the HUD.
        if !fromReel && this.deep && Macro.reelSession
            return
        if this.busy || !(this.manual || this.deep)
            return
        this.busy := true
        now := ReelClockMs()
        try {
            if this.manual && (!FishingRecorder.MacroIdle() || !this.Foreground()) {
                try this.manual.Gap(now, FishingRecorder.MacroIdle() ? "focus" : "macro")
                catch as err
                    this.Failed("manual", err)
                if !this.deep
                    return
            }
            if !IsMemoryReady() || !IsInFischGame() || !(gui := FindPlayerGui())
                return this.Gap(now, "disconnected")
            if this.gui && (this.gui != gui || this.pid != RBLX_PID)
                this.Gap(now, "reconnected")
            this.gui := gui, this.pid := RBLX_PID
            roots := GuiDump.FishingRoots(gui)
            code := roots.Length && this.stateReader ? this.stateReader.Sample() : 0
            rodState := code ? code : "unknown"
            if this.manual && FishingRecorder.MacroIdle() && this.Foreground() {
                try {
                    playing := ManualFishingLog.Playable(roots, gui)
                    if playing.Length {
                        buttons := this.Buttons()
                        if this.manual && FishingRecorder.MacroIdle() && this.Foreground()
                            this.manual.Observe(playing, ReelClockMs(), ROD, buttons[1], buttons[2], rodState)
                    } else
                        this.manual.Gap(now, "gui_closed")
                } catch as err {
                    this.Failed("manual", err)
                }
            }
            if this.deep {
                try {
                    trialRod := Macro.HasOwnProp("terminus") && Macro.terminus && Macro.terminus.HasOwnProp("rod")
                        ? Macro.terminus.rod : ""
                    rod := trialRod != "" ? trialRod : IsSet(ROD) ? ROD : ""
                    oppressor := OppressorHud.Matches(rod)
                    fairy := BlackFairyHud.Matches(rod)
                    right := (oppressor || fairy) && roots.Length && this.Foreground() ? this.Buttons()[2] : -1
                    this.deep.Observe(roots, ReelClockMs(), FishingRecorder.MacroIdle() ? "manual" : "macro",
                        rodState, oppressor, right, fairy)
                }
                catch as err
                    this.Failed("deep", err)
            }
        } catch {
            this.Gap(now, "unavailable")
        } finally {
            this.busy := false
            if this.deep && now >= this.nextUI {
                this.nextUI := now + 200
                this.Notify()
            }
        }
    }
}
