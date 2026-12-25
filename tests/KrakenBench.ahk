; SPDX-License-Identifier: AGPL-3.0-only
; Run with tests/CompareReels.ps1 -Kraken. This is a conditional simulation,
; not a measurement of the game. Assume the lock has pinned the bar, the
; button is already logically correct, and only a new edge after unlock
; changes the actual input. Score first overlap with a stationary fish.
class KrakenBench {
    static Sim(species, dir, width, hz, baseline, extraLockMs, delayMs) {
        global Macro, Controller
        Controller := NormalFishingController()
        ; Freeze the original no-recovery baseline. An unknown species
        ; alone now permits the shared left-wall guard. Both paths should
        ; see the same fish and tuning. Only the baseline bypasses recovery.
        Macro.reelObservation := {live:{species:species}, reel:4}
        if baseline
            Controller.DefineProp("RecoverReel", {Call:(owner,ctx,c,cmd,now) => cmd})
        lock := KrakenRecovery.LockMs(species)
        Macro.isHolding := dir > 0
        Macro.lastReelInputMs := Bench.lastChange := 1000
        Bench.actionDelay := delayMs
        c := {barAddr:3, fishAddr:2, width:width, fish:0.5}
        ctx := {reel:4, bar:1, fish:2, playerbar:3, sample:c}
        x := dir = 1 ? width/2 : 1-width/2
        pending := [], v := 0.0, switched := 0, actual := -dir, frame := -1
        loop lock + 2000 {
            t := A_Index-1
            Bench.now := ctx.sampleAt := 1000+t
            if frame != Floor(t*hz/1000) {
                frame := Floor(t*hz/1000)
                c.bar := x
            }
            if Controller.tracker.NeedsStep(c,Bench.now) {
                prev := Macro.isHolding
                ctx.reelStats := {points:131,at:Bench.now}
                Controller.Update(ctx)
                if prev != Macro.isHolding {
                    if t < lock
                        throw Error("Early input")
                    pending.Push({at:t+12, sign:Macro.isHolding ? 1 : -1})
                }
            }
            while pending.Length && pending[1].at <= t {
                next := pending.RemoveAt(1)
                if t >= lock + extraLockMs && actual != next.sign {
                    actual := next.sign
                    switched := t
                }
            }
            ; Same fitted thrust and drag as the ordinary reel bench.
            drive := 0.1482+1.5596*Min(1,(t-switched+0.5)/340)
            a := actual*drive-0.563*v
            x += v*0.001+a*0.0000005
            v += a*0.001
            if x < width/2 || x > 1-width/2 {
                x := Max(width/2,Min(1-width/2,x))
                v := 0.0
            }
            if Abs(c.fish-x)<=width/2
                return t-lock
        }
        return -1
    }

    static Compare() {
        for extra in [0,200] {
            before := after := total := 0
            best := 2000, worst := 0
            for species in ["Ancient Kraken","The Kraken"] {
                for dir in [-1,1] {
                    for w in [0.40033,0.2,0.08] {
                        for hz in (Bench.quick ? [60] : [30,60,120,240]) {
                            for delay in (Bench.quick ? [0] : [0,80,165]) {
                                total++
                                base := this.Sim(species,dir,w,hz,true,extra,delay)
                                ms := this.Sim(species,dir,w,hz,false,extra,delay)
                                before += base >= 0
                                after += ms >= 0
                                Bench.Assert(ms >= 0, "No overlap within 2 s: " species " dir=" dir
                                    " width=" w " Hz=" hz " delay=" delay " extra=" extra)
                                ; The logged reel was still active 1.318 s after nominal unlock.
                                if w = 0.40033 && species = "Ancient Kraken"
                                    Bench.Assert(ms < 1318, "Recorded-width return missed the end of the log")
                                worst := Max(worst,ms), best := Min(best,ms)
                            }
                        }
                    }
                }
            }
            Bench.Assert(!before, "Baseline failed to reproduce the stuck input")
            FileAppend("Simulated extra lock " extra " ms, first overlap " before "/" total " -> " after "/" total
                ", " best "-" worst " ms from nominal unlock" Chr(10), "*")
        }
    }
}
