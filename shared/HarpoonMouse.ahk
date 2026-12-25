; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0

; Own neither the camera nor the initial shot. Do not activate windows,
; hold a button between ticks, or send a click while the player is firing.
class HarpoonMouse {
    held := 0
    __New() {
        global H_PROCESS, RBLX_PID
        this.process := H_PROCESS
        this.pid := RBLX_PID
        this.hwnd := 0
    }

    Attached() {
        global H_PROCESS, RBLX_PID
        return this.process && this.process = H_PROCESS && this.pid && this.pid = RBLX_PID
    }

    Ready() {
        global Macro, OFFSETS, g_GuiSizing
        if !Macro.harpoon || Macro.harpoon.input != this || !Macro.harpoon.Current()
            || !this.Attached() || (IsSet(g_GuiSizing) && g_GuiSizing)
            || !OFFSETS.Has("ScreenGuiEnabled") || !OFFSETS.Has("FrameVisible")
            || GetKeyState("LButton","P")
            return false
        ; Reuse only the active, PID-verified game window. Resolving the
        ; process by name on each pre-click check can cost several frames.
        if this.hwnd && WinActive("ahk_id " this.hwnd)
            return WinGetPID("ahk_id " this.hwnd) = this.pid
        hwnd := GetRobloxGameHwnd()
        if !hwnd || !WinActive("ahk_id " hwnd) || WinGetPID("ahk_id " hwnd) != this.pid
            return false
        this.hwnd := hwnd
        return true
    }

    Point(rect) {
        if !GetRobloxClientScreenRect(&l, &t, &w, &h, this.hwnd)
            return 0
        return HarpoonMouse.Project(rect,l,t,w,h,GetViewportDimensions())
    }

    static Project(rect, l, t, w, h, vp) {
        pt := GuiRectCenterToScreen(rect,l,t,w,h,vp)
        if !pt
            return 0
        scale := vp.w > 1 && vp.h > 1 ? Min(w/vp.w,h/vp.h) : 1
        pt.radius := 0.30 * Min(rect.w,rect.h) * scale
        pt.room := Min(pt.radius,pt.x-l,l+w-1-pt.x,pt.y-t,t+h-1-pt.y)
        return pt
    }

    Inside(pt) {
        MouseGetPos(&x,&y,&under)
        pt.cursorX := x, pt.cursorY := y
        return under = this.hwnd && HarpoonMouse.Contains(pt,x,y)
    }

    static Contains(pt, x, y) {
        return (x-pt.x)**2 + (y-pt.y)**2 <= pt.radius**2
    }

    Aim(rect) {
        pt := this.Point(rect)
        if !pt
            return false
        previous := A_CoordModeMouse
        CoordMode("Mouse","Screen")
        try {
            if this.Inside(pt)
                return "ready"
            if !this.Ready()
                return false
            this.MoveTo(pt.x,pt.y)
            return "moved"
        } finally {
            CoordMode("Mouse",previous)
        }
    }

    ; Same three positions as FastScreenClick and TreasureSpamClick.
    ; Send actual signed motion, not three absolute jumps that may be
    ; combined into one WM_MOUSEMOVE ending where the cursor started.
    ; https://learn.microsoft.com/windows/win32/api/winuser/ns-winuser-mouseinput
    static MotionPacket(dx,dy) {
        ; INPUT_MOUSE = 0. The union begins after the aligned type field.
        packet := Buffer(A_PtrSize = 8 ? 40 : 28,0)
        NumPut("Int",dx,"Int",dy,"UInt",0,"UInt",0x2001,packet,A_PtrSize)
        return packet  ; MOVE | MOVE_NOCOALESCE, no button flags
    }

    SendMotion(packet) {
        return DllCall("user32\SendInput","UInt",1,"Ptr",packet,"Int",packet.Size,"UInt") = 1
    }

    MoveTo(x,y) => MouseMove(x,y,0)

