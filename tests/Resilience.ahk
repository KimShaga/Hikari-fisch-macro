#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Include ..\shared\Resilience.ahk

OnError((e, *) => (FileAppend(e.Message " " e.Extra " " e.Stack Chr(10), "*"), ExitApp(2)))
Check(ok, message) {
    if !ok
        throw Error(message)
}
Reject(fn, message) {
    try fn()
    catch ValueError
        return
    throw Error(message)
}

ReelResilience.Load()
db := ReelResilience.tables
for kind, count in Map("fish",1682,"progress",1682,"rod",290,"bait",135,"enchant",15,"status",14)
    Check(db[kind].Count = count, "Coverage " kind)
for kind in ["fish","progress","rod","bait","enchant","status"] {
    for name, raw in db[kind] {
        if IsNumber(raw) || (kind = "rod" && (raw = "inf" || raw = "-inf"))
            continue
        ReelResilience.Points(kind, name, Map("Momentum",0,"Tenacity",1,"Wisdom",2,"Suppression",0.95))
    }
}
rod := "Northstar Line", bait := "Obsidian-Bone"
msg := "You just caught a Big Northstar Sea Bass at 6.4kg! (3.22%)"
fish := ReelResilience.Species(msg)
Check(fish = "Sea Bass", "Mutation prefix")
Check(ReelResilience.Species("You just caught a FakeBass at 1kg!") = "", "Partial word")
Check(ReelResilience.Species("You just caught a New Sea Bass at 1kg!") = "", "Unregistered species")
Check(ReelResilience.Species("Sea Bass got away") = "", "Not a catch")
; Reconstructed English notice for the photographed Crowbar catch.
observed := ReelResilience.CatchInfo("You just caught a Counterfeit Mullet at 1.5Kg!")
Check(observed && observed.species = "Mullet" && observed.traits = "Counterfeit" && observed.kg = "1.5", "Crowbar notice")
Check(ReelResilience.Species("You just caught a Contraband Mistletoe Mullet at 1kg!") = "Mistletoe Mullet", "Preserve full species")
Check(ReelResilience.Species("You just caught a Counterfeit Unknown Mullet at 1kg!") = "", "Unknown suffix")
Check(ReelResilience.Species("You just caught a Big Counterfeit Mullet!") = "Mullet", "No weight")
Check(ReelResilience.Estimate(observed.species, "Crowbar", "Instant Catcher", Map("status",["Exalted"])).points = 95, "Crowbar known components")
opts := Map("weather","Windy","status",["Exalted","Exalted"])
actual := ReelResilience.Estimate(fish, rod, bait, opts)
Check(actual.points = 170 && Abs(actual.meanSeconds - 3.655) < 0.00001, "Observed setup")
devil := ReelResilience.Estimate("Olympian Devil", rod, bait, opts)
Check(devil.points = -60 && devil.r = 0.2, "Negative base and floor")
Check(db["progress"]["Olympian Devil"] = -80, "Keep progress separate")
Check(ReelResilience.Estimate(fish, rod, "Worm").points = 105, "Zero bait")
Check(ReelResilience.Estimate(fish, rod, "None").points = 105, "No bait")
Check(ReelResilience.Estimate(fish, rod, "Icy Fisch’n Dots").bait = 50, "HUD apostrophe")
Check(ReelResilience.Estimate(fish, rod, bait, Map("rodPoints",0, "baitPoints",11)).points = 91, "HUD overrides")
Check(ReelResilience.Estimate("Bluefin Tuna","Cinder Block Rod",bait,opts).points = 1095, "Cinder")
Check(ReelResilience.Estimate(fish, rod, bait, Map("glove",true)).points = 165.5, "Glove")
neg := ReelResilience.Estimate(fish,"Resourceful Rod","Ant",Map("enchant",["Scrapper"]))
Check(neg.bait = -37.5, "Negative bait and stacking assumption")
dyn := Map("enchant",["Tenacity","Momentum"], "status",["Wisdom","Suppression"], "weather","Stormy",
    "values",Map("Tenacity",5,"Momentum",20,"Wisdom",10,"Suppression",0.5))
Check(ReelResilience.Estimate(fish,rod,bait,dyn).points = 90, "Variable effects")
Check(ReelResilience.Estimate(fish,rod,bait,Map("soulScourgeZone",true,"greedyTriggered",true)).points = 40, "Conditional reductions")
Reject(() => ReelResilience.Estimate(fish,rod,""), "Missing bait")
Reject(() => ReelResilience.Estimate("?",rod,bait), "Unknown fish")
Reject(() => ReelResilience.Estimate(fish,"Onirifalx",bait), "Infinite")
Reject(() => ReelResilience.Estimate(fish,rod,bait,Map("status",["Wisdom"])), "Missing stack")
dyn["values"]["Tenacity"] := 16
Reject(() => ReelResilience.Estimate(fish,rod,bait,dyn), "Stack outside range")
FileAppend("OK: 2136 entries. Sea Bass=" actual.r " Olympian Devil=" devil.r Chr(10), "*")
