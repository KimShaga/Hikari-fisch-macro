; SPDX-License-Identifier: AGPL-3.0-only
; Included only by CompareReels.ps1. Real controller and command timing,
; simulated geometry and buttons. No game or desktop input.
; Let the production reader discover the marker on its own schedule.
; Each wave replaces both container and icon. The previous IDs detach.
ReadChildren(bar) => (m := HalibutBench.trackData.marker) ? [100+m.id] : []
ReadInstanceName(*) => "warningContainer"
FindChildByName(container, name) => name="warning" ? container+100 : 0
ReadParent(id) {
    m := HalibutBench.trackData.marker
    return !m ? 0 : id=100+m.id ? 3 : id=200+m.id ? 100+m.id : 0
}
ReadGuiObjectVisible(id) => !!ReadParent(id)
ReadGuiImage(*) => "rbxassetid://12345678"
ReadAbsoluteRect(id) {
    track := HalibutBench.trackData, m := track.marker
    return {x:(m.x-m.half)*track.w, y:30, w:2*m.half*track.w, h:47}
}

; Frozen pre-overhaul target, including its inset and virtual position.
LegacyHalibutTarget(fishX, fishHalf, warnX, warnHalf, barWidth) {
    half := Min(0.5, barWidth/2.0)
    if (half <= 0 || fishHalf < 0)
        return {target: fishX, mode: "invalid"}
    inset := Min(half*0.08, Max(0.0, half-fishHalf)/2.0)
    fishLo := Max(half, fishX+fishHalf-half+inset)
    fishHi := Min(1-half, fishX-fishHalf+half-inset)
    if (fishLo > fishHi)
        return {target: Max(half, Min(1-half, fishX)), mode: "fish_edge"}
    if (warnX = "")
        return {target: Max(fishLo, Min(fishHi, fishX)), mode: "none"}
    bothLo := Max(fishLo, warnX+warnHalf-half+inset)
    bothHi := Min(fishHi, warnX-warnHalf+half-inset)
    if (bothLo <= bothHi)
        return {target: (bothLo+bothHi)/2.0, mode: "cover"}
    ; The warning cannot fit: approach it only as far as fish containment allows.
    return {target: Max(fishLo, Min(fishHi, warnX)), mode: "fish_priority"}
}

class LegacyHalibut extends FishingController {
    GetFishPosition(c) {
        fish := super.GetFishPosition(c)
        m := c.track.marker
        plan := LegacyHalibutTarget(fish, c.fishHalf, m ? m.x : "", m ? m.half : 0, c.width)
        delta := this.HasOwnProp("realFish") ? fish-this.realFish : 0
        this.lastFishPos := plan.target-delta
        this.realFish := fish
        if this.HasOwnProp("lastMode") && this.lastMode != plan.mode && this.HasOwnProp("pwmTimeState")
            this.DeleteProp("pwmTimeState")
        this.lastMode := plan.mode
        return plan.target
    }
}

class HalibutVolley {
    fishOnly := false

    ; Normal interval, a delayed/shorter interval, and abrupt marker changes.
    ; Durations and positions are synthetic. No future marker reaches a controller.
    __New(style, seed) {
        this.delay := style = "delayed" ? 1500 : 0
        this.interval := style = "delayed" ? 2100 : 5000
        this.visible := style = "delayed" ? 850 : 1600
        this.jump := style = "switch"
        this.events := []
        loop 16 {
            seed := Mod(seed*48271, 2147483647)
            this.events.Push({x:0.04+0.92*seed/2147483647, half:23.5/775, id:A_Index})
        }
    }

    At(ms) {
        elapsed := ms-this.delay
        if elapsed < 0 || (age := Mod(elapsed,this.interval)) >= this.visible
            return 0
        n := Floor(elapsed/this.interval)
        return this.events[this.jump ? 1+n*3+Floor(age/550) : 1+n]
    }
}

class HalibutBench {
    static Track() => this.trackData := {x:0,y:92,w:775,h:31,marker:0}