    Refresh(pt) {
        if !this.Inside(pt) || !this.Ready()
            return false
        pt.hoverMoves := 0, pt.hoverChanges := 0
        ; Do not correct an off-target or obscured position. A small target
        ; near a client edge may have room for only one pixel of motion.
        if pt.room < 1
            return false
        if pt.cursorX != pt.x || pt.cursorY != pt.y {
            this.MoveTo(pt.x,pt.y)
            if !this.Inside(pt) || !this.Ready()
                return false
        }
        ; Newly spawned buttons can be only 20 px wide. Scale the motion
        ; down while keeping the relative updates on the first scan.
        path := pt.room >= 8 ? [[2,0],[-1,1],[0,0]] : [[1,0],[0,1],[0,0]]
        for offset in path {
            x := pt.x+offset[1], y := pt.y+offset[2]
            ox := pt.cursorX, oy := pt.cursorY
            if x = ox && y = oy
                continue
            ; Pointer speed can change the actual delta. Re-read it after
            ; each move rather than assuming a fixed distance in pixels.
            if !this.Ready()
                return false
            if pt.room >= 4 && Abs(x-ox) <= 4 && Abs(y-oy) <= 4 {
                if !this.SendMotion(HarpoonMouse.MotionPacket(x-ox,y-oy))
                    return false
                pt.hoverMoves++
                if !this.Inside(pt) || !this.Ready()
                    return false
            }
            if pt.cursorX != x || pt.cursorY != y {
                this.MoveTo(x,y)
                if !this.Inside(pt) || !this.Ready()
                    return false
            }
            if pt.cursorX != ox || pt.cursorY != oy
                pt.hoverChanges++
        }
        return pt.hoverChanges >= 2 && Abs(pt.cursorX-pt.x) <= 1 && Abs(pt.cursorY-pt.y) <= 1
    }

    ; Only a press issued by this object may be released. F1 and OnExit
    ; can interrupt a wait, so the normal finally path is idempotent.
    Release(reason := "elapsed") {
        if !this.held
            return
        mode := A_SendMode, delay := A_MouseDelay, prior := A_IsCritical
        Critical("On")
        try {
            if !(pt := this.held)
                return
            SendMode("Event")
            SetMouseDelay(-1)
            pt.upMs := ReelClockMs()
            Click("Up")
            this.held := 0
            pt.release := reason
            pt.releaseInside := false
            return pt
        } finally {
            SetMouseDelay(delay)
            SendMode(mode)
            Critical(prior)
        }
    }

    Press(pt, holdMs, logging) {
        pacer := ReelPacer()
        try {
            prior := A_IsCritical
            Critical("On")
            try {
                if !this.Inside(pt) || !this.Ready()
                    return false
                if logging
                    pt.time := HarpoonLog.Stamp()
                pt.downMs := ReelClockMs()
                this.held := pt
                Click("Down")
            } finally {
                Critical(prior)
            }
            ; Do not move or re-aim during a press. Check ownership without
            ; testing LButton here, since it is now down by design.
            while this.held && ReelClockMs()-pt.downMs < holdMs {
                if !this.Attached() || !WinActive("ahk_id " this.hwnd) {
                    this.Release("interrupted")
                    break
                }
                pacer.Wait()
            }
            this.Release()
            if logging && pt.release = "elapsed" && WinActive("ahk_id " this.hwnd) {
                try {
                    MouseGetPos(&x,&y,&under)
                    pt.releaseInside := under = this.hwnd && HarpoonMouse.Contains(pt,x,y)
                }
            }
            return pt
        } finally {
            try this.Release("cancelled")
            finally pacer.Close()
        }
    }

    Tap(rect, logging := false, holdMs := 0) {
        if this.held
            return false
        pt := this.Point(rect)
        if !pt
            return false
        previous := A_CoordModeMouse, mode := A_SendMode, delay := A_MouseDelay
        CoordMode("Mouse","Screen")
        try {
            SendMode("Event")
            if holdMs > 0 {
                SetMouseDelay(-1)
                if !this.Refresh(pt)
                    return false
                return this.Press(pt,holdMs,logging)
            }
            ; Preserve the fast cadence for DARK PULL and multi-press guns.
            SetMouseDelay(10)
            if !this.Inside(pt) || !this.Ready()
                return false
            if logging
                pt.time := HarpoonLog.Stamp()
            Click()
            return pt
        } finally {
            SetMouseDelay(delay)
            SendMode(mode)
            CoordMode("Mouse",previous)
        }
    }
}
