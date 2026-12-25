#Requires AutoHotkey v2.0
#SingleInstance Ignore
#NoTrayIcon
; With no arguments, report readiness only. --fields inspects fishing fields.
; --active reads the current local reel once without casting or taking focus.
; --requiem runs the ordinary Requiem replay only, with simulated inputs.
; --once "equipped rod name" runs one ordinary cast. --compare adds snapshots
; for the full-width Cinder Block Rod. --profile uses the production reel loop
; and records numeric observations in memory until the end of one cast.
; Keep LoadSettings / MigrateAllConfigs away from the user's profile.
probeProfile := A_AppData "\OpenMacro\XTernal\settings.json"
EnvSet("APPDATA", A_Temp "\Hikari-Reel-Probe")
#Include ..\library\JSON.ahk
#Include ..\library\DownloadAsync.ahk
#Include ..\shared\Constants.ahk
#Include ..\shared\Settings.ahk
#Include ..\shared\Update.ahk
#Include ..\shared\Process.ahk
#Include ..\shared\Read.ahk
#Include ..\shared\OffsetsRemote.ahk
#Include ..\shared\Memory.ahk
#Include ..\shared\Totem.ahk
#Include ..\shared\Hunt.ahk
#Include ..\shared\HumpbackSpawn.ahk
#Include ..\shared\HikariChangelog.ahk
#Include ..\shared\Appraise.ahk
#Include ..\shared\TreasureAppraise.ahk
#Include ..\shared\Buff.ahk
#Include ..\shared\Enchant.ahk
#Include ..\shared\FastLrClick.ahk
#Include ..\shared\Hotkeys.ahk
#Include ..\shared\Fish.ahk
#Include ..\shared\ReelObservation.ahk
#Include ..\shared\Webhook.ahk
#Include ..\shared\Telemetry.ahk
#Include ..\library\Discord\DiscordBuilder.ahk
#Include ..\ui\Dialogs\AdvSettingsDialog.ahk
#Include ..\ui\Gui.ahk
#Include ReelFields.ahk
#Include ReelProfile.ahk
#Include TerminusReplay.ahk
#Include KrakenReplay.ahk
#Include ReelWallReplay.ahk
#Include RequiemReplay.ahk
#Include OppressorPhysics.ahk

global Macro := CreateFishingMacro(), Controller := NormalFishingController()
global g_HostHeadless := true, Dreambreaker := false
try {
    if IsSet(watchFn)
        ProbeRun()
    else if A_Args.Length = 1 && A_Args[1] = "--timing"
        ProbeWindowTiming()
    else if A_Args.Length = 1 && A_Args[1] = "--replay"
        ProbeReplay()
    else if A_Args.Length = 1 && A_Args[1] = "--requiem"
        ProbeRequiemReplay()
    else
        ProbeRun()
} catch as err {
    ProbeLog("stopped line=" err.Line " type=" Type(err))
    if A_Args.Length = 1 && (A_Args[1] = "--replay" || A_Args[1] = "--requiem")
        ProbeLog(err.Message " " err.Stack)
    ExitApp(2)
}
ExitApp()

ProbeLog(msg) => FileAppend(msg Chr(10), "*", "UTF-8")

; Read-only comparison, no game input, cursor movement or process attachment.
ProbeWindowTiming() {
    hwnd := GetRobloxGameHwnd()
    if !hwnd
        throw Error("No game window")
    for cached in [false, true] {
        samples := ""
        loop 50 {
            start := ReelClockMs()
            if !GetRobloxClientScreenRect(&l, &t, &w, &h, cached ? hwnd : 0)
                throw Error("Unavailable game client")
            samples .= Format("{:.4f}|", ReelClockMs()-start)
        }
        values := StrSplit(Sort(RTrim(samples, "|"), "N D|"), "|")
        ProbeLog("cached=" cached " median_ms=" values[25] " p95_ms=" values[48])
    }
}

