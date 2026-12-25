; SPDX-License-Identifier: AGPL-3.0-only
#Requires AutoHotkey v2.0
; --watch observes one Cinder reel. ProbeRun handles local readiness,
; then returns from this callback without starting the macro or loading a profile.
global watchFn := WatchReelRun
#Include ProbeReel.ahk

WatchReelRun() {
    try {
        if A_Args.Length != 1 || A_Args[1] != "--watch" {
            ProbeLog("watch stopped reason=expected_watch_flag")
            return
        }
        if !WatchCinderHotbar() {
            ProbeLog("watch stopped reason=expected_cinder_hotbar")
            return
        }
        ReelResilience.Load()
        WatchOneReel()
    } catch {
        ; Reader exceptions can contain paths, addresses or unexpected text.
        ProbeLog("watch stopped reason=read_failure")
        ExitApp(2)
    }
}

WatchCinderHotbar() => RegExMatch(Trim(GetHotbarRodName()), "i)^(?:Hasty )?Cinder Block Rod\z")

WatchOneReel() {
    start := ReelClockMs(), deadline := start + 100000
    evidence := {named: false, aggregate: false, before: false}
    ProbeLog("watch ready hotbar=cinder")
    nextCheck := start, equipped := false
    loop {
        now := ReelClockMs()
        if now >= deadline {
            ProbeLog("watch stopped reason=hook_timeout")
            return
        }
        if !equipped && GetEquippedToolName() = "Cinder Block Rod" {
            equipped := true
            nextCheck := now
        }
        ctx := equipped ? GetReelBarContext() : 0
        if ctx && HasActiveFishingContext(ctx)
            break
        if now >= nextCheck {
            WatchSnapshot(equipped ? "before" : "waiting", start, 0, evidence)
            nextCheck := now + 1500
        }
        Sleep(100)
    }

    hook := now, deadline := hook + 210000, nextCheck := hook + 1500
    baseline := WatchSnapshot("hooked", start, ctx, evidence)
    lastSeen := hook, middle := false, ended := false
    while ReelClockMs() < deadline {
        Sleep(100)
        ctx := GetReelBarContext()
        if !ctx || !HasActiveFishingContext(ctx) {
            if ReelClockMs() - lastSeen >= 350 {
                ended := true
                break
            }
            continue
        }
        lastSeen := ReelClockMs()
        if lastSeen < nextCheck || lastSeen >= deadline
            continue
        ; The main profiler owns the trajectory. Only use progress for staging.
        progress := middle ? "" : GetFishingCompletionPercent()
        mid := !middle && (IsNumber(progress) ? progress >= 50 : lastSeen-hook >= 15000)
        WatchSnapshot(mid ? "middle" : "active", start, ctx, evidence)
        middle := middle || mid
        nextCheck := lastSeen + 1500
    }

    if ended {
        ; A catch popup may arrive late. Stop looking when a new reel appears.
        untilMs := Min(deadline, ReelClockMs() + 2000)
        result := ""
        while ReelClockMs() < untilMs && !IsReelGuiVisible() {
            notice := ReelObservation.Announcement()
            if notice != baseline.snap.before && ReelResilience.Species(notice) {
                result := notice
                break
            }
            Sleep(100)
        }
        if !IsReelGuiVisible() && ReelClockMs() < deadline
            WatchSnapshot("after", start, 0, evidence)
        ; Always use equipment and buffs at hook time for the partial estimate.
        ProbeLog("estimate " ReelObservation.Describe(baseline.snap, result, baseline.cards))
    }
    ProbeLog(Format("end={} hookMs={} namedR={} finalR={}",
        ended ? "reel_closed" : "reel_timeout", Round(lastSeen-hook), evidence.named,
        evidence.aggregate ? "candidate_only" : "not_seen_in_allowed_fields"))
}

