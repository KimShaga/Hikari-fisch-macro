; SPDX-License-Identifier: AGPL-3.0-only
; Compare fishing state across the same game objects used by the macro.
; No text dumps, addresses, object references, user IDs or other players.
class ReelFields {
    static field := "i)^(?:final|effective|base|current|total|active|target|hooked|reel|fish|rod|bait|player|true|bonus|catch|is)*(?:resilien\w*|resist\w*|difficulty|fish|fishname|species|hooked|strength|speed|progress|luck|control|bite|bait|fishing|reel|reeling|casted|lure|power|enchant|bobber|catch|caught|agility|movement|velocity|mutation|weight|hook|line|tension)$"
    static Roots() {
        storage := FindChildByClass(GetDataModel(), "ReplicatedStorage")
        own := ReadInstanceName(GetLocalPlayer())
        if own = ""
            throw Error("No local character")
        stats := FindChildByNameCI(GetWorkspaceRoot(), "PlayerStats")
        public := FindChildByNameCI(storage, "publicPlayerData")
        character := GetCharacterModel()
        tool := FindChildByClass(character, "Tool")
        return Map("tool",tool, "reel",GetReelGui(), "character",character,
            "stats",FindChildByNameCI(stats,own), "public",FindChildByNameCI(public,own),
            "player",GetLocalPlayer(), "hud",FindChildByNameCI(FindPlayerGui(),"hud"),
            "active",GetActiveFolder(), "world",GetWorldConfig(), "shared",storage,
            "workspace",GetWorkspaceRoot(), "gui",FindPlayerGui())
    }

    static Inspect(stage := "ready") {
        started := A_TickCount
        own := ReadInstanceName(GetLocalPlayer())
        for scope, root in this.Roots() {
            if !root
                continue
            depth := scope = "hud" ? 11 : (scope = "tool" || scope = "reel" ? 9 : 6)
            queue := [[root, depth, scope]], i := 1, count := 0, hits := 0, values := 0
            limit := 60000
            while i <= queue.Length && count < limit {
                item := queue[i++]
                for node in ReadChildren(item[1]) {
                    if count >= limit
                        break
                    count++
                    kind := ReadClassName(node)
                    if RegExMatch(kind, "i)remote|event|function|script|^Player$|^Accessory$|^Humanoid$|^Sound$")
                        continue
                    name := ReadInstanceName(node)
                    if name = own || RegExMatch(name,"i)chat|dialog|notif|friend|inventory|playerdata|playerlist|trading|leaderboard|announce|purchase|^shop|^menu|^backpack|^trade|^settings")
                        continue
                    key := RegExReplace(name, "[ _-]", "")
                    if scope = "tool" && item[2] = depth
                        ProbeLog("gear " stage " " name " " kind)
                    if scope = "active" && item[2] = depth && RegExMatch(name,"i)bobber|fish|hook|reel|cast|rod|lure")
                        ProbeLog("active " stage " " kind " fishing object")
                    numeric := kind = "NumberValue" || kind = "BoolValue" || kind = "IntValue"
                    if numeric
                        values++
                    named := InStr(key,"resilien") || RegExMatch(key,this.field) || (scope = "tool" && (key = "state" || key = "time"))
                    if named {
                        hits++
                        if numeric
                            this.Numeric(stage, scope, key, node, kind)
                        else if InStr(key, "resil") && (kind = "TextLabel" || kind = "TextButton")
                            ProbeLog("label " stage " " item[3] "/" key " " SubStr(StripGuiMarkup(ReadGuiText(node)),1,70))
                        else if InStr(key, "resil") || (scope = "tool" || scope = "reel" || scope = "character") && InStr(kind,"Value")
                            ProbeLog("candidate " stage " " item[3] "/" key " " kind)
                    }
                    if scope = "hud" && InStr(item[3], "/Resilience") {
                        text := kind = "TextLabel" ? StripGuiMarkup(ReadGuiText(node)) : ""
                        ProbeLog("stat " stage " " item[3] "/" key " " kind " " SubStr(text,1,50))
                    }
                    if item[2] <= 1 || numeric || InStr(kind, "Value")
                        continue
                    if (scope = "workspace" || scope = "player" || scope = "gui" || scope = "active")
                        && item[2] = depth && !RegExMatch(name, "i)^(fishing|fish|reel|bobber|fishingrod|fishingstats|values|stats|characterstats|state|config|leaderstats|status|buffs?|hook|shakeui|rods|data|gameplay|catch|lure|effects|fishingline|playerstatslocal)$")
                        continue
                    if scope = "shared" && !RegExMatch(kind, "^(Folder|Configuration)$")
                        continue
                    if scope = "hud" && !RegExMatch(kind,"^(Frame|Configuration|Folder|ImageLabel|ScreenGui|ScrollingFrame|ImageButton)$")
                        continue
                    if scope = "character" && kind = "Tool"
                        continue
                    if scope = "public" && InStr(name,"bobber_") = 1
                        continue
                    queue.Push([node,item[2]-1,scope="hud" ? item[3] "/" name : scope])
                }
            }
            ProbeLog("coverage " stage " " scope " nodes=" count " numeric=" values " matches=" hits " capped=" (count >= limit))
        }
        ProbeLog("elapsed " stage " ms=" (A_TickCount-started))
    }

    ; Copy only the exact typed scalar, with its original byte order.
    static Numeric(stage, scope, key, node, kind) {
        global OFFSETS
        if !OFFSETS.Has("Value")
            return
        fmt := kind = "BoolValue" ? "UChar" : kind = "NumberValue" ? "Double" : "Int64"
        buf := ReadBytes(node+OFFSETS["Value"], fmt = "UChar" ? 1 : 8)
        if buf is Buffer
            ProbeLog("scalar " stage " " scope " " key " " fmt " " NumGet(buf,0,fmt) " " BufferToHex(buf))
    }

    static Sample(stage, ctx) {
        global OFFSETS
        tool := FindChildByClass(GetCharacterModel(), "Tool")
        root := tool ? FindChildByNameCI(tool, "values") : 0
        if root {
            for node in ReadChildren(root) {
                kind := ReadClassName(node), name := ReadInstanceName(node)
                if RegExMatch(kind, "^(Bool|Number|Int)Value$") && RegExMatch(name,"i)^(power|casted|lure|bite|time|state|resilience)$")
                    this.Numeric(stage, "tool", name, node, kind)
            }
        }
        if !ctx
            return
        progress := GetReelProgressContext()
        for what, item in Map("fishX", [ctx.fish,"FramePositionX"], "barX", [ctx.playerbar,"FramePositionX"],
            "width", [ctx.playerbar,"FrameSizeX"], "progress", [progress ? progress.progressBar : 0,"FrameSizeX"]) {
            if item[1] && OFFSETS.Has(item[2]) {
                buf := ReadBytes(item[1]+OFFSETS[item[2]],4)
                if buf is Buffer
                    ProbeLog("scalar " stage " reel " what " Float " NumGet(buf,0,"Float") " " BufferToHex(buf))
            }
        }
    }
}
