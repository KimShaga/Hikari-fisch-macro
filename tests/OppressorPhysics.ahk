; SPDX-License-Identifier: AGPL-3.0-only
; Included only by ProbeReel --replay. Test the movement decision separately
; from input timing. Use the observed fish and landing poses, never replay
; human bar positions after the first sample. This is coverage, not a score.
class OppressorPhysics {
    static Sim(path, hz, lag, points, guided) {
        t := NormalReel(), g := OppressorGuide(), tuning := GetFishingTuningPresetValues("general")
        left := path[1].left, endAt := left-path[-1].left
        bar := path[1].bar, v := 0, k := 1, at := 0, lastSwitch := -1
        held := down := false, age := 0, pending := [], debt := 0
        while at <= endAt {
            while k < path.Length-1 && left-at <= path[k+1].left
                k++
            p := path[k], q := path[k+1]
            ratio := Max(0,Min(1,(p.left-left+at)/(p.left-q.left)))
            width := p.width+ratio*(q.width-p.width), half := width/2
            bar := Max(half,Min(1-half,bar))
            fish := p.fish+ratio*(q.fish-p.fish)
            c := {bar:bar,fish:fish,width:width,fishHalf:4/775.1,track:{w:775.1}}
            marker := {id:1,x:p.x+ratio*(q.x-p.x),half:p.half,ready:false}
            if guided
                g.Frame(c,marker)
            cmd := t.Step(bar,fish,width,at,down,tuning,lastSwitch,points,guided ? g : 0)
            if cmd.inside != (Abs(fish-bar)<=half) || t.fish != fish || t.resilience != Max(0.2,points/100)
                throw Error("Parry changed measured fish or Resilience")
            if at >= endAt
                return OppressorGuide.Covers(c,marker.x)
            dt := Min(1000/hz,endAt-at)
            if cmd.mode = "pwm" {
                desired := debt+cmd.duty*dt >= dt/2
                debt += (cmd.duty-desired)*dt
            } else {
                desired := cmd.mode="hold"
                debt := 0
            }
            if down != desired {
                down := desired
                lastSwitch := at
                pending.Push({at:at+lag,down:down})
            }
            ; Same fitted force ramp used in ReelBench, integrated at 4 ms
            ; or less, with independently delayed commands and wall rebounds.
            stop := Min(endAt,at+dt)
            while at < stop {
                while pending.Length && pending[1].at <= at {
                    held := pending.RemoveAt(1).down
                    age := 0
                }
                next := Min(stop,at+4,pending.Length ? pending[1].at : stop)
                h := (next-at)*0.001
                drive := 1.30*(0.1482+1.5596*Min(1,(age+h/2)/0.34))
                a := (held ? drive : -drive)-0.563*v
                bar += v*h+0.5*a*h*h
                v += a*h
                age += h
                if bar < half || bar > 1-half {
                    bar := Max(half,Min(1-half,bar))
                    v *= -0.45
                }
                at := next
            }
        }
    }

    static Compare() {
        waves := Map()
        loop read, A_ScriptDir "\fixtures\oppressor-landings.csv" {
            if A_Index = 1
                continue
            row := StrSplit(A_LoopReadLine,",")
            wave := Integer(row[1])
            if !waves.Has(wave)
                waves[wave] := []
            waves[wave].Push({left:Number(row[3]), x:(row[4]-row[15])/775.1,
                half:Min(row[6],row[7])/(2*775.1),bar:Number(row[17]),width:Number(row[18]),fish:Number(row[19])})
        }
        base := guided := n := 0, failures := Map()
        for id,path in waves {
            if path.Length < 2
                continue
            for setup in [[30,32],[60,16],[120,8]] {
                for points in [-5,46,126.66] {
                    base += this.Sim(path,setup[1],setup[2],points,false)
                    ok := this.Sim(path,setup[1],setup[2],points,true)
                    guided += ok
                    n++
                    if !ok
                        failures[id] := failures.Get(id,0)+1
                }
            }
        }
        report := ""
        for id,count in failures
            report .= " #" id "=" count
        ProbeLog("Oppressor simulated landing coverage " base "/" n " -> " guided "/" n " misses" report)
        if n != 153 || guided <= base
            throw Error("Oppressor coverage regression")
    }
}
