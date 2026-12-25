; SPDX-License-Identifier: AGPL-3.0-only
; Offline only. The old target used a fixed 450 ms delay, a left-edge
; interval, smoothing and 320 ms to hand control back to the fish. This
; reproduces its decisions for complete, unambiguous synthetic frames.
ReadClassName(*) => "Frame"
LogNoiseformTiming(*) => 0

class LegacyNoiseform extends FishingController {
    image := ""
    started := -1
    smooth := ""
    returnUntil := 0
    returning := 0
    both := false
    active := false

    Aim(c) {
        m := c.track.marker, fish := c.fish, now := Bench.now
        this.active := false
        if m.key != ""
            this.image := m.key
        if !m.zones.Length {
            if this.started >= 0 {
                this.started := -1, this.image := "", this.both := false
                this.returning := this.smooth
                this.returnUntil := now+320
            }
            if this.returnUntil > now && IsNumber(this.returning) {
                p := 1-(this.returnUntil-now)/320
                this.active := true
                return this.smooth := this.returning+(fish-this.returning)*p*p*(3-2*p)
            }
            this.smooth := ""
            return fish
        }
        this.returnUntil := 0
        if this.started < 0
            this.started := now, this.smooth := fish, this.both := false
        if now-this.started < 450
            return fish
        zone := 0
        for z in m.zones {
            if z.key = this.image
                zone := z
        }
        if !zone
            return fish
        this.both := Abs(zone.x-fish) <= c.width*(this.both ? 0.92 : 0.70)
        desired := this.both ? Min(fish,zone.x) : zone.x
        edge := MAIN["edge_boundary"]
        delta := Max(edge+0.01,Min(1-edge-0.02,desired))-this.smooth
        delta *= Abs(delta)>0.05 ? 0.38 : Abs(delta)>0.025 ? 0.26 : 0.16
        cap := Abs(delta)>0.12 ? 0.040 : Abs(delta)>0.06 ? 0.028 : Abs(delta)>0.03 ? 0.020 : 0.016
        this.active := true
        return this.smooth += Max(-cap,Min(cap,delta))
    }

    Update(c) {
        old := this.active, target := this.Aim(c), error := target-c.bar
        bv := this.HasOwnProp("lastBar") ? c.bar-this.lastBar : 0
        pv := this.HasOwnProp("lastV") ? this.lastV : 0
        fv := old=this.active && this.HasOwnProp("lastAim") ? target-this.lastAim : 0
        this.lastBar := c.bar, this.lastV := bv, this.lastAim := target
        this.NoteWallSlam(c.bar,bv)
        if c.bar < MAIN["edge_boundary"] || c.bar > 1-MAIN["edge_boundary"] {
            right := c.bar < MAIN["edge_boundary"] || (this.active && error>=-0.02)
            if this.HasOwnProp("pwmTimeState")
                this.DeleteProp("pwmTimeState")
            return right ? this.Hold() : this.Release()
        }
        opts := this.RecentWallSlamOpts(Map("barPos",c.bar,"prevBarV",pv))
        if this.active
            opts["zoneTarget"] := true
        ApplyReelControl(this,ComputeReelControl(error,bv,fv,c.width,opts))
    }
}

class NoiseformFixedGuide extends NoiseformGuide {
    DepartureMs(*) => 450
}

; The reader itself is exercised with fake GUI objects in Noiseform.ahk.
; Here a frame contains only information visible at its render time.
class NoiseformSimBeam {
    Reset() {
        this.nextAt := 0
    }
    Sample(bar,track,now) {
        if now >= this.nextAt
            this.nextAt := now+12, this.frame := track.marker
        return this.frame
    }
}