    static CheckController() {
        global Controller
        Controller := HalibutHarpoonController()
        Controller.Reset()
        c := {barAddr:1, fishAddr:2, bar:0.49, fish:0.50, width:0.4, fishHalf:4/775, track:this.Track()}
        c.track.marker := {x:0.62, half:23.5/775, id:4}
        ctx := {bar:3, sample:c, sampleAt:1000, reelStats:{points:126.66, at:1000}}
        Bench.now := 1000, Bench.debug := true
        Controller.Update(ctx)
        g := Controller.guide
        Bench.Assert(g.mode = "cover" && g.covered && Abs(Bench.lastLog["halibutWarn"]-0.62)<1e-9, "No active guide")
        Bench.Assert(InStr(Bench.lastLog["normalSample"],"hBoth=1") && InStr(Bench.lastLog["normalSample"],"controlR=1.26660"), "Missing guide or live R log")
        c.track.marker := {x:0.09, half:0.03, id:5}
        ctx.sampleAt := Bench.now := 1017
        Controller.Update(ctx)
        Bench.Assert(g.changed && g.mode = "fish_priority" && !Controller.tracker.fishV, "Marker became a fish impulse")
        ctx.sampleAt := Bench.now := 1160
        c.track.marker := 0
        Controller.Update(ctx)
        Bench.Assert(!Controller.tracker.resilience && g.mode = "none" && g.changed, "Old marker or stat")
        c.width := 0
        Controller.Update(ctx)
        Bench.Assert(!Macro.isHolding && !Controller.lastBar && !IsNumber(g.warnX), "Failed reset")
        Bench.debug := false
        FileAppend("Halibut controller, stats, logs, replacement and invalid frame passed" Chr(10), "*")
    }

    ; Each row holds fish, both rectangles, both centers and button changes.
    static EmptyScores() => [[0,0,0,0], [0,0,0,0], [0,0,0,0], [0,0,0,0]]

    static Add(dest, scores) {
        for i,v in scores
            dest[i] += v
    }

    static Compare(alternate) {
        this.CheckController()
        ; Profiles contain render Hz, acceleration, input lag ms and bounce.
        if alternate {
            FileAppend("Alternate seeds, points, widths and hardware." Chr(10), "*")
            seeds := [19301,574327,745887]
            hardware := [[50,1.1,21,0.56],[90,1.3,29,0.69],[165,0.92,9,0.50]]
            points := [0,35,100,140,250]
            widths := [0.17,0.29,0.44]
        } else {
            seeds := [40073,91489,152615]
            hardware := [[60,1.2,12,0.6],[120,0.9,25,0.45],[144,1.5,7,0.75]]
            points := [20,50,85,126.66,190]
            widths := [0.20,0.30,0.40]
        }
        if Bench.quick
            seeds := [seeds[1]], hardware := [hardware[1]]
        total := this.EmptyScores(), count := 0, totalPossible := 0
        FileAppend("Halibut: old 21ms PID / new without stat / new verified stat / ordinary verified stat (fish only)." Chr(10)
            "Metrics in % of time, switches per second." Chr(10), "*")
        for style in ["ordinary","delayed","switch"] {
            sums := this.EmptyScores(), n := 0, possible := 0
            for hw in hardware {
                Bench.hz := hw[1]
                for seed in seeds {
                    volley := HalibutVolley(style, seed)
                    for pts in points {
                        r := Max(0.2, pts/100)
                        path := style = "ordinary" ? Bench.RerolledPath(r,seed)
                            : style = "delayed" ? Bench.FishPath(r,seed) : Bench.ExponentialPath(1000*r,seed)
                        for width in widths {
                            ; The ordinary control sees the same fish and points.
                            ; Markers still count in the independent scoring code.
                            for j,row in sums {
                                volley.fishOnly := j = 4
                                scores := Bench.Run(j = 1, path, width, hw[2], hw[3], 1, hw[4], 0,
                                    j >= 3 ? pts : "", volley)
                                this.Add(row, scores)
                            }
                            possible += volley.possible
                            n++
                        }
                    }
                }
            }
            this.Result(style, sums, n, possible)
            count += n
            totalPossible += possible
            for j,row in sums
                this.Add(total[j], row)
        }
        this.Result("all", total, count, totalPossible)
        if !Bench.quick {
            old := total[1], ordinary := total[4]
            for j in [2,3] {
                row := total[j]
                Bench.Assert(row[1] > old[1], "Fish retention regression")
                Bench.Assert(row[2] > old[2] && row[3] > old[3], "Marker coverage regression")
            }
            Bench.Assert(total[3][2] > ordinary[2], "No joint coverage gain over ordinary fishing")
        }
    }

    static Result(label, sums, n, possible) {
        text := label " n=" n
        for i,key in ["fish","both","centers","switches/s"] {
            scale := (i=4 ? 1 : 100)/n
            text .= " " key "="
            for j,row in sums
                text .= (j > 1 ? "/" : "") Format("{:.3f}", row[i]*scale)
        }
        FileAppend(text Format(" feasible={:.3f}%",100*possible/n) Chr(10),"*")
    }
}
