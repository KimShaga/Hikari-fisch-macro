; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0

; A short buffer keeps disk I/O out of most observer ticks. The first
; snapshot, disconnections, disabling either recorder and exit flush it.
class FishingTraceFile {
    pending := ""
    nextFlush := 0
    closed := false

    __New(path) {
        this.path := path
    }

    Append(text, now, force := false) {
        if this.closed
            return
        this.pending .= text
        if this.pending != "" && (force || now >= this.nextFlush || StrLen(this.pending) >= 32768) {
            FileAppend(this.pending, this.path, "UTF-8")
            this.pending := ""
            this.nextFlush := now+200
        }
    }

    Close() {
        this.Append("", 0, true)
        this.closed := true
    }
}
