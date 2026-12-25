; SPDX-License-Identifier: AGPL-3.0-only
; Single cast only. Use local ordinals, never export object addresses, world
; coordinates, asset URLs, or unrecognized object names. Shared scene labels
; are candidates only, and are kept separate from the player's own rod.
#Include HookMatch.ahk
class HookModels {
    ids := Map()
    assets := Map()
    last := Map()
    missing := Map()
    peaks := Map()
    initial := Map()
    priorActive := Map()
    started := false
    count := 0
    match := HookMatch()
    nextGap := 0
    noticeChecked := false
    releaseChecked := false
    releaseFirst := 0
    complete := true
    static group := "i)^(?:debris|effects|fx|vfx|fishmodels|fishing|fish|caughtfish|catch|fishfx|visuals|temp|clientfx|localfx|ignore|ignored|particles)\z"
    static tag := "i)^(?:fish|fishes|fishing|fishmodel|caughtfish|fishcaught|fishcatch|catch|catchmodel|model|hookedfish|fishfx|fishvisual|fishdisplay|fishanimation|catchanimation|fishpart|catchfish|caught|fishie|bobber|fishbody|fishjump|jumpfish|fishclone)\z"

    __New() {
        ; Reuse the project's typed property reader and bundled field table
        ; only in the diagnostic process. Missing metadata is optional.
        global OFFSETS, OFFSETS_PATH
        if !IsSet(OFFSETS_PATH)
            return
        meta := JSON.parse(FileRead(OFFSETS_PATH, "UTF-8"))
        data := meta.Get("offsets", Map())
        for cls, fields in Map("MeshPart", ["MeshId","Texture"], "SpecialMesh", ["MeshId"], "ParticleEmitter", ["Texture"]) {
            for field in fields {
                if data.Has(cls) && data[cls].Has(field) && data[cls][field] > 0
                    OFFSETS["Watch" cls field] := data[cls][field]
            }
        }
    }

    Ordinal(obj) {
        if !this.ids.Has(obj)
            this.ids[obj] := ++this.count
        return this.ids[obj]
    }

    Asset(obj, cls, field) {
        raw := ReadPropertyString(obj, ["Watch" cls field])
        if !RegExMatch(raw, "i)^(?:rbxassetid://|https?://(?:www\.)?roblox\.com/asset/?\?id=)([1-9]\d{2,19})\z", &m)
            return "?"
        if !this.assets.Has(m[1])
            this.assets[m[1]] := this.assets.Count+1
        return this.assets[m[1]]
    }

    ; Summarize each model and its direct part hierarchy independently.
    Visit(root, scope, parent, depth := 0) {
        if !root || this.visited.Has(root)
            return
        if depth > 6 || this.visited.Count >= 80 {
            this.complete := false
            return
        }
        this.visited[root] := true
        id := this.Ordinal(root)
        cls := ReadClassName(root)
        if !RegExMatch(cls, "^(?:Tool|Model|MeshPart|Part|Folder|UnionOperation|Camera|SpecialMesh|ViewportFrame|WorldModel)$")
            return
        name := ReadInstanceName(root)
        candidate := HookWatch.Identify(name)
        role := RegExMatch(name, HookModels.tag) ? StrLower(name) : "_"
        summary := scope " parent=" parent " kind=" cls " role=" role (candidate ? " " candidate : "")
        q := [root], i := 1, meshes := "", fx := "", parts := 0, joints := 0
        first := 0
        while i <= q.Length && q.Length <= 384 {
            node := q[i++]
            kind := ReadClassName(node)
            if node != root && (kind = "Model" || kind = "WorldModel" || kind = "Tool") {
                if kind != "Tool"
                    this.Visit(node,scope,id,depth+1)
                continue
            }
            if RegExMatch(kind, "^(?:Part|MeshPart|UnionOperation|WedgePart)$") {
                parts++
                partName := ReadInstanceName(node)
                if !first || partName = "Head"
                    first := node
                ; Only a named part under this player's equipped tool can
                ; anchor a match. Never use a shared or guessed bobber.
                if scope = "rod" && partName = "bobber"
                    this.bobbers.Push({id: this.Ordinal(node), pos: ReadPartWorldPosition(node)})
            }
            if kind = "MeshPart" || kind = "SpecialMesh" {
                mesh := this.Asset(node,kind,"MeshId")
                tex := kind = "MeshPart" ? this.Asset(node,kind,"Texture") : "-"
                meshes .= mesh "/" tex "|"
            } else if kind = "ParticleEmitter"
                fx .= this.Asset(node,kind,"Texture") "|"
            else if kind = "Attachment"
                joints++
            if RegExMatch(kind, "^(?:Tool|Model|Folder|WorldModel|Part|MeshPart|WedgePart|UnionOperation|Attachment|Bone|ViewportFrame|Configuration)$") {
                for child in ReadChildren(node)
                    q.Push(child)
            }
        }
        summary .= " parts=" parts " attachments=" joints " mesh/tex=" Sort(RTrim(meshes,"|"),"D|")
            . " particles=" Sort(RTrim(fx,"|"),"D|") " capped=" (i<=q.Length)
        this.frame[id] := summary
        if i <= q.Length
            this.complete := false
        if first && scope != "panel" {
            pos := ReadPartWorldPosition(first)
            if this.rows.Has(id)
                this.rows[id].pos := pos
            if pos && this.origin {
                dy := pos["y"]-this.origin["y"]
                if Abs(dy) < 120 && Abs(pos["x"]-this.origin["x"]) < 150 && Abs(pos["z"]-this.origin["z"]) < 150
                    this.height[id] := Round(dy,1)
            }
        }
    }

