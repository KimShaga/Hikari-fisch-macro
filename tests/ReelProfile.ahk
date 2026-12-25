; SPDX-License-Identifier: AGPL-3.0-only
; Store only a fixed schema of measurements. No strings from game UI, object
; references, addresses, absolute clock times or account-specific values.
class ReelProfile {
    rows := []
    start := 0
    backend := "none"

    __New(untilMs) {
        this.untilMs := untilMs
    }

    Cancelled() => A_TickCount >= this.untilMs || GetKeyState("Esc", "P")

    Record(s, backend) {
        global Macro
        done := ReelClockMs()
        if !this.start
            this.start := s.sampleAt
        this.backend := backend
        m := s.sample, t := s.owner.tracker, model := t.trajectory
        row := Format("{:.4f},{:.4f},{:.4f},{},{},{},{},{},{},{}",
            s.sampleAt-this.start, s.sampleAt-s.readAt, done-s.sampleAt, s.visible,
            s.progress = "" ? "" : Round(s.progress, 6),
            m ? Round(m.fish, 8) : "", m ? Round(m.bar, 8) : "", m ? Round(m.width, 8) : "",
            Macro.isHolding, s.controlled)
        if s.controlled && t.at = s.sampleAt {
            d := s.ctx.decision
            row .= Format(",{},{},{:.6f},{:.7f},{:.7f},{:.7f},{:.7f},{:.6f},{:.6f},{},{},{:.6f},{:.6f}",
                d.mode, d.reason, d.duty, t.aim, t.fishV, t.barV, t.accel, t.scale, t.bounce,
                model.weight ? Round(model.goal, 7) : "", model.weight ? Round(model.rate, 6) : "",
                model.weight, t.dt)
        } else
            row .= ",,,,,,,,,,,,,"
        this.rows.Push(row)
    }

    Flush() {
        ProbeLog("timer=" this.backend " polls=" this.rows.Length)
        ProbeLog("ms,read_ms,control_ms,visible,progress,fish,bar,width,held,step,mode,reason,duty,aim,fish_v,bar_v,bar_accel,scale,bounce,goal,rate,weight,dt_s")
        block := ""
        for row in this.rows {
            block .= row Chr(10)
            if Mod(A_Index, 500) = 0 {
                FileAppend(block, "*", "UTF-8")
                block := ""
            }
        }
        FileAppend(block, "*", "UTF-8")
    }
}