WatchSnapshot(stage, start, ctx, evidence) {
    began := ReelClockMs()
    tool := FindChildByClass(GetCharacterModel(), "Tool")
    equipped := tool && ReadInstanceName(tool) = "Cinder Block Rod"
    if !equipped && (ctx || !WatchCinderHotbar())
        throw Error("Cinder unavailable")
    snap := ReelObservation.Capture()
    if equipped && snap.rod != "Cinder Block Rod"
        throw Error("Equipment changed")
    snap.rod := "Cinder Block Rod"
    snap.bait := ReelResilience.Clean(snap.bait)
    if snap.bait != "None" && !ReelResilience.tables["bait"].Has(snap.bait)
        snap.bait := "unknown"
    if !RegExMatch(snap.weather, "i)^(?:Clear|Rain|Rainy|Windy|Stormy|Foggy|None)\z")
        snap.weather := "unknown"
    cards := ReelObservation.CardStats(snap)
    ; Describe emits only matched status/enchant names. Never print raw HUD text.
    ProbeLog("snapshot " stage " ms=" Round(began-start) " equipped=" equipped " statuses=" snap.statuses.Length
        " " ReelObservation.Describe(snap, "", cards))
    expanded := stage = "hooked" || stage = "middle" || stage = "after" || (stage = "before" && !evidence.before)
    if expanded {
        if stage = "before"
            evidence.before := true
        ; Only descendants of this rod and reel, plus the local player's own
        ; stat folders. Never emit arbitrary object names, paths or text.
        roots := ReelFields.Roots()
        for scope in ["tool", "reel", "stats", "public"] {
            if !roots[scope] || (scope = "tool" && !equipped)
                continue
            queue := [roots[scope]]
            i := 1, count := 0
            while i <= queue.Length && count < 4096 {
                parent := queue[i++]
                children := ReadChildren(parent)
                count += children.Length
                WatchFields(stage, scope, parent, evidence, children)
                for child in children
                    queue.Push(child)
            }
            ProbeLog("coverage " stage " " scope " nodes=" count " capped=" (i <= queue.Length))
        }
    } else if equipped {
        WatchFields(stage, "rod", tool, evidence)
        WatchFields(stage, "values", FindChildByNameCI(tool, "values"), evidence)
    }
    if ctx && !expanded {
        WatchFields(stage, "reel", GetReelGui(), evidence)
        WatchFields(stage, "bar", ctx.bar, evidence)
        WatchFields(stage, "fish", ctx.fish, evidence)
        WatchFields(stage, "playerbar", ctx.playerbar, evidence)
    }
    ProbeLog("snapshot_cost " stage " ms=" Round(ReelClockMs()-began, 2))
    return {snap: snap, cards: cards}
}

; Inspect only immediate children of the equipped rod, its values and the
; visible reel controls. Card values are components, never proof of final R.
WatchFields(stage, scope, parent, evidence, children := unset) {
    if !parent
        return
    for node in (IsSet(children) ? children : ReadChildren(parent)) {
        key := StrLower(RegExReplace(ReadInstanceName(node), "[ _-]", ""))
        isR := RegExMatch(key, "^(?:base|fish|rod|bait|bonus|current|effective|final|total|reel|active|hooked|player|true){0,2}resilience(?:bonus|modifier|multiplier)?\z")
        if !isR && !RegExMatch(key, "^(?:power|casted|lure|bite|time|state|control|luck|strength|lurespeed|fishspeed|progress|progressspeed|trueprogressspeed|difficulty|reeling|hooked|tension|velocity|fishvelocity|fishposition|fishgoal|targetposition|barvelocity|barposition|acceleration|bounce|agility|fishweight|maxkg|reelspeed|resist|resistance)\z")
            continue
        if (scope = "public" || scope = "stats") && RegExMatch(key, "^(?:time|state|power|velocity)\z")
            continue
        kind := ReadClassName(node)
        if kind = "NumberValue" || kind = "IntValue" || (kind = "BoolValue" && !isR) {
            ReelFields.Numeric(stage, scope, key, node, kind)
        } else if kind = "TextLabel" && (isR || key = "progressspeed" || key = "trueprogressspeed") {
            label := Trim(StripGuiMarkup(ReadGuiText(node)))
            if !RegExMatch(label, "i)^(?:Resilience:\s*)?([+-]?\d{1,5}(?:\.\d{1,6})?)(%?)(?:\s+(?:True )?Progress Speed)?\z", &m)
                continue
            ProbeLog("label " stage " " scope " " key " " Number(m[1]) m[2])
        } else
            continue
        if isR {
            evidence.named := true
            if RegExMatch(key, "^(?:effective|final|total)resilience\z")
                evidence.aggregate := true
        }
    }
}
