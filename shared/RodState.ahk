; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0

; Secondary evidence only. Reuse the typed Tool/values/state observation
; exercised by HookWatch. Zero means unknown, never "ready to cast".
class RodState {
    code := 0
    binding := 0
    retryAt := 0

    Reset() {
        this.code := this.binding := this.retryAt := 0
    }

    static Bind(rod, process, pid) {
        character := GetCharacterModel()
        if !character || !(tool := FindChildByClass(character, "Tool"))
            return 0
        name := NormalizeRodDisplayText(ReadInstanceName(tool))
        if name = "" || (name != rod && ExtractPureRodName(name) != rod
            && ExtractPureRodName(rod) != name)
            return 0
        values := FindChildByNameCI(tool, "values")
        node := values ? FindChildByNameCI(values, "state") : 0
        if !node || ReadClassName(node) != "IntValue"
            return 0
        return {character:character, tool:tool, values:values, node:node, rod:rod, process:process, pid:pid}
    }

    Sample(now := A_TickCount) {
        global H_PROCESS, RBLX_PID, ROD
        this.code := 0
        if !H_PROCESS || !RBLX_PID || ROD = "" {
            this.Reset()
            return 0
        }
        try {
            b := this.binding
            if b && (b.process != H_PROCESS || b.pid != RBLX_PID || b.rod != ROD)
                this.Reset(), b := 0
            if !b {
                ; Only failed discovery backs off. Once bound, read each tick.
                if now < this.retryAt
                    return 0
                this.retryAt := now + 200
                b := this.binding := RodState.Bind(ROD, H_PROCESS, RBLX_PID)
                if !b
                    return 0
            }
            if ReadParent(b.tool) != b.character || ReadParent(b.values) != b.tool
                || ReadParent(b.node) != b.values || ReadParent(b.character) != GetWorkspaceRoot() {
                this.Reset()
                return 0
            }
            raw := ReadHuntDumpValue(b.node, "IntValue")
            if RegExMatch(raw, " value=([1-9])\z", &m)
                this.code := Integer(m[1])
        } catch {
            this.binding := 0
            this.retryAt := now + 200
        }
        return this.code
    }

    ; Recorded 7 just before the first rendered frame, 8 while reeling
    ; and 9 just below 99.7%. None can confirm a hook or catch by itself.
    static InTransition(code) => code = 7 || code = 8 || code = 9

    static EndGrace(code, completed, baseMs) {
        return !completed && RodState.InTransition(code) ? Max(baseMs, 300) : baseMs
    }
}