class NoiseformRound {
    __New(policy, delay, seed) {
        this.policy := policy
        this.delay := delay
        this.track := {x:0,y:100,w:775,h:31,marker:0}
        this.off := {zones:[],key:"",flash:0,laser:false,conflict:false}
        this.waves := []
        this.first := this.next := this.waitInside := this.waitTotal := 0
        this.onBeam := this.whole := this.both := 0
        loop 3 {
            n := A_Index
            seed := Mod(seed*48271,2147483647)
            correct := 1+Mod(n+seed,3)
            wave := {zones:[],start:500+3500*(n-1),index:n}
            for j,x in [0.125,0.50,0.875] {
                seed := Mod(seed*48271,2147483647)
                z := {id:10*n+j, key:"shape" Mod(j+n,3), x:x+0.11*(seed/2147483647-0.5), half:0.06}
                wave.zones.Push(z)
            }
            wave.target := wave.zones[correct]
            this.waves.Push(wave)
        }
    }

    NewController() {
        if this.policy = 1
            return LegacyNoiseform()
        ctrl := NoiseformController()
        ctrl.beam := NoiseformSimBeam()
        ctrl.guide := this.policy = 2 ? NoiseformFixedGuide() : NoiseformGuide()
        return ctrl
    }

    At(t) {
        n := 1+Floor((t-500)/3500)
        if n < 1 || n > 3
            return this.off
        w := this.waves[n], age := t-w.start
        if age >= this.delay+150
            return this.off
        gap := this.delay/3
        blink := age<this.delay && Mod(age,gap)<100
        return {zones:w.zones,key:blink ? w.target.key : "",flash:blink ? 1+Floor(age/gap) : 0,
            laser:age>=this.delay, conflict:false}
    }

    ; Score the physical model each millisecond, independent of observations.
    Score(t,dt,bar,fish,width) {
        n := 1+Floor((t-500)/3500)
        if n < 1 || n > 3
            return
        w := this.waves[n], age := t-w.start, inside := Abs(bar-fish)<=width/2
        if age < this.delay {
            this.waitTotal += dt
            this.waitInside += dt*inside
        } else if age < this.delay+150 {
            d := Abs(bar-w.target.x), onTarget := d<=width/2
            if age = this.delay {
                if n = 1
                    this.first := onTarget
                else
                    this.next += onTarget
            }
            this.onBeam += dt*onTarget
            this.whole += dt*(d+w.target.half<=width/2)
            this.both += dt*(onTarget && inside)
        }
    }

    Result(fish,switches) {
        global Controller
        Bench.Assert(this.waitTotal=3*this.delay && this.whole<=this.onBeam && this.both<=this.onBeam
            && this.onBeam<=450, "Invalid Noiseform score window")
        if this.policy != 1 {
            timing := Controller.guide.timing
            Bench.Assert(timing.samples.Length=3 && Abs(timing.delay-this.delay)<=45,
                "Missing or inaccurate laser observations")
        }
        return [this.first,this.next/2,this.onBeam/450,this.whole/450,this.waitInside/this.waitTotal,
            fish,this.both/450,switches]
    }
}

class NoiseformBench {
    static Scores() => [[0,0,0,0,0,0,0,0], [0,0,0,0,0,0,0,0], [0,0,0,0,0,0,0,0]]