    Candidates(root, scope, groups := false) {
        if !root
            return
        for child in ReadChildren(root) {
            if this.visited.Has(child)
                continue
            kind := ReadClassName(child)
            if !RegExMatch(kind,"^(?:Model|MeshPart|Part|Folder|WorldModel|ViewportFrame)$")
                continue
            name := ReadInstanceName(child)
            if groups && kind = "Folder" && RegExMatch(name, HookModels.group) {
                this.Candidates(child, scope "/" StrLower(name))
                continue
            }
            if kind = "Folder" || (kind = "Model" && FindChildByClass(child,"Humanoid"))
                continue
            if scope = "active" && kind = "Model" {
                ; Remember even unlabelled models from before the bite. A
                ; delayed name or child load must not turn one into a new fish.
                if this.beforeBite
                    this.priorActive[child] := true
                ; Unknown species with a fish submodel can compete with a
                ; known candidate. Keep them as blockers without naming them.
                sub := FindChildByNameCI(child, "fish")
                shaped := sub && ReadClassName(sub) = "Model"
                info := ReelResilience.FishName(name)
                if shaped || info {
                    id := this.Ordinal(child)
                    if this.priorActive.Has(child)
                        this.match.before[id] := true
                    this.rows[id] := {species: info ? info.species : "", shaped: shaped, pos: 0}
                    this.Visit(child,scope,0)
                    continue
                }
            }
            ; A transient effect may have an opaque name. Count only new
            ; non-character models within a short distance of the local rod.
            nearby := false
            if !this.started
                this.initial[child] := true
            else if !this.initial.Has(child) && this.origin && (kind = "Model" || kind = "MeshPart") {
                part := kind = "MeshPart" ? child : FindChildByClass(child, "MeshPart")
                if !part && kind = "Model"
                    part := FindChildByClass(child, "Part")
                if part && (p := ReadPartWorldPosition(part))
                    nearby := Abs(p["x"]-this.origin["x"]) < 60 && Abs(p["y"]-this.origin["y"]) < 60
                        && Abs(p["z"]-this.origin["z"]) < 60
            }
            if nearby || this.ids.Has(child) || RegExMatch(name,HookModels.tag) || HookWatch.Identify(name)
                || (scope = "panel" && (kind = "ViewportFrame" || kind = "WorldModel"))
                this.Visit(child,scope,0)
        }
    }