; Offline replays use only the two recordings and the equipment displayed
; alongside them. No Roblox connection or simulated button events.
ProbeReplay() {
    global Macro, Controller, MAIN, ReelFishText, ReelStatText, StatusText
    ; Deliberately stale imported profile, no button, full-width bar.
    MAIN["completion_threshold"] := 5
    MAIN["cast_timeout_ms"] := 5000
    MAIN["shake_interval_ms"] := 999
    MAIN["cast_mode"] := "short"
    Macro.cycleEnabled := true
    StatusText := {Value:""}
    InitializeCastCycle()
    if Macro.ActivatedUiNav || StatusText.Value != "상태: 투척 준비"
        throw Error("Navigation or SHAKE started without a button")
    Macro.phase := "SHAKE", Macro.rodState.code := 5
    UpdateMacroStatus(GetMacroDisplayStatus())
    if StatusText.Value != "상태: 캐스팅 중 · SHAKE · 5"
        throw Error("Missing shake state display")
    Macro.rodState.Reset()
    if Macro.castWaitTimeoutMs != 15000 || Macro.shakingIntervalMs != 25 || Macro.castThreshold != 20
        throw Error("Legacy profile affected ordinary cast")
    Macro.phase := "FISHING"
    Macro.reelSession := session := ReplayFullBar(Controller)
    ; Fake status controls exercise the actual GUI text updates, without
    ; creating a window, enabling debug logging or attaching to a process.
    ReelFishText := {Value:""}, ReelStatText := {Value:""}
    Macro.reelObservation := ReplayObservation()
    session.PublishStatus()
    if ReelFishText.Value != "Red Snapper · Translucent" || !InStr(ReelStatText.Value, "10.2 kg")
        || !InStr(ReelStatText.Value, "Resilience 126.66")
        throw Error("Live catch missing from status")
    UpdateFishingPhase(session)
    if !session.controlled || Macro.isHolding || Macro.completionReached
        throw Error("Invalid ordinary control")
    if Abs(Controller.tracker.resilience - 1.2666) > 1e-8
        throw Error("Verified points not delivered to the controller")
    session.ctx.sampleAt += 151
    UpdateFishingPhase(session)
    if Controller.tracker.resilience || Controller.tracker.resilienceDelta
        throw Error("Stale measurement survived the freshness limit")
    ProbeLog("Verified measurement and stale-reading fallback passed")
    ; A short HUD interruption must release control without losing a live
    ; reel. A near-final 9 still requires unrounded completion evidence.
    Macro.rodState := state := ReplayRodState()
    state.value := 8
    session.visible := false
    Macro.fishingLostAt := A_TickCount-150
    UpdateFishingPhase(session)
    UpdateMacroStatus(GetMacroDisplayStatus())
    if Macro.phase != "FISHING" || Macro.fishLostCount || Macro.isHolding || StatusText.Value != "상태: 릴 확인 중 · 8"
        throw Error("Live reel interruption classified as a loss")
    session.visible := true
    state.value := 9, session.progress := 99.576
    UpdateFishingPhase(session)
    if Macro.fishingLostAt || Macro.completionReached || Macro.fishCaughtCount
        throw Error("State 9 or rounded progress counted as success")
    session.progress := 99.8
    UpdateFishingPhase(session)
    if !Macro.completionReached || Macro.phase != "FISHING"
        throw Error("Early exit on visible reel")
    state.value := 3
    Macro.fishingLostAt := A_TickCount-900
    UpdateFishingPhase(session)
    UpdateMacroStatus(GetMacroDisplayStatus())
    if Macro.phase != "FISHING" || Macro.fishCaughtCount || Macro.fishingLostAt || StatusText.Value != "상태: 포획 마무리 · 3"
        throw Error("State 3 recast through a visible closing reel")
    session.visible := false
    Macro.fishingLostAt := A_TickCount - 200
    UpdateFishingPhase(session)
    if Macro.phase != "DONE" || Macro.reelSession || Macro.fishCaughtCount != 1
        throw Error("Completion not recorded")
    if Macro.reelObservation || InStr(ReelFishText.Value, "Snapper") || InStr(ReelStatText.Value, "126.66")
        throw Error("Completed catch retained in status")
    ProbeLog("Live status and end-of-cast reset passed")
    ProbeLog("Ordinary profile and completion replay passed")
    Macro.phase := "FISHING", state.value := 8
    Macro.reelSession := session := ReplayFullBar(Controller)
    session.visible := false
    Macro.fishingLostAt := A_TickCount - 400
    UpdateFishingPhase(session)
    if Macro.phase != "DONE" || Macro.fishLostCount != 1 || Macro.fishCaughtCount != 1 || state.code
        throw Error("Stuck state prevented a single loss or leaked into the next cast")
    Macro.rodState := RodState()
    ProbeLog("Rod-state grace, near-final 9, visible 3 and missing-HUD timeout passed")
    ProbeHalibutReplay()
    ProbeNoiseformReplay()
    OppressorPhysics.Compare()
    ProbeHarpoonReplay()
    ProbeKrakenReplay()
    ProbeWallReplay()
    ProbeTerminusReplay()
    for row in [["northstar-sea-bass","Northstar Line","Windy",25,170],
                ["cinder-bluefin-tuna","Cinder Block Rod","Clear",1000,1095]] {
        log := FileRead(A_ScriptDir "\fixtures\" row[1] ".txt", "UTF-8")
        if !RegExMatch(log, "m)^catch=([^\r\n]+)", &m)
            throw Error("Missing catch")
        baitName := ReelObservation.ParseBait("Current Bait: Obsidian-Bone [×4,190]")
        snap := {rod: row[2], bait: baitName, weather: row[3], hotbar: row[2],
            statuses:["Exalted", "Blessed"], before:""}
        output := ReelObservation.Describe(snap, m[1], {rod:row[4], bait:55})
        ProbeLog(output)
        if baitName != "Obsidian-Bone" || !InStr(output, "partial points=" row[5] ".00")
            throw Error("Fixture mismatch")
        snap.hotbar := "Resilient " row[2]
        if !InStr(ReelObservation.Describe(snap, m[1]), "partial points=" (row[5]+35) ".00")
            throw Error("Enchant prefix")
        snap.before := m[1]
        if !InStr(ReelObservation.Describe(snap, m[1]), "R=unknown")
            throw Error("Stale popup accepted")
    }
}

; Exercise the production hover path without calling any OS mouse functions.
class ReplayHarpoonMotion extends HarpoonMouse {
    __New(pt, scenario := "normal") {
        this.x := pt.x, this.y := pt.y
        this.path := "", this.moves := 0
        this.scenario := scenario
    }

    Ready() => this.scenario != "manual" && (this.scenario != "focus" || !this.moves)
    Inside(pt) {
        pt.cursorX := this.x, pt.cursorY := this.y
        return HarpoonMouse.Contains(pt,this.x,this.y)
    }
    MoveTo(x,y) {
        if this.scenario != "frozen"
            this.x := x, this.y := y
    }
    SendMotion(packet) {
        off := A_PtrSize
        if packet.Size != (off = 8 ? 40 : 28) || NumGet(packet,0,"UInt") != 0
            || NumGet(packet,off+8,"UInt") != 0 || NumGet(packet,off+12,"UInt") != 0x2001
            throw Error("Unexpected INPUT layout or motion flags")
        dx := NumGet(packet,off,"Int"), dy := NumGet(packet,off+4,"Int")
        this.moves++
        this.path .= dx "," dy "/"
        switch this.scenario {
            case "blocked": return false
            case "frozen": return true
            case "escaped": this.x += 200
            case "slow": this.x += Round(dx/2), this.y += Round(dy/2)
            case "fast": this.x += 2*dx, this.y += 2*dy
            default: this.x += dx, this.y += dy
        }
        return true
    }
}

ProbeHarpoonMotion(pt) {
    for kind in ["normal","slow","fast","manual","focus","blocked","frozen","escaped"] {
        m := ReplayHarpoonMotion(pt,kind)
        ok := m.Refresh(pt)
        if kind = "normal" || kind = "slow" || kind = "fast" {
            if !ok || m.path != "2,0/-3,1/1,-1/" || pt.hoverMoves != 3 || pt.hoverChanges != 3
                || m.x != pt.x || m.y != pt.y
                throw Error("Incorrect hover path or final position on " kind)
        } else if ok || (kind = "manual" && m.moves) || (kind != "frozen" && m.moves > 1)
            throw Error("Unsafe hover after " kind)
    }
    m := ReplayHarpoonMotion(pt)
    m.x += 100
    if m.Refresh(pt) || m.moves
        throw Error("Hover pulled an outside pointer back onto a target")
    small := pt.Clone(), small.room := small.radius := 6
    m := ReplayHarpoonMotion(small)
    if !m.Refresh(small) || m.path != "1,0/-1,1/0,-1/" || m.x != small.x || m.y != small.y
        throw Error("First-scan 20 px PULL did not get bounded relative movement")
    edge := pt.Clone(), edge.room := 1
    m := ReplayHarpoonMotion(edge)
    if !m.Refresh(edge) || m.moves || edge.hoverChanges != 3 || m.x != edge.x
        throw Error("Tiny target did not use bounded motion")
    edge.room := 0
    if m.Refresh(edge)
        throw Error("Client edge allowed an out-of-bounds move")
}

; The real MacroLoop and status UI, with no active game window or pointer.
class ReplayHarpoonInput {
    attachedNow := true
    Attached() => this.attachedNow
    Ready() => false
}

ProbeHarpoonReplay() {
    global Macro, MAIN, HarpoonStatusText, USERPREFS, APPDATA_DIR
    saved := MAIN, savedPrefs := USERPREFS
    USERPREFS := Map("reel_debug_enabled",0, "reel_debug_log",1)
    MAIN := MAIN.Clone()
    Macro := CreateFishingMacro()
    mg := Gui()
    HarpoonStatusText := mg.AddText("w820 h50")
    try {
        if IsLikelyWindowUseGuiName("harpoonMinigame") || IsLikelyWindowUseGuiName("HarpoonCrosshair")
            || IsLikelyWindowUseGuiName("HarpoonGunMobile") || !IsLikelyWindowUseGuiName("stab")
            throw Error("Harpoon and spear screens overlap")
        r := {x:1097,y:340,w:120,h:120}, vp := {w:1920,h:1080}
        p := HarpoonMouse.Project(r,0,0,1920,1080,vp)
        second := HarpoonMouse.Project(r,-1280,30,1280,720,vp)
        if !p || p.x != 1157 || p.y != 400 || !second || second.x != -509 || second.y != 297
            || !HarpoonMouse.Contains(second,-509,297) || HarpoonMouse.Contains(second,-480,297)
            || HarpoonMouse.Project({x:2000,y:300,w:40,h:40},0,0,1920,1080,vp)
            throw Error("Harpoon viewport, DPI or client bounds")
        ProbeHarpoonMotion(p)
        ProbeHarpoonMotion(second)
        ProbeLog("Harpoon relative motion, non-coalescing flags, pointer speeds and interruption guards passed")
        MAIN["harpoon_use_enabled"] := MAIN["window_use_enabled"] := 0
        StartHarpoonMacro()
        if Macro.harpoon || Macro.cycleEnabled
            throw Error("Disabled gun started")
        MAIN["harpoon_use_enabled"] := 1
        for end in ["stop","toggle","disconnect"] {
            StartHarpoonMacro()
            run := Macro.harpoon
            if Macro.phase != "HARPOON" || !run.Current() || !InStr(HarpoonStatusText.Value,"발사 대기")
                throw Error("Harpoon start failed")
            if !run.trace || run.trace.file.path != APPDATA_DIR "\harpoon-debug.log"
                || !InStr(HarpoonStatusText.Value,"파일 로그 켜짐")
                throw Error("Harpoon log requires an overlay or uses the wrong file")
            run.input := ReplayHarpoonInput()
            MacroLoop()
            if !InStr(HarpoonStatusText.Value,"활성화 대기") || run.clicks
                throw Error("Missing inactive-window gate")
            opened := run.trace.file
            USERPREFS["reel_debug_log"] := 0
            MacroLoop()
            if run.trace || !opened.closed
                throw Error("Harpoon log not closed on live toggle")
            USERPREFS["reel_debug_log"] := 1
            MacroLoop()
            if !run.trace || run.trace.file.closed
                throw Error("Harpoon log not restarted on live toggle")
            if end = "stop" {
                opened := run.trace.file
                CloseHarpoonLogOnExit()
                if run.trace || !opened.closed
                    throw Error("Harpoon exit handler left a file pending")
                MacroLoop()
            }
            opened := run.trace.file
            run.status := "PULL", run.clicks := 3, run.progress := 73.6
            UpdateWindowHarpoonStatusUi()
            if !InStr(HarpoonStatusText.Value,"73.6%") || !InStr(HarpoonStatusText.Value,"클릭 3회")
                throw Error("Harpoon progress or click count missing")
            if end = "stop"
                StopHarpoonMacro(false)
            else {
                if end = "toggle"
                    MAIN["harpoon_use_enabled"] := 0
                else
                    run.input.attachedNow := false
                MacroLoop()
            }
            if run.trace || !opened.closed
                throw Error("Harpoon log not closed on " end)
            if Macro.harpoon || Macro.cycleEnabled || Macro.phase != "OFF" || run.Current()
                throw Error("Harpoon not stopped on " end)
            MAIN["harpoon_use_enabled"] := 1
        }
        Macro.phase := "FISHING", Macro.cycleEnabled := true
        StopHarpoonMacro(false)
        if !Macro.cycleEnabled || Macro.phase != "FISHING"
            throw Error("Harpoon switch stopped another mode")
        ProbeLog("Harpoon UI, viewport scaling, spear exclusion, file-only logging, live toggles, stop, exit and detach passed")
    } finally {
        Macro := CreateFishingMacro()
        MAIN := saved, USERPREFS := savedPrefs
        HarpoonStatusText := 0
        mg.Destroy()
    }
}

ProbeHalibutReplay() {
    global Controller, Macro, MAIN, ReelGroup, ReelStatText
    for text in ["Starforged Spirit Halibut Harpoon", "<b>Halibut</b>`nHarpoon", "HALIBUT HARPOON"] {
        if !IsHalibutHarpoonRodText(text) || !IsHalibutHarpoonRodText(ExtractPureRodName(text))
            throw Error("Missed rod display name")
    }
    for text in ["Harpoon Gun", "Halibut Harpoon Gun", "Big Halibut", "Halibut Harpooner"] {
        if IsHalibutHarpoonRodText(text) || IsHalibutHarpoonRodText(ExtractPureRodName(text))
            throw Error("False Halibut rod match")
    }
    ; Full width throughout UpdateFishingPhase keeps this replay input-free.
    Controller := HalibutHarpoonController()
    Macro.ActivatedUiNav := Macro.cycleEnabled := true
    MAIN["completion_threshold"] := 98
    InitializeCastCycle()
    if Macro.castWaitTimeoutMs != 5000 || Macro.shakingIntervalMs != 999 || Macro.castThreshold != 2
        throw Error("Halibut lost configured cast profile")
    ReelGroup := {Text:"릴 상태"}
    Macro.phase := "FISHING"
    Macro.reelSession := session := ReplayFullBar(Controller)
    Macro.reelObservation := ReplayObservation()
    session.PublishStatus()
    UpdateFishingPhase(session)
    if !session.controlled || Controller.guide.mode != "full_width" || Macro.isHolding
        || Abs(Controller.tracker.resilience-1.2666)>1e-8
        throw Error("Halibut fast loop or verified stat missing")
    Controller.guide.Frame({bar:0.5,width:0.4,fish:0.48,fishHalf:0.005},{id:4,x:0.60,half:0.03})
    UpdateMacroStatus("FISHING")
    if !InStr(ReelGroup.Text, "동시 포착 중") || !InStr(ReelStatText.Value,"126.66")
        throw Error("Missing Halibut status")
    session.progress := 98.1
    UpdateFishingPhase(session)
    if !Macro.completionReached || IsNumber(Controller.guide.warnX)
        throw Error("Halibut completion or warning reset failed")
    session.visible := false
    Macro.fishingLostAt := A_TickCount-200
    UpdateFishingPhase(session)
    UpdateMacroStatus("DONE")
    if Macro.reelSession || Macro.reelObservation || Macro.isHolding || ReelGroup.Text != "릴 상태"
        throw Error("Halibut session leaked")
    ProbeLog("Halibut identification, cast preferences, reel, status and completion passed")
}

ProbeNoiseformReplay() {
    global Controller, Macro, MAIN, ReelGroup, ReelStatText, APPDATA_DIR
    for label in ["Noiseform","Chromatic Noiseform","<b>NOISE</b>`nFORM","Noise-Form"] {
        if !IsNoiseformRodText(label) || ExtractPureRodName(label) != "Noiseform"
            throw Error("Noiseform label missed")
    }
    for label in ["Noiseformer","White Noise","Star Noiseformless"] {
        if IsNoiseformRodText(label) || ExtractPureRodName(label) = "Noiseform"
            throw Error("Matched another rod")
    }
    Controller := NoiseformController()
    Macro.ActivatedUiNav := Macro.cycleEnabled := true
    MAIN["completion_threshold"] := 98
    InitializeCastCycle()
    if Macro.castWaitTimeoutMs != 5000 || Macro.shakingIntervalMs != 999 || Macro.castThreshold != 2
        throw Error("Noiseform lost configured profile")
    Macro.phase := "FISHING"
    Macro.reelSession := session := ReplayFullBar(Controller)
    Macro.reelObservation := ReplayObservation()
    session.PublishStatus()
    UpdateFishingPhase(session)
    if !session.controlled || Macro.isHolding || Controller.guide.mode != "full_width"
        || Abs(Controller.tracker.resilience-1.2666)>1e-8
        throw Error("Noiseform full-width or stat delivery failed")
    ; Only call the pure guide for a partial-width bar. The live input
    ; functions stay on the full-width path throughout the replay.
    if !InStr(APPDATA_DIR, A_Temp "\Hikari-Reel-Probe\")
        throw Error("Probe profile missing")
    DirCreate(APPDATA_DIR)
    path := APPDATA_DIR "\noiseform-timing.log"
    size := FileExist(path) ? FileGetSize(path) : 0
    c := {bar:0.50,width:0.30,fish:0.48,fishHalf:0.005,scale:1,barV:0,dt:0.02}
    sample := {zones:[],key:"",flash:0,conflict:false,laser:false}
    g := Controller.guide
    g.Frame(c,sample,0)
    sample.zones := [{id:3,x:0.8,half:0.06,key:"A"}], sample.key := "A", sample.flash := 1
    loop 81 {
        sample.laser := A_Index=81
        g.Frame(c,sample,A_Index*20)
        g.Target(c,c.fish,c.bar)
        if A_Index=1 {
            UpdateMacroStatus("FISHING")
            if !InStr(ReelGroup.Text,"노이즈 폼") || !InStr(ReelGroup.Text,"이동까지") || !InStr(ReelStatText.Value,"126.66")
                throw Error("Missing warning wait display")
        }
    }
    UpdateMacroStatus("FISHING")
    if !InStr(ReelGroup.Text,"레이저") || !g.active
        throw Error("Missing laser display")
    session.progress := 98.2
    UpdateFishingPhase(session)
    if !Macro.completionReached || g.wave || g.active
        throw Error("Noiseform reset on completion failed")
    session.visible := false
    Macro.fishingLostAt := A_TickCount-200
    UpdateFishingPhase(session)
    UpdateMacroStatus("DONE")
    log := FileOpen(path,"r","UTF-8")
    log.Pos := size
    line := log.Read()
    log.Close()
    if !InStr(line,"laserMs=1600") || !InStr(line,"learned=1") || StrSplit(Trim(line,"`r`n"),"`n").Length!=1
        throw Error("Missing or duplicated timing summary")
    if ReelGroup.Text!="릴 상태" || Macro.reelObservation || Macro.reelSession || Macro.isHolding
        throw Error("Noiseform session leaked")
    if NoiseformController().guide.timing.delay!=1600
        throw Error("New cast did not receive timing")
    ProbeLog("Noiseform labels, profile, wait, laser, timing log and next cast passed")
}

class ReplayRodState extends RodState {
    value := 0
    Sample(*) => this.code := this.value
}

class ReplayObservation extends ActiveReel {
    Read(ctx) => {species:"Red Snapper", mutation:"Translucent", kg:10.2, points:126.66, matches:3}
}

class ReplayFullBar extends ReelStream {
    __New(owner) {
        this.owner := owner
        this.visible := true
        this.progress := 40
        this.sampleAt := 100
        this.sample := {barAddr: 3, fishAddr: 2, bar: 0.5, fish: 0.4, width: 1.0}
        this.ctx := {reel: 4, bar: 1, fish: 2, playerbar: 3, sampleAt: this.sampleAt, sample: this.sample}
    }

    Current() => this.OwnsReel()

    Read() => this.visible ? this.ctx : 0
}

; Only the fishing HUD is in scope. Do not log chat, player data, or addresses.
ProbeLabels(root, path, depth, &budget) {
    if !root || depth <= 0
        return
    for node in ReadChildren(root) {
        if --budget < 0
            return
        name := ReadInstanceName(node)
        kind := ReadClassName(node)
        key := path "/" name
        label := ""
        if (kind = "TextLabel" || kind = "TextButton")
            label := StripGuiMarkup(ReadGuiText(node))
        if (depth >= 4 || RegExMatch(key " " label, "i)resil|resist|difficulty|species|fishname|bait|agility|strength"))
            ProbeLog(key " " kind " " SubStr(label, 1, 90))
        ProbeLabels(node, key, depth-1, &budget)
    }
}

; Exercise the production path even when idle. Never print addresses or IDs.
ProbeActiveReel() {
    reader := ActiveReel()
    table := reader.ControllerTable()
    if !table {
        ProbeLog(reader.unsupported ? "active=unsupported" : "active=unavailable")
        return
    }
    if !reader.CurrentRecord(table) {
        ProbeLog("controller=ready active=idle")
        return
    }
    gui := FindPlayerGui()
    ctx := BuildReelContext(FindChildByName(gui, "reel"))
    if ctx {
        ctx.gui := gui
        reader.Refresh(ctx)
    }
    ProbeLog("controller=ready " reader.Report())
}

; Legacy equipment comparisons are only used by the separate diagnostics.
ProbeRun() {
    global Macro, Controller, MAIN, ROD, OFFSETS_PATH, RBLX_PID, RBLX_BASE, probeProfile
    global watchFn
    OFFSETS_PATH := A_ScriptDir "\..\settings\offsets.json"
    LoadOffsets()
    RBLX_PID := GetRobloxPID()
    if !RBLX_PID
        throw Error("Roblox not running")
    RBLX_BASE := GetProcessBase(RBLX_PID)
    if !TestOffsetsInMemory() || !IsInFischGame()
        throw Error("Fisch not ready with local settings")
    if A_Args.Length = 1 && A_Args[1] = "--active"
        return ProbeActiveReel()
    ROD := GetHotbarRodName()
    held := GetEquippedToolName()
    if IsSet(watchFn)
        return watchFn()
    profile := A_Args.Length && A_Args[1] = "--profile"
    if !profile
        ProbeLog("rod=" ROD " tool=" held " equipped=" IsRodEquipped() " reel=" IsReelGuiVisible())
    snap := ReelObservation.Capture()
    if !profile
        ProbeLog(ReelObservation.Describe(snap, "", ReelObservation.CardStats(snap)))
    if A_Args.Length = 1 && A_Args[1] = "--fields" {
        ReelFields.Inspect()
        return
    }
    if !A_Args.Length
        return
    compare := A_Args[1] = "--compare" && held = "Cinder Block Rod"
    if A_Args.Length != 2 || (!compare && !profile && A_Args[1] != "--once") || !ROD || !IsRodEquipped() || held != A_Args[2]
        throw Error("Expected --once and exact equipped rod")
    if IsDreambreakerRodText(held) || IsLullabyRodText(held) || IsTranquilityRodText(held) || IsPinionRodText(held)
        || IsBellonaRodText(held) || IsRequiemRodText(held) || IsNoiseformRodText(held) || IsHalibutHarpoonRodText(held) || IsStellarwaveRodText(held)
        throw Error("Ordinary rod required")
    if IsReelGuiVisible() || ResolvePowerBarPath().bar
        throw Error("Already fishing")
    if FileExist(probeProfile) {
        tuning := JSON.parse(FileRead(probeProfile, "UTF-8"))["main"]
        for key, value in tuning
            if MAIN.Has(key) && (IsNumber(value) || key = "cast_mode")
                MAIN[key] := value
    }
    MAIN["cast_on_timeout"] := 0
    MAIN["cast_timeout_ms"] := 15000
    if compare
        ReelFields.Inspect("before")
    hwnd := GetRobloxGameHwnd()
    if !hwnd || WinGetPID("ahk_id " hwnd) != RBLX_PID
        throw Error("No matching game window")
    FocusRobloxWindow()
    if !WinActive("ahk_id " hwnd)
        throw Error("Game window inactive")
    if GetEquippedToolName() != held || IsReelGuiVisible() || ResolvePowerBarPath().bar
        throw Error("Equipment or game state changed")
    if profile {
        ReelResilience.Load()
        if !ReelResilience.tables["rod"].Has(held)
            throw Error("Unrecognized equipment")
        ProbeLog("rod=" held)
    }
    start := A_TickCount, prev := "", peak := -1, samples := 0, inside := 0, checked := false, trace := []
    untilMs := compare || profile ? 210000 : 65000
    if profile
        recorder := ReelProfile(start + untilMs)
    nextSample := 0, middle := false
    Macro.cycleEnabled := true
    try {
        Controller.Reset()
        InitializeCastCycle()
        while Macro.cycleEnabled && A_TickCount-start < untilMs {
            if !WinActive("ahk_id " hwnd) || GetKeyState("Esc", "P")
                throw Error("Interrupted")
            if prev != Macro.phase {
                ProbeLog((A_TickCount-start) "ms " (prev := Macro.phase))
                if compare && (prev = "CASTED" || prev = "SHAKE")
                    ReelFields.Sample(prev, 0)
            }
            switch Macro.phase {
                case "CASTING", "CASTED", "SHAKE": UpdateCastPhase()
                case "FISHING":
                    if profile {
                        RunNormalReel(Controller, recorder)
                        break
                    }
                    UpdateFishingPhase()
                    if Macro.progressPercent != ""
                        peak := Max(peak, Macro.progressPercent)
                    if (Macro.phase = "FISHING" && (ctx := GetReelBarContext()) && (s := ReadReelCenters(ctx))) {
                        samples++
                        inside += Abs(s.fish-s.bar) <= s.width/2
                        trace.Push(Format("sample {} {:.5f} {:.5f} {}", A_TickCount-start, s.fish, s.bar, Macro.progressPercent))
                        if !checked {
                            checked := true, budget := 160
                            snap := ReelObservation.Capture()
                            ProbeLog("barWidth=" s.width)
                            ProbeLabels(GetReelGui(), "reel", 5, &budget)
                            ProbeLog("inspected=" (160-budget) " remaining=" budget)
                            if compare && s.width >= 0.999
                                ReelFields.Inspect("hooked")
                        }
                        if compare && A_TickCount >= nextSample {
                            ReelFields.Sample(A_TickCount-start, ctx)
                            nextSample := A_TickCount+2000
                        }
                        if compare && !middle && s.width >= 0.999 && Macro.progressPercent >= 45 {
                            middle := true
                            ReelFields.Inspect("middle")
                        }
                    }
                default: break
            }
            if Macro.phase != "FISHING" || !profile
                Sleep(Max(1, Min(30, MAIN["update_rate"])))
        }
    } finally {
        Macro.cycleEnabled := false
        ReleaseAllFishingMouse(true)
    }
    ProbeLog("end=" Macro.phase " caught=" Macro.fishCaughtCount " lost=" Macro.fishLostCount
        " timeouts=" Macro.castTimeoutCount (profile ? "" : " peak=" peak " inside=" inside "/" samples))
    for row in trace
        ProbeLog(row)
    if profile {
        result := ""
        if Macro.fishCaughtCount {
            loop 20 {
                result := ReelObservation.Announcement()
                if result != "" && result != snap.before
                    break
                Sleep(100)
            }
        }
        recorder.Flush()
        species := result != snap.before ? ReelResilience.Species(result) : ""
        ProbeLog("species=" (species ? species : "unconfirmed"))
        if Macro.phase != "DONE" || !Macro.fishCaughtCount
            throw Error("One cast did not complete")
        return
    }
    if Macro.phase != "DONE" || !Macro.fishCaughtCount
        throw Error("One cast did not complete")
    loop 20 {
        result := ReelObservation.Announcement()
        if result != "" && result != snap.before {
            ProbeLog("catch=" result)
            ProbeLog(ReelObservation.Describe(snap, result, ReelObservation.CardStats(snap)))
            break
        }
        Sleep(100)
    }
    if compare
        ReelFields.Inspect("after")
    if result = "" || result = snap.before
        throw Error("No new catch announcement")
}