    static CheckController() {
        global Controller
        trial := NoiseformRound(3,2120,40073)
        Controller := trial.NewController()
        c := {barAddr:1, fishAddr:2, bar:0.50, fish:0.50, width:0.30, fishHalf:4/775, track:trial.track}
        ctx := {bar:3, sample:c, sampleAt:1000, reelStats:{points:126.66,at:1000}}
        g := Controller.guide
        Bench.debug := true
        loop 118 {
            ms := (A_Index-1)*20
            ctx.sampleAt := Bench.now := 1000+ms
            c.track.marker := trial.At(480+ms)
            Controller.Update(ctx)
            log := Bench.lastLog["normalSample"]
            if ms=20 {
                Bench.Assert(!g.active && !Bench.lastLog["zone"] && g.waitMs>0 && Controller.tracker.aim=c.fish,
                    "Immediate departure on first flash")
                Bench.Assert(InStr(log,"nMode=wait") && InStr(log,"nZoneW=0.12000")
                    && InStr(log,"controlR=1.26660"), "Missing wait, zone geometry or live R")
            } else if ms=160 {
                Bench.Assert(!Controller.tracker.resilience && !InStr(log,"controlR="), "Expired stat")
            } else if ms=2120 {
                Bench.Assert(g.active && Bench.lastLog["zone"] && !Controller.tracker.fishV,
                    "No departure or a zone became a fish impulse")
            } else if ms=2140 {
                Bench.Assert(g.active && InStr(log,"nMode=laser") && g.timing.delay=2120, "Laser timing missed")
            }
        }
        Bench.Assert(!g.active && !g.wave && Controller.tracker.aim=c.fish, "No recovery after laser")
        Bench.now += 20
        Controller.Hold()
        Bench.now += 20
        Controller.Release()
        Bench.now += 3.78
        Controller.Hold()
        Bench.Assert(!Macro.isHolding,"Split frame allowed a 3.78 ms re-press")
        Bench.now += 12
        Controller.Hold()
        Bench.Assert(Macro.isHolding,"Input gate never reopened")
        Bench.now += 2
        Controller.Release()
        Bench.Assert(Macro.isHolding,"Split frame allowed a short release")
        ctx.sampleAt := Bench.now
        c.width := 1
        Controller.Update(ctx)
        Bench.Assert(!Macro.isHolding,"Input gate delayed full-width release")
        c.width := 0
        Controller.Update(ctx)
        Bench.Assert(!Macro.isHolding && !Controller.lastBar && !g.zone && g.timing.delay=2120, "Failed reset")
        Bench.debug := false
        FileAppend("Noiseform controller, stats, logs, wait, strike and recovery passed" Chr(10),"*")
    }

    static Compare(alternate, observed := false) {
        this.CheckController()
        if observed {
            ; Measured delay extrema, median and representative stats.
            ; Movement, hardware and target placement are still simulated.
            seeds := [40073,91489,152615]
            hardware := [[60,1.2,12,0.6]]
            widths := [0.20]
            points := [184,200,234]
            delays := [2097,2117,2134]
            FileAppend("Observed delay range, simulated movement and bar." Chr(10),"*")
        } else if alternate {
            seeds := [19219,48073,91529]
            hardware := [[50,1.1,21,0.56],[90,1.3,29,0.69],[165,0.92,9,0.50]]
            widths := [0.16,0.27,0.38]
            points := [28,85,180]
            delays := [1150,1350,1800,2300]
        } else {
            seeds := [40073,91489,152615]
            hardware := [[60,1.2,12,0.6],[120,0.9,25,0.45],[144,1.5,7,0.75]]
            widths := [0.22,0.30,0.40]
            points := [35,100,126.66]
            delays := [1000,1500,2000,2500]
        }
        if Bench.quick
            seeds := [seeds[1]], hardware := [hardware[1]]
        FileAppend("Noiseform: legacy 450 ms / new fixed 450 ms / adaptive. Percentages except switches per second." Chr(10),"*")
        total := this.Scores(), count := 0
        for delay in delays {
            sums := this.Scores(), rows := 0
            for hw in hardware {
                Bench.hz := hw[1]
                for seed in seeds {
                    for pts in points {
                        r := Max(0.2,pts/100)
                        path := alternate ? Bench.FishPath(r,seed) : Bench.RerolledPath(r,seed)
                        for width in widths {
                            for j,row in sums {
                                trial := NoiseformRound(j,delay,seed)
                                values := Bench.Run(j=1,path,width,hw[2],hw[3],1,hw[4],0,pts,trial)
                                for k,value in values {
                                    row[k] += value
                                    total[j][k] += value
                                }
                            }
                            rows++
                        }
                    }
                }
            }
            this.Print(delay "ms",sums,rows)
            count += rows
        }
        this.Print("all",total,count)
        if !Bench.quick {
            Bench.Assert(total[3][3]>total[1][3] && total[3][5]>total[1][5],
                "Regression in beam coverage or fish coverage before the beam")
        }
    }

    static Print(label,sums,n) {
        msg := label " n=" n
        for i,name in ["first","later","beam","full","preFish","fish","both","switches/s"] {
            msg .= " " name "="
            for j,row in sums
                msg .= (j>1 ? "/" : "") Format("{:.3f}",row[i]*(i=8 ? 1 : 100)/n)
        }
        FileAppend(msg Chr(10),"*")
    }
}