    Sample(w) {
        this.frame := Map(), this.height := Map(), this.visited := Map()
        this.rows := Map(), this.bobbers := []
        this.beforeBite := w.hook < 0 && (w.lastState = 3 || w.lastState = 4 || w.lastState = 5)
        world := GetWorkspaceRoot()
        active := GetActiveFolder()
        this.complete := w.stateRead && world && active && ReadParent(active) = world
        this.origin := ReadPartWorldPosition(FindChildByName(w.char,"HumanoidRootPart"))
        if ReadParent(w.tool) = w.char
            this.Visit(w.tool,"rod",0)
        this.Candidates(active,"active",true)
        this.Candidates(w.char,"character")
        this.Candidates(FindChildByClass(world,"Camera"),"camera",true)
        this.Candidates(world,"scene",true)
        if (ann := FindHudAnnouncementsRoot())
            this.Candidates(FindChildByNameCI(ann,"catch"),"panel")
        this.started := true
        ms := Round(ReelClockMs()-w.start)
        this.Compare(w, this.frame, ms)
        this.Associate(w, ms)
    }

    Associate(w, ms) {
        tracker := this.match
        prior := tracker.status
        anchor := this.bobbers.Length = 1 ? this.bobbers[1] : 0
        finished := w.result != "" || RegExMatch(w.phase,"^(?:finishing|closing|after)$")
        pick := tracker.Step(ms, w.lastState, w.hook >= 0, finished, anchor, this.rows, this.complete)
        if tracker.status != prior || ms >= this.nextGap {
            ; Distances only. The observer never writes world coordinates.
            for id, gap in tracker.gaps
                w.Log("bobber_gap id=" id " xz=" Round(gap.xz,2) " dy=" Round(gap.dy,2) " d=" Round(gap.d,2))
            this.nextGap := ms + (tracker.started && ms-tracker.onset < 600 ? 75 : 1000)
        }
        if prior != tracker.status
            w.Log("association=" tracker.status (pick ? " id=" pick " species=" tracker.species : ""))
        if tracker.atClose && !this.releaseChecked
            this.CheckRelease(w, ms)
        ; Compare only after the decision has been frozen. A matching name
        ; is a species check, not independent evidence of ownership.
        if !this.noticeChecked && w.result != "" {
            this.noticeChecked := true
            actual := ReelResilience.Species(w.result)
            check := !tracker.atClose ? "no_estimate" : !actual ? "unknown_notice"
                : actual = tracker.species ? "same_species" : "different_species"
            w.Log("association_check=" check)
        }
    }

    ; Post-catch evidence only. Require two complete samples with both the
    ; selected fish and the rod's bobber absent, starting in the same poll.
    CheckRelease(w, ms) {
        fishGone := !this.frame.Has(this.match.atClose)
        bobberGone := !this.bobbers.Length
        if !this.complete || ms-this.match.lastMs > HookMatch.maxGapMs
            outcome := "inconclusive"
        else if fishGone != bobberGone
            outcome := "different_polls"
        else if !fishGone {
            this.releaseFirst := 0
            return
        } else if !this.releaseFirst {
            this.releaseFirst := ms
            return
        } else
            outcome := "same_poll first_missing_ms=" this.releaseFirst
        this.releaseChecked := true
        w.Log("association_release=" outcome)
    }

    Compare(w, frame, ms) {
        for id, desc in frame {
            if this.missing.Has(id)
                this.missing.Delete(id)
            if !this.last.Has(id)
                w.Log("appear id=" id " " desc)
            else if this.last[id] != desc
                w.Log("change id=" id " " desc)
            this.last[id] := desc
        }
        vanished := []
        for id in this.last {
            if frame.Has(id)
                continue
            if !this.complete {
                if this.missing.Has(id)
                    this.missing.Delete(id)
                continue
            }
            if !this.missing.Has(id)
                this.missing[id] := ms
            else
                vanished.Push(id)
        }
        for id in vanished {
            w.Log("absent id=" id " first_missing_ms=" this.missing[id])
            this.last.Delete(id)
            this.missing.Delete(id)
        }
        for id, dy in this.height {
            if !this.peaks.Has(id) || Abs(this.peaks[id]-dy) >= 0.2 {
                w.Log("height id=" id " relative_y=" dy)
                this.peaks[id] := dy
            }
        }
    }
}
