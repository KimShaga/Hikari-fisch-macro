; SPDX-License-Identifier: AGPL-3.0-only
; Synthetic single-cast sequences only. Each entry pairs the expected model
; with the arguments of Step. Check every frame, including provisional ones.
HookMatchTest() {
    point(x, y, z) => Map("x", x, "y", y, "z", z)
    fish(x := 1, y := 0, z := 1, shaped := true) => {species: "Flounder", shaped: shaped, pos: point(x, y, z)}
    bob := {id: 1, pos: point(1, 1, 1)}
    empty := Map(), one := Map(7, fish()), other := Map(9, fish())
    pair := Map(7, fish(), 9, fish(6, 1, 1))
    ; Hook time is 500 ms, keeping all timestamps positive.
    pre := [0, [400, 5, false, false, bob, empty]]
    tick(dt, rows, expected := 0, state := 8, reel := true, done := false, complete := true) => [
        expected, [500 + dt, state, reel, done, bob, rows, complete]]
    a := tick(0, one), b := tick(100, one), c := tick(200, one)
    d := tick(300, one), hit := tick(300, one, 7), e := tick(400, one)
    cases := [
        ["wait for 300 ms", pre, a, b, c, hit, tick(400, one, 7)],
        ["no reel yet", pre, tick(0, one, 0, 7, false), tick(100, one, 0, 7, false),
            tick(200, one, 0, 7, false), tick(300, one, 0, 7, false), tick(400, one, 7)],
        ["first sight at 300 ms", pre, tick(0, empty), tick(200, empty), d, e, tick(500, one, 7)],
        ["mid-reel start", a, b, c, d, e],
        ["idle only", [0, [400, 3, false, false, bob, empty]], a, b, c, d, e],
        ["charging only", [0, [400, 4, false, false, bob, empty]], a, b, c, d, e],
        ["stale baseline", [0, [100, 5, false, false, bob, empty]], a, b, c, d, e],
        ["incomplete baseline", [0, [400, 5, false, false, bob, empty, false]], a, b, c, d, e],
        ["no baseline bobber", [0, [400, 5, false, false, 0, empty]], a, b, c, d, e],
        ["already present", [0, [400, 5, false, false, bob, one]], a, b, c, d, e],
        ["late rival", pre, a, b, c, tick(300, pair), tick(400, pair)],
        ["late arrival", pre, tick(0, empty), tick(200, empty), e, tick(500, one), tick(600, one)],
        ["missed frame", pre, a, b, tick(200, empty), d, e],
        ["partial scan", pre, a, b, tick(200, one, 0, 8, true, false, false), d, e],
        ["lost bobber", pre, a, b, c, [0, [800, 8, true, false, 0, one]]],
        ["different bobber", pre, a, b, c, [0, [800, 8, true, false, {id: 2, pos: bob.pos}, one]]],
        ["reuse after disappearance", pre, a, b, c, hit, tick(400, empty), tick(500, empty),
            tick(600, one), tick(700, one), tick(800, one)],
        ["duplicate sample times", pre, a, a, a, d],
        ["replacement after lock", pre, a, b, c, hit, tick(400, other), tick(500, other), tick(600, other)],
        ["terminal state", pre, a, b, c, hit, tick(400, one, 0, 9), tick(500, one)],
        ["terminal notice", pre, a, b, c, hit, tick(400, one, 0, 8, true, true), tick(500, one)]
    ]
    ; Identical species are distinct instances. A prior jump must not block
    ; the new fish, whereas two fresh candidates in either order must abstain.
    for scenario in [
        ["prior jump plus new fish", Map(9, fish()), Map(9, fish(), 7, fish()), 7],
        ["both close", empty, Map(7, fish(), 9, fish()), 0],
        ["both close reversed", empty, Map(9, fish(), 7, fish()), 0],
        ["unlocated rival", empty, Map(7, fish(), 9, {species: "Pike", shaped: true, pos: 0}), 0],
        ["unnamed rival", empty, Map(7, fish(), 9, {species: "", shaped: true, pos: point(2,1,1)}), 0],
        ["rival at 6", empty, Map(7, fish(), 9, fish(7, 1, 1)), 0],
        ["rival beyond 6", empty, Map(7, fish(), 9, fish(8, 1, 1)), 7],
        ["3D distance exactly 3", empty, Map(7, fish(3, 2, 3)), 7],
        ["3D distance above 3", empty, Map(7, fish(3, 3, 3)), 0],
        ["wrong shape", empty, Map(7, fish(1, 0, 1, false)), 0]
    ] {
        rows := scenario[3]
        cases.Push([scenario[1], [0, [400, 5, false, false, bob, scenario[2]]],
            tick(0, rows), tick(100, rows), tick(200, rows), tick(300, rows, scenario[4])])
    }
    for sequence in cases {
        tracker := HookMatch()
        loop sequence.Length - 1 {
            check := sequence[A_Index + 1], args := check[2]
            try actual := tracker.Step(args*)
            catch as err {
                ProbeLog("HookMatch " sequence[1] " ms=" args[1] " error=" Type(err))
                ExitApp(1)
            }
            if actual != check[1] {
                ProbeLog("HookMatch " sequence[1] " ms=" args[1] " expected=" check[1] " actual=" actual)
                ExitApp(1)
            }
        }
    }
    ProbeLog("HookMatch checks passed=" cases.Length)
    HookMatchLogTest()
}

; Exercise the actual observer's event order. The old capture has no 3D
; bobber data, so these coordinates are synthetic, including at the notice.
HookMatchLogTest() {
    for scenario in ["same", "different", "interrupted"] {
        lines := []
        w := {hook: -1, lastState: 5, phase: "prehook", result: "", Log: (self, s) => lines.Push(s)}
        obs := HookModels()
        obs.bobbers := [{id: 1, pos: Map("x", 101, "y", 25, "z", 300)}]
        obs.rows := Map()
        obs.Associate(w, 400)
        w.lastState := 7
        obs.rows[7] := {species: "Flounder", shaped: true, pos: Map("x", 101, "y", 24, "z", 300)}
        obs.Associate(w, 500)
        w.hook := 535, w.phase := "reeling"
        for ms in [550, 660, 770, 880]
            obs.Associate(w, ms)
        w.lastState := 9
        obs.frame := Map(9, "jump")
        obs.rows := Map(9, obs.rows[7])
        if scenario != "different"
            obs.bobbers := []
        obs.complete := scenario != "interrupted"
        obs.Associate(w, 950)
        w.result := scenario = "different" ? "You just caught a Hexed Pike at 2.5kg!"
            : "You just caught a Counterfeit Flounder at 4.1kg!"
        obs.bobbers := []
        obs.Associate(w, 1050)
        obs.Associate(w, 1150)
        release := scenario = "same" ? "same_poll first_missing_ms=950"
            : scenario = "different" ? "different_polls" : "inconclusive"
        checks := Map("association=estimate id=7 species=Flounder", 0, "association=finished", 0,
            "association_release=" release, 0, "association_check=" (scenario = "different" ? "different" : "same") "_species", 0)
        for line in lines {
            if checks.Has(line)
                checks[line]++
            if InStr(line, "id=9") || InStr(line, "101") || InStr(line, "300") {
                ProbeLog("Unexpected replacement model or world coordinates")
                ExitApp(1)
            }
        }
        for expected, n in checks {
            if n != 1 {
                ProbeLog("HookMatch log check failed " scenario " expected=" expected " count=" n)
                ExitApp(1)
            }
        }
    }
    ProbeLog("HookMatch observer log checks passed=3")
}
