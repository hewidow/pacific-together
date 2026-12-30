-- Zero-game local closed-loop sync test suite for Pacific Together 0.9.7.2.
-- Usage: lua.exe tools/tests/test-0972-sync.lua <repoRoot> [filter]
local repoRoot = arg[1] or "."
local filter = arg[2] and arg[2]:lower() or nil

package.path = repoRoot:gsub("\\", "/") .. "/tools/tests/?.lua;" .. package.path
local mock = require("ue4mock")

local total, passed, failed = 0, 0, 0
local failures = {}

local function assertEq(actual, expected, msg)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", msg or "assertEq", tostring(expected), tostring(actual)), 2)
    end
end

local function assertTrue(cond, msg)
    if not cond then
        error(msg or "assertTrue failed", 2)
    end
end

local function countWire(sim, filterFn)
    local n = 0
    for _, m in ipairs(sim.wireLog) do
        if filterFn(m) then n = n + 1 end
    end
    return n
end

local function hasLog(peer, substr)
    for _, line in ipairs(peer.logs) do
        if line:find(substr, 1, true) then return true end
    end
    return false
end

local function findNearestActor(peer, className, x, y, z, maxDist)
    local best, bestD2 = nil, (maxDist or 50) ^ 2
    for _, a in ipairs(peer.findAllOf(className)) do
        local p = a:K2_GetActorLocation()
        local d2 = (p.X - x) ^ 2 + (p.Y - y) ^ 2 + (p.Z - z) ^ 2
        if d2 <= bestD2 then best, bestD2 = a, d2 end
    end
    return best
end

local function test(name, fn)
    if filter and not name:lower():find(filter, 1, true) then return end
    total = total + 1
    local ok, err = pcall(fn)
    if ok then
        passed = passed + 1
        io.write(string.format("PASS  %s\n", name))
    else
        failed = failed + 1
        failures[#failures + 1] = { name = name, err = tostring(err) }
        io.write(string.format("FAIL  %s\n      %s\n", name, tostring(err)))
    end
end

-- Helper to create a 2-guest session with all 0.9.7.2 modules loaded and handshaken
local function makeReadySession(opts)
    opts = opts or {}
    opts.root = repoRoot
    opts.guests = opts.guests or 2
    local sim = mock.newSession(opts)
    if opts.setupBeforeLoad then opts.setupBeforeLoad(sim) end
    sim:loadModules(opts.modules or { "net", "foliage", "visual", "loot", "guestact" })
    sim:handshake()
    return sim
end

-- ============================================================================
-- Suite 1: net.lua intent protection, baseline gating, and anti-spoofing
-- ============================================================================

test("net: handshake reaches active and wraps 0.9.7.2 intents in g.net.intent", function()
    local sim = makeReadySession({
        guests = 1,
        setupBeforeLoad = function(s)
            s.host:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 100, Y = 0, Z = 0 }, placed = true })
            s.guests[1]:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 100, Y = 0, Z = 0 }, placed = true })
        end,
    })
    assertEq(sim.guests[1].modules.net.lifecycle(), "active", "guest lifecycle")
    assertEq(sim.host.modules.net.lifecycle(sim.guests[1].hostPC), "active", "host peer lifecycle")

    local g1 = sim.guests[1]
    local gFence = findNearestActor(g1, "BP_Destruct_ChainFence_Large_01_C", 100, 0, 0, 5)
    assertTrue(gFence ~= nil, "guest fence exists")
    sim.wireLog = {}
    gFence:ComplexBreak()
    sim:advance(1.0)

    local wrapped = countWire(sim, function(m)
        return m.from == "guest1" and m.kind == "g.net.intent" and m.data:find("|g.foliage.kick|", 1, true) ~= nil
    end)
    local rawKick = countWire(sim, function(m)
        return m.from == "guest1" and m.kind == "g.foliage.kick"
    end)
    assertEq(wrapped, 1, "g.foliage.kick wrapped in g.net.intent")
    assertEq(rawKick, 0, "raw g.foliage.kick must not be sent")
    sim:assertNoErrors()
end)

test("net: protected intents sent before baselineComplete are held and replayed once active", function()
    local sim = mock.newSession({ root = repoRoot, guests = 1 })
    local hFence = sim.host:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 120, Y = 0, Z = 0 }, placed = true })
    local g1 = sim.guests[1]
    local gFence = g1:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 120, Y = 0, Z = 0 }, placed = true })

    sim:loadModules({ "net", "foliage", "visual", "loot" })
    -- Advance just enough for foliage hooks to register, WITHOUT completing car baseline
    sim:advance(1.0)
    assertTrue(g1.modules.net.lifecycle() ~= "active", "guest should not be active before car baseline")

    gFence:ComplexBreak()
    sim:advance(0.5)
    assertEq(hFence.IsBroken, false, "host fence must stay intact while intent is held before baseline")

    -- Complete handshake (which signals car baseline and lets loot/visual finish)
    sim:handshake()
    sim:advance(1.0)
    assertEq(hFence.IsBroken, true, "held g.foliage.kick must replay and break host fence after baseline completes")
    sim:assertNoErrors()
end)

test("net: raw or forged-epoch/serial protected intents are rejected by host", function()
    local sim = makeReadySession({
        guests = 1,
        setupBeforeLoad = function(s)
            s.host:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 200, Y = 0, Z = 0 }, placed = true })
            s.guests[1]:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 200, Y = 0, Z = 0 }, placed = true })
        end,
    })
    local hFence = findNearestActor(sim.host, "BP_Destruct_ChainFence_Large_01_C", 200, 0, 0, 5)
    local g1 = sim.guests[1]

    -- 1) Raw g.foliage.kick bypass attempt
    sim.host.inbox[#sim.host.inbox + 1] = {
        kind = "g.foliage.kick",
        data = "c|BP_Destruct_ChainFence_Large_01_C|0|/Game/Env/Props/SM_ChainFence_01.SM_ChainFence_01|200|0|0",
        from = g1.hostPcAddr,
    }
    -- 2) Forged epoch=999 g.net.intent
    sim.host.inbox[#sim.host.inbox + 1] = {
        kind = "g.net.intent",
        data = "999|1|forged|g.foliage.kick|c|BP_Destruct_ChainFence_Large_01_C|0|/Game/Env/Props/SM_ChainFence_01.SM_ChainFence_01|200|0|0",
        from = g1.hostPcAddr,
    }
    -- 3) Serial 0 (non-increasing)
    sim.host.inbox[#sim.host.inbox + 1] = {
        kind = "g.net.intent",
        data = "1|0|forged|g.foliage.kick|c|BP_Destruct_ChainFence_Large_01_C|0|/Game/Env/Props/SM_ChainFence_01.SM_ChainFence_01|200|0|0",
        from = g1.hostPcAddr,
    }
    sim:advance(1.0)
    assertEq(hFence.IsBroken, false, "host fence must remain intact after raw/forged intents")
    sim:assertNoErrors()
end)

test("net: all 0.9.7.2 gameplay intents (loot.b, act.grab, vis.cluster, vis.audiolog) travel wrapped in g.net.intent", function()
    local sim = makeReadySession({
        guests = 1,
        setupBeforeLoad = function(s)
            s.host:spawnPlasmaGenerator({ loc = { X = 100, Y = 0, Z = 0 } })
            s.host:spawnRadioBits({ loc = { X = 120, Y = 0, Z = 0 } })
            s.guests[1]:spawnRadioBits({ loc = { X = 120, Y = 0, Z = 0 } })
            s.host:spawnGrabCluster("BP_Spawn_Resource_Grab_Multi_CoalCluster_Large_C", { loc = { X = 140, Y = 0, Z = 0 }, count = 2 })
            s.host:spawnAudioLog({ loc = { X = 160, Y = 0, Z = 0 } })
        end,
    })
    local g1 = sim.guests[1]
    sim.wireLog = {}
    findNearestActor(g1, "BP_Spawn_Resource_Plasma_PlasmaGenerator_C", 100, 0, 0, 10):harvest()
    findNearestActor(g1, "BP_Resource_Narrative_Q01_RadioBitsGrabbable_C", 120, 0, 0, 10):ShortGrabComplete({})
    findNearestActor(g1, "BP_Spawn_Resource_Grab_Multi_CoalCluster_Large_C", 140, 0, 0, 10):PickUpItem(true, {})
    local gLog = findNearestActor(g1, "BP_Spawn_Resource_Grab_AudioLog_C", 160, 0, 0, 10)
    gLog["BndEvt__Highlight_K2Node_ComponentBoundEvent_0_OnHighlightInteract__DelegateSignature"](gLog)
    sim:advance(2.0)

    for _, kind in ipairs({ "g.loot.b", "g.act.grab", "g.vis.cluster", "g.vis.audiolog" }) do
        local wrapped = countWire(sim, function(m)
            return m.from == "guest1" and m.kind == "g.net.intent" and m.data:find("|" .. kind .. "|", 1, true) ~= nil
        end)
        local raw = countWire(sim, function(m)
            return m.from == "guest1" and m.kind == kind
        end)
        assertTrue(wrapped >= 1, kind .. " must travel wrapped in g.net.intent")
        assertEq(raw, 0, kind .. " must not travel raw")
    end
    sim:assertNoErrors()
end)

test("lifecycle: map change resets net epoch/serial and re-establishes 0.9.7.2 sync in the next zone", function()
    local sim = makeReadySession({
        guests = 1,
        setupBeforeLoad = function(s)
            s.host:spawnPlasmaGenerator({ loc = { X = 100, Y = 0, Z = 0 } })
        end,
    })
    local epoch1 = sim.host.modules.net.worldToken()
    assertTrue(epoch1 ~= nil, "zone 1 has worldToken")

    -- Simulate zone transition: wipe old actors, fire pre/post map hooks, spawn zone 2 plasma generator
    sim:triggerMapChange()
    local epoch2 = sim.host.modules.net.worldToken()
    assertTrue(epoch2 ~= nil and epoch2 ~= epoch1, "map change generates a new worldToken epoch")

    local hGen2 = sim.host:spawnPlasmaGenerator({ loc = { X = 300, Y = 50, Z = 0 } })
    sim:handshake()
    local gGen2 = findNearestActor(sim.guests[1], "BP_Spawn_Resource_Plasma_PlasmaGenerator_C", 300, 50, 0, 10)
    assertTrue(gGen2 ~= nil, "zone 2 generator mirrored after map change")
    gGen2:harvest()
    sim:advance(1.5)
    assertEq(hGen2.Broken, true, "zone 2 guest break syncs cleanly after map change")
    sim:assertNoErrors()
end)

-- ============================================================================
-- Suite 2: Guest breakables (foliage.lua + visual.lua)
-- ============================================================================

test("foliage: guest1 breaks chain-link fence -> host breaks & broadcasts to guest2 without echo", function()
    local sim = makeReadySession({
        guests = 2,
        setupBeforeLoad = function(s)
            s.host:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 150, Y = 20, Z = 0 }, placed = true })
            s.guests[1]:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 150, Y = 20, Z = 0 }, placed = true })
            s.guests[2]:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 150, Y = 20, Z = 0 }, placed = true })
        end,
    })
    local hFence = findNearestActor(sim.host, "BP_Destruct_ChainFence_Large_01_C", 150, 20, 0, 5)
    local g1Fence = findNearestActor(sim.guests[1], "BP_Destruct_ChainFence_Large_01_C", 150, 20, 0, 5)
    local g2Fence = findNearestActor(sim.guests[2], "BP_Destruct_ChainFence_Large_01_C", 150, 20, 0, 5)

    sim.wireLog = {}
    g1Fence:ComplexBreak()
    sim:advance(1.5)

    assertEq(hFence.IsBroken, true, "host fence broken")
    assertEq(g2Fence.IsBroken, true, "guest2 fence broken via host broadcast")
    assertEq(hFence.breakCalls, 1, "host fence broken once")
    assertEq(g2Fence.breakCalls, 1, "guest2 fence broken once")

    local g2Echo = countWire(sim, function(m)
        return m.from == "guest2" and m.data:find("g.foliage.kick", 1, true) ~= nil
    end)
    assertEq(g2Echo, 0, "guest2 must not echo g.foliage.kick back to host")
    sim:assertNoErrors()
end)

test("foliage: guest >1200 uu away is denied kick", function()
    local sim = makeReadySession({
        guests = 1,
        setupBeforeLoad = function(s)
            s.host:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 2000, Y = 0, Z = 0 }, placed = true })
            s.guests[1]:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 2000, Y = 0, Z = 0 }, placed = true })
        end,
    })
    sim.guests[1]:setLocation({ X = 0, Y = 0, Z = 0 })
    local hFence = findNearestActor(sim.host, "BP_Destruct_ChainFence_Large_01_C", 2000, 0, 0, 5)
    local gFence = findNearestActor(sim.guests[1], "BP_Destruct_ChainFence_Large_01_C", 2000, 0, 0, 5)

    gFence:ComplexBreak()
    sim:advance(1.0)

    assertEq(hFence.IsBroken, false, "host fence must stay intact for far guest")
    assertTrue(hasLog(sim.host, "PT|foliage kick denied far guest"), "host logs far guest denial")
    sim:assertNoErrors()
end)

test("foliage: nearest-actor match within 50 uu breaks only the closer fence", function()
    local sim = makeReadySession({
        guests = 1,
        setupBeforeLoad = function(s)
            s.host:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 100, Y = 0, Z = 0 }, placed = true })
            s.host:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 140, Y = 0, Z = 0 }, placed = true })
            s.guests[1]:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 105, Y = 0, Z = 0 }, placed = true })
            s.guests[1]:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 140, Y = 0, Z = 0 }, placed = true })
        end,
    })
    local hNear = findNearestActor(sim.host, "BP_Destruct_ChainFence_Large_01_C", 100, 0, 0, 5)
    local hFar = findNearestActor(sim.host, "BP_Destruct_ChainFence_Large_01_C", 140, 0, 0, 5)
    local gNear = findNearestActor(sim.guests[1], "BP_Destruct_ChainFence_Large_01_C", 105, 0, 0, 5)

    gNear:ComplexBreak()
    sim:advance(1.0)

    assertEq(hNear.IsBroken, true, "closer host fence broken")
    assertEq(hFar.IsBroken, false, "second fence 35 uu away stays intact")
    sim:assertNoErrors()
end)

test("foliage: FoliageInstancedStaticMesh swapInstance breaks newly swapped actor and broadcasts", function()
    local meshPath = "/Game/Env/Foliage/SM_Sapling_01.SM_Sapling_01"
    local hFism, g2Fism
    local sim = makeReadySession({
        guests = 2,
        setupBeforeLoad = function(s)
            hFism = s.host:spawnISM("FoliageInstancedStaticMeshComponent", meshPath, { { X = 300, Y = 50, Z = 0 } })
            g2Fism = s.guests[2]:spawnISM("FoliageInstancedStaticMeshComponent", meshPath, { { X = 300, Y = 50, Z = 0 } })
            -- Guest 1 already swapped locally when driving through the sapling
            s.guests[1]:spawnCrash("BP_Crash_Complex_Foliage_Base_C", {
                loc = { X = 300, Y = 50, Z = 0 },
                meshPath = meshPath,
                swappedFromInstance = true,
            })
        end,
    })
    local g1Sapling = findNearestActor(sim.guests[1], "BP_Crash_Complex_Foliage_Base_C", 300, 50, 0, 5)
    g1Sapling:ComplexBreak()
    sim:advance(1.5)

    -- Host foliage instance 0 was converted to swappable actor and broken after 50ms defer
    assertEq(hFism._instances[0], nil, "host FISM instance converted/removed")
    local hSwapped = findNearestActor(sim.host, "BP_Crash_Complex_Foliage_Base_C", 300, 50, 0, 10)
    assertTrue(hSwapped ~= nil, "host spawned swappable foliage actor")
    assertEq(hSwapped.IsBroken, true, "host swapped actor was broken")
    -- Guest 2 also received g.foliage.crash and removed/swapped its instance
    assertEq(g2Fism._instances[0], nil, "guest2 FISM instance removed/swapped")
    sim:assertNoErrors()
end)

test("foliage: non-foliage InstancedStaticMesh RemoveInstance fallback broadcasts to guest2", function()
    local meshPath = "/Game/Env/Props/SM_FencePost_ISM.SM_FencePost_ISM"
    local hIsm, g2Ism
    local sim = makeReadySession({
        guests = 2,
        setupBeforeLoad = function(s)
            hIsm = s.host:spawnISM("InstancedStaticMeshComponent", meshPath, { { X = 400, Y = -20, Z = 0 } })
            g2Ism = s.guests[2]:spawnISM("InstancedStaticMeshComponent", meshPath, { { X = 400, Y = -20, Z = 0 } })
            s.guests[1]:spawnCrash("BP_Crash_Complex_Base_C", {
                loc = { X = 400, Y = -20, Z = 0 },
                meshPath = meshPath,
                swappedFromInstance = true,
            })
        end,
    })
    local g1Post = findNearestActor(sim.guests[1], "BP_Crash_Complex_Base_C", 400, -20, 0, 5)
    g1Post:ComplexBreak()
    sim:advance(1.5)

    assertEq(hIsm._instances[0], nil, "host ISM instance removed via RemoveInstance fallback")
    assertEq(g2Ism._instances[0], nil, "guest2 ISM instance removed via broadcast")
    sim:assertNoErrors()
end)

test("foliage [MUTATION noguestbreak]: guest break must NOT reach host", function()
    local sim = makeReadySession({
        guests = 1,
        mutate = "noguestbreak",
        setupBeforeLoad = function(s)
            s.host:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 150, Y = 0, Z = 0 }, placed = true })
            s.guests[1]:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 150, Y = 0, Z = 0 }, placed = true })
        end,
    })
    local hFence = findNearestActor(sim.host, "BP_Destruct_ChainFence_Large_01_C", 150, 0, 0, 5)
    local gFence = findNearestActor(sim.guests[1], "BP_Destruct_ChainFence_Large_01_C", 150, 0, 0, 5)
    gFence:ComplexBreak()
    sim:advance(1.0)
    assertEq(hFence.IsBroken, false, "noguestbreak mutation must prevent host fence from breaking")
    sim:assertNoErrors()
end)

-- ============================================================================
-- Suite 3: Plasma generator (loot.lua kind R)
-- ============================================================================

test("plasma: host break syncs broken look to guests without triggering harvest drops", function()
    local hGen
    local sim = makeReadySession({
        guests = 2,
        setupBeforeLoad = function(s)
            hGen = s.host:spawnPlasmaGenerator({ loc = { X = 250, Y = 100, Z = 0 } })
        end,
    })
    local g1Gen = findNearestActor(sim.guests[1], "BP_Spawn_Resource_Plasma_PlasmaGenerator_C", 250, 100, 0, 10)
    local g2Gen = findNearestActor(sim.guests[2], "BP_Spawn_Resource_Plasma_PlasmaGenerator_C", 250, 100, 0, 10)
    assertTrue(g1Gen ~= nil and g2Gen ~= nil, "plasma generator mirrored to both guests")
    assertEq(g1Gen.Broken, false, "guest1 starts whole")

    hGen:harvest()
    sim:advance(1.5)

    for idx, gg in ipairs({ g1Gen, g2Gen }) do
        assertEq(gg.Broken, true, "guest" .. idx .. " Broken=true")
        assertEq(gg.SpotLight.Intensity, 0.0, "guest" .. idx .. " SpotLight off")
        assertEq(gg.Highlight._active, false, "guest" .. idx .. " Highlight off")
        assertEq(gg.SM_Plasma_Generator_Glass.StaticMesh, gg.BrokenMesh, "guest" .. idx .. " glass swapped to BrokenMesh")
        assertEq(gg.harvestCount, 0, "guest" .. idx .. " did not call harvest() (no duplicate drops)")
    end
    sim:assertNoErrors()
end)

test("plasma: guest1 breaks generator -> host applies broken look & echoes to guest2 (no duplicate harvest)", function()
    local hGen
    local sim = makeReadySession({
        guests = 2,
        setupBeforeLoad = function(s)
            hGen = s.host:spawnPlasmaGenerator({ loc = { X = 260, Y = 120, Z = 0 } })
        end,
    })
    local g1Gen = findNearestActor(sim.guests[1], "BP_Spawn_Resource_Plasma_PlasmaGenerator_C", 260, 120, 0, 10)
    local g2Gen = findNearestActor(sim.guests[2], "BP_Spawn_Resource_Plasma_PlasmaGenerator_C", 260, 120, 0, 10)
    assertTrue(g1Gen ~= nil and g2Gen ~= nil, "mirrored to both guests")

    g1Gen:harvest()
    sim:advance(1.5)

    assertEq(hGen.Broken, true, "host generator marked Broken")
    assertEq(hGen.SpotLight.Intensity, 0.0, "host SpotLight off")
    assertEq(hGen.Highlight._active, false, "host Highlight off")
    assertEq(hGen.harvestCount, 0, "host did NOT run harvest() (no duplicate drops)")
    assertEq(g2Gen.Broken, true, "guest2 generator marked Broken")
    assertEq(g2Gen.harvestCount, 0, "guest2 did NOT run harvest()")
    sim:assertNoErrors()
end)

test("plasma: spawn-broken copy on guest does NOT falsely break host's whole generator", function()
    local hWhole, hPreBroken
    local sim = makeReadySession({
        guests = 1,
        setupBeforeLoad = function(s)
            hWhole = s.host:spawnPlasmaGenerator({ loc = { X = 300, Y = 0, Z = 0 }, broken = false })
            hPreBroken = s.host:spawnPlasmaGenerator({ loc = { X = 380, Y = 0, Z = 0 }, broken = true })
            -- Simulate UE ConstructionScript RNG spawning guest's local copy pre-broken
            s.guests[1].nextSpawnBroken = true
        end,
    })
    sim:advance(2.0)

    assertEq(hWhole.Broken, false, "host whole generator must remain intact despite guest spawning pre-broken")
    local gPreBroken = findNearestActor(sim.guests[1], "BP_Spawn_Resource_Plasma_PlasmaGenerator_C", 380, 0, 0, 10)
    assertTrue(gPreBroken ~= nil and gPreBroken.Broken == true, "host pre-broken generator mirrored as broken")
    sim:assertNoErrors()
end)

test("plasma: far guest (>3000 uu) denied breaking host generator & destroyed host actor is safe", function()
    local hGen
    local sim = makeReadySession({
        guests = 1,
        setupBeforeLoad = function(s)
            hGen = s.host:spawnPlasmaGenerator({ loc = { X = 4000, Y = 0, Z = 0 } })
        end,
    })
    local g1 = sim.guests[1]
    g1:setLocation({ X = 0, Y = 0, Z = 0 })
    local gGen = findNearestActor(g1, "BP_Spawn_Resource_Plasma_PlasmaGenerator_C", 4000, 0, 0, 10)
    assertTrue(gGen ~= nil, "mirrored generator exists")

    gGen:harvest()
    sim:advance(1.5)
    assertEq(hGen.Broken, false, "far guest (>3000 uu) cannot break host generator")

    -- Move guest close and destroy host generator before another state message arrives
    g1:setLocation({ X = 4000, Y = 0, Z = 0 })
    hGen:K2_DestroyActor()
    g1.modules.net.toHost("g.loot.b", "S|1|br")
    sim:advance(1.0)
    sim:assertNoErrors()
end)

test("plasma [MUTATION noplasma]: guest break must NOT break host generator", function()
    local hGen
    local sim = makeReadySession({
        guests = 1,
        mutate = "noplasma",
        setupBeforeLoad = function(s)
            hGen = s.host:spawnPlasmaGenerator({ loc = { X = 200, Y = 0, Z = 0 } })
        end,
    })
    local gGen = findNearestActor(sim.guests[1], "BP_Spawn_Resource_Plasma_PlasmaGenerator_C", 200, 0, 0, 10)
    assertTrue(gGen ~= nil, "mirrored generator exists")
    gGen:harvest()
    sim:advance(1.5)
    assertEq(hGen.Broken, false, "noplasma mutation must prevent host generator from breaking")
    sim:assertNoErrors()
end)

-- ============================================================================
-- Suite 4: Broadcast Transmitter (guestact.lua)
-- ============================================================================

test("radiobits: host grabs first -> guests apply taken state cleanly without echo or duplicate item", function()
    local hRadio, g1Radio, g2Radio
    local sim = makeReadySession({
        guests = 2,
        setupBeforeLoad = function(s)
            hRadio = s.host:spawnRadioBits({ loc = { X = 100, Y = 100, Z = 0 } })
            g1Radio = s.guests[1]:spawnRadioBits({ loc = { X = 100, Y = 100, Z = 0 } })
            g2Radio = s.guests[2]:spawnRadioBits({ loc = { X = 100, Y = 100, Z = 0 } })
        end,
    })

    sim.wireLog = {}
    hRadio:ShortGrabComplete({})
    sim:advance(2.5)

    assertEq(#sim.host.inventory, 1, "host got 1 transmitter item")
    for idx, gr in ipairs({ g1Radio, g2Radio }) do
        local g = sim.guests[idx]
        assertEq(gr.SuccessfullyGrabbed, true, "guest" .. idx .. " SuccessfullyGrabbed=true")
        assertEq(gr.GrabbableMesh:IsValid(), false, "guest" .. idx .. " GrabbableMesh destroyed")
        assertEq(gr.Highlight._active, false, "guest" .. idx .. " Highlight off")
        assertEq(gr.BP_AkComponent_Ambient.stopped, true, "guest" .. idx .. " ambient stopped")
        assertEq(gr:IsValid(), true, "guest" .. idx .. " actor itself kept alive (replicated channel)")
        assertEq(#g.inventory, 0, "guest" .. idx .. " inventory stays empty")
    end
    local guestEcho = countWire(sim, function(m)
        return m.from ~= "host" and m.data:find("g.act.grab", 1, true) ~= nil
    end)
    assertEq(guestEcho, 0, "guests must not echo g.act.grab back")
    sim:assertNoErrors()
end)

test("radiobits: host already grabbed -> 5s/guest-join poll catches up late guest", function()
    local hRadio
    local sim = makeReadySession({
        guests = 1,
        setupBeforeLoad = function(s)
            hRadio = s.host:spawnRadioBits({ loc = { X = 100, Y = 100, Z = 0 }, grabbed = true })
            s.guests[1]:spawnRadioBits({ loc = { X = 100, Y = 100, Z = 0 }, grabbed = false })
        end,
    })
    -- Even if guest1 missed the initial event, host's 1s/5s SuccessfullyGrabbed poll catches guest1 up
    sim:advance(6.0)
    local g1Radio = findNearestActor(sim.guests[1], "BP_Resource_Narrative_Q01_RadioBitsGrabbable_C", 100, 100, 0, 10)
    assertEq(g1Radio.SuccessfullyGrabbed, true, "late guest synced by host SuccessfullyGrabbed poll")
    assertEq(g1Radio.GrabbableMesh:IsValid(), false, "late guest GrabbableMesh destroyed")
    assertEq(#sim.guests[1].inventory, 0, "late guest did not gain duplicate item")
    sim:assertNoErrors()
end)

test("radiobits: guest1 grabs first -> host marks taken + scans without duplicate item & guest2 syncs", function()
    local hRadio, g1Radio, g2Radio
    local sim = makeReadySession({
        guests = 2,
        setupBeforeLoad = function(s)
            hRadio = s.host:spawnRadioBits({ loc = { X = 100, Y = 100, Z = 0 } })
            g1Radio = s.guests[1]:spawnRadioBits({ loc = { X = 100, Y = 100, Z = 0 } })
            g2Radio = s.guests[2]:spawnRadioBits({ loc = { X = 100, Y = 100, Z = 0 } })
        end,
    })

    g1Radio:ShortGrabComplete({})
    sim:advance(2.5)

    assertEq(#sim.guests[1].inventory, 1, "guest1 got 1 transmitter item")
    assertEq(#sim.host.inventory, 0, "host inventory stays 0 (no duplicate item)")
    assertEq(hRadio.SuccessfullyGrabbed, true, "host SuccessfullyGrabbed=true")
    assertEq(hRadio.GrabbableMesh:IsValid(), false, "host GrabbableMesh destroyed")
    assertEq(hRadio.Highlight._active, false, "host Highlight off")
    assertEq(#sim.host.scanned, 1, "host ScanObject(ItemToGrab) ran for quest/logbook credit")
    assertEq(g2Radio.SuccessfullyGrabbed, true, "guest2 synced via host broadcast")
    assertEq(#sim.guests[2].inventory, 0, "guest2 inventory stays 0")
    sim:assertNoErrors()
end)

test("radiobits: full inventory on guest does NOT send g.act.grab or hide host transmitter", function()
    local hRadio, g1Radio
    local sim = makeReadySession({
        guests = 1,
        setupBeforeLoad = function(s)
            hRadio = s.host:spawnRadioBits({ loc = { X = 100, Y = 100, Z = 0 } })
            g1Radio = s.guests[1]:spawnRadioBits({ loc = { X = 100, Y = 100, Z = 0 }, inventoryFull = true })
        end,
    })

    sim.wireLog = {}
    g1Radio:ShortGrabComplete({})
    sim:advance(2.0)

    assertEq(g1Radio.SuccessfullyGrabbed, false, "guest grab failed because inventory full")
    assertEq(hRadio.SuccessfullyGrabbed, false, "host transmitter remains available")
    assertEq(countWire(sim, function(m) return m.data:find("g.act.grab", 1, true) ~= nil end), 0, "no g.act.grab sent")
    sim:assertNoErrors()
end)

test("radiobits [MUTATION nograbsync]: host grab must NOT sync to guest", function()
    local hRadio, g1Radio
    local sim = makeReadySession({
        guests = 1,
        mutate = "nograbsync",
        setupBeforeLoad = function(s)
            hRadio = s.host:spawnRadioBits({ loc = { X = 100, Y = 100, Z = 0 } })
            g1Radio = s.guests[1]:spawnRadioBits({ loc = { X = 100, Y = 100, Z = 0 } })
        end,
    })
    hRadio:ShortGrabComplete({})
    sim:advance(6.0)
    assertEq(g1Radio.SuccessfullyGrabbed, false, "nograbsync mutation must prevent guest from syncing")
    sim:assertNoErrors()
end)

-- ============================================================================
-- Suite 5: Grab clusters (visual.lua + net.lua)
-- ============================================================================

test("clusters: bidirectional hand-pick, vacuum, and final depletion across host + 2 guests", function()
    local hCluster
    local sim = makeReadySession({
        guests = 2,
        setupBeforeLoad = function(s)
            hCluster = s.host:spawnGrabCluster("BP_Spawn_Resource_Grab_Multi_CoalCluster_Large_C", {
                loc = { X = 350, Y = 50, Z = 0 },
                count = 3,
            })
        end,
    })
    local g1C = findNearestActor(sim.guests[1], "BP_Spawn_Resource_Grab_Multi_CoalCluster_Large_C", 350, 50, 0, 10)
    local g2C = findNearestActor(sim.guests[2], "BP_Spawn_Resource_Grab_Multi_CoalCluster_Large_C", 350, 50, 0, 10)
    assertTrue(g1C ~= nil and g2C ~= nil, "cluster mirrored to both guests")
    assertEq(g1C.NumLeftToGrab, 3, "guest1 starts with 3")

    -- Step 1: Guest1 hand-picks 1 item (3 -> 2)
    sim.wireLog = {}
    g1C:PickUpItem(true, {})
    sim:advance(1.5)
    assertEq(hCluster.NumLeftToGrab, 2, "host decremented 3->2")
    assertEq(hCluster.hiddenCalls, 1, "host hid 1 cluster mesh")
    assertEq(#sim.host.inventory, 0, "host got no duplicate item")
    assertEq(g2C.NumLeftToGrab, 2, "guest2 decremented 3->2")
    assertEq(g2C.hiddenCalls, 1, "guest2 hid 1 cluster mesh")

    -- Step 2: Guest1 vacuums 1 item (2 -> 1)
    g1C:SpawnVacuumItem({ X = 1, Y = 0, Z = 0 }, 500)
    sim:advance(1.5)
    assertEq(hCluster.NumLeftToGrab, 1, "host decremented 2->1 after vacuum")
    assertEq(g2C.NumLeftToGrab, 1, "guest2 decremented 2->1 after vacuum")

    -- Step 3: Host picks the last item (1 -> 0)
    sim.wireLog = {}
    hCluster:PickUpItem(true, {})
    sim:advance(1.5)
    assertEq(hCluster.NumLeftToGrab, 0, "host depleted to 0")
    for idx, gc in ipairs({ g1C, g2C }) do
        assertEq(gc.NumLeftToGrab, 0, "guest" .. idx .. " depleted to 0")
        assertEq(gc.SuccessfullyGrabbed, true, "guest" .. idx .. " SuccessfullyGrabbed=true")
        assertEq(gc.Highlight._active, false, "guest" .. idx .. " Highlight off")
        assertEq(gc.baseMesh:IsVisible(), true, "guest" .. idx .. " NeverHideMesh base stays visible")
        for mIdx, cm in ipairs(gc.clusterMeshes) do
            assertEq(cm:IsVisible(), false, "guest" .. idx .. " cluster mesh " .. mIdx .. " hidden")
        end
    end
    local guestEcho = countWire(sim, function(m)
        return m.from ~= "host" and m.data:find("g.vis.cluster", 1, true) ~= nil
    end)
    assertEq(guestEcho, 0, "guests must not echo g.vis.cluster when host depletes")
    sim:assertNoErrors()
end)

test("clusters: far guest (>3000 uu) denied mutating host cluster", function()
    local hCluster
    local sim = makeReadySession({
        guests = 1,
        setupBeforeLoad = function(s)
            hCluster = s.host:spawnGrabCluster("BP_Spawn_Resource_Grab_Multi_CoalCluster_Large_C", {
                loc = { X = 4200, Y = 0, Z = 0 },
                count = 3,
            })
        end,
    })
    sim.guests[1]:setLocation({ X = 0, Y = 0, Z = 0 })
    local gC = findNearestActor(sim.guests[1], "BP_Spawn_Resource_Grab_Multi_CoalCluster_Large_C", 4200, 0, 0, 10)
    assertTrue(gC ~= nil, "mirrored cluster exists")

    gC:PickUpItem(true, {})
    sim:advance(1.5)
    assertEq(hCluster.NumLeftToGrab, 3, "far guest cannot decrement host cluster")
    sim:assertNoErrors()
end)

test("clusters [MUTATION noclustersync]: guest pick must NOT decrement host cluster", function()
    local hCluster
    local sim = makeReadySession({
        guests = 1,
        mutate = "noclustersync",
        setupBeforeLoad = function(s)
            hCluster = s.host:spawnGrabCluster("BP_Spawn_Resource_Grab_Multi_CoalCluster_Large_C", {
                loc = { X = 350, Y = 0, Z = 0 },
                count = 3,
            })
        end,
    })
    local gC = findNearestActor(sim.guests[1], "BP_Spawn_Resource_Grab_Multi_CoalCluster_Large_C", 350, 0, 0, 10)
    assertTrue(gC ~= nil, "mirrored cluster exists")
    gC:PickUpItem(true, {})
    sim:advance(1.5)
    assertEq(hCluster.NumLeftToGrab, 3, "noclustersync mutation must prevent host decrement")
    sim:assertNoErrors()
end)

-- ============================================================================
-- Suite 6: Collectible audio-log boxes (visual.lua + net.lua)
-- ============================================================================

test("audiolog: host-first and guest-first sync open state + host LogBook without duplicate items", function()
    local hLog1, hLog2
    local sim = makeReadySession({
        guests = 2,
        setupBeforeLoad = function(s)
            hLog1 = s.host:spawnAudioLog({ loc = { X = 400, Y = 100, Z = 0 }, logbookPath = "/Game/Gameplay/Narrative/Logbook/LOG_01.LOG_01" })
            hLog2 = s.host:spawnAudioLog({ loc = { X = 460, Y = 100, Z = 0 }, logbookPath = "/Game/Gameplay/Narrative/Logbook/LOG_02.LOG_02" })
        end,
    })
    local g1L1 = findNearestActor(sim.guests[1], "BP_Spawn_Resource_Grab_AudioLog_C", 400, 100, 0, 10)
    local g2L1 = findNearestActor(sim.guests[2], "BP_Spawn_Resource_Grab_AudioLog_C", 400, 100, 0, 10)
    local g1L2 = findNearestActor(sim.guests[1], "BP_Spawn_Resource_Grab_AudioLog_C", 460, 100, 0, 10)
    local g2L2 = findNearestActor(sim.guests[2], "BP_Spawn_Resource_Grab_AudioLog_C", 460, 100, 0, 10)
    assertTrue(g1L1 and g2L1 and g1L2 and g2L2, "both audio logs mirrored to both guests")

    -- Case A: Host grabs Log 1
    sim.wireLog = {}
    hLog1["BndEvt__Highlight_K2Node_ComponentBoundEvent_0_OnHighlightInteract__DelegateSignature"](hLog1)
    sim:advance(1.5)
    for idx, gl in ipairs({ g1L1, g2L1 }) do
        assertEq(gl.open, true, "guest" .. idx .. " Log 1 open=true")
        assertEq(gl.openLoadCalls, 1, "guest" .. idx .. " called DataBlock_OpenLoad")
        assertEq(gl.SuccessfullyGrabbed, true, "guest" .. idx .. " SuccessfullyGrabbed=true")
        assertEq(gl.Highlight._active, false, "guest" .. idx .. " Highlight off")
        assertEq(gl.GrabbableMesh:IsValid(), false, "guest" .. idx .. " GrabbableMesh destroyed")
        assertEq(#sim.guests[idx].inventory, 0, "guest" .. idx .. " gained no duplicate item")
    end
    local gEcho = countWire(sim, function(m)
        return m.from ~= "host" and m.data:find("g.vis.audiolog", 1, true) ~= nil
    end)
    assertEq(gEcho, 0, "guests must not echo g.vis.audiolog")

    -- Case B: Guest 1 grabs Log 2
    local hostInvBefore = #sim.host.inventory
    g1L2["BndEvt__Highlight_K2Node_ComponentBoundEvent_0_OnHighlightInteract__DelegateSignature"](g1L2)
    sim:advance(1.5)
    assertEq(hLog2.open, true, "host Log 2 open=true")
    assertEq(hLog2.SuccessfullyGrabbed, true, "host Log 2 SuccessfullyGrabbed=true")
    assertEq(hLog2.Highlight._active, false, "host Log 2 Highlight off")
    assertEq(#sim.host.inventory, hostInvBefore, "host gained no duplicate item when guest1 grabbed Log 2")
    -- Host LogBook must have received LOG_02
    local foundLog2 = false
    for _, p in ipairs(sim.host.logbook) do if p:find("LOG_02", 1, true) then foundLog2 = true end end
    assertTrue(foundLog2, "host LogBook recorded LOG_02 from guest1 grab")
    -- Guest 2 also opened Log 2
    assertEq(g2L2.open, true, "guest2 Log 2 synced open")
    assertEq(g2L2.SuccessfullyGrabbed, true, "guest2 Log 2 SuccessfullyGrabbed=true")
    sim:assertNoErrors()
end)

test("audiolog: far guest (>3000 uu) denied opening host audio log", function()
    local hLog
    local sim = makeReadySession({
        guests = 1,
        setupBeforeLoad = function(s)
            hLog = s.host:spawnAudioLog({ loc = { X = 4500, Y = 0, Z = 0 } })
        end,
    })
    sim.guests[1]:setLocation({ X = 0, Y = 0, Z = 0 })
    local gLog = findNearestActor(sim.guests[1], "BP_Spawn_Resource_Grab_AudioLog_C", 4500, 0, 0, 10)
    assertTrue(gLog ~= nil, "mirrored audio log exists")

    gLog["BndEvt__Highlight_K2Node_ComponentBoundEvent_0_OnHighlightInteract__DelegateSignature"](gLog)
    sim:advance(1.5)
    assertEq(hLog.open, false, "far guest cannot open host audio log")
    assertEq(hLog.SuccessfullyGrabbed, false, "host audio log remains ungrabbed")
    sim:assertNoErrors()
end)

test("audiolog [MUTATION noaudiologsync]: guest grab must NOT open host audio log or add LogBook entry", function()
    local hLog
    local sim = makeReadySession({
        guests = 1,
        mutate = "noaudiologsync",
        setupBeforeLoad = function(s)
            hLog = s.host:spawnAudioLog({ loc = { X = 400, Y = 0, Z = 0 }, logbookPath = "/Game/Gameplay/Narrative/Logbook/LOG_MUT.LOG_MUT" })
        end,
    })
    local gLog = findNearestActor(sim.guests[1], "BP_Spawn_Resource_Grab_AudioLog_C", 400, 0, 0, 10)
    assertTrue(gLog ~= nil, "mirrored audio log exists")
    gLog["BndEvt__Highlight_K2Node_ComponentBoundEvent_0_OnHighlightInteract__DelegateSignature"](gLog)
    sim:advance(1.5)
    assertEq(hLog.open, false, "noaudiologsync must prevent host open")
    assertEq(hLog.SuccessfullyGrabbed, false, "noaudiologsync must prevent host SuccessfullyGrabbed")
    assertEq(#sim.host.logbook, 0, "noaudiologsync must prevent host LogBook addition")
    sim:assertNoErrors()
end)

-- ============================================================================
-- Suite 7: Reactive lockboxes (loot.lua kind R)
-- ============================================================================

test("lockbox: host-first and guest-first removal syncs across host + 2 guests (attached World Actor skipped by W scan)", function()
    local hBox1, hBox2
    local sim = makeReadySession({
        guests = 2,
        setupBeforeLoad = function(s)
            hBox1 = s.host:spawnReactiveLockbox({ loc = { X = 500, Y = 0, Z = 0 } })
            hBox2 = s.host:spawnReactiveLockbox({ loc = { X = 580, Y = 0, Z = 0 } })
        end,
    })
    local g1B1 = findNearestActor(sim.guests[1], "BP_Spawn_Resource_ReactiveLockbox_Acid_C", 500, 0, 0, 10)
    local g2B1 = findNearestActor(sim.guests[2], "BP_Spawn_Resource_ReactiveLockbox_Acid_C", 500, 0, 0, 10)
    local g1B2 = findNearestActor(sim.guests[1], "BP_Spawn_Resource_ReactiveLockbox_Acid_C", 580, 0, 0, 10)
    local g2B2 = findNearestActor(sim.guests[2], "BP_Spawn_Resource_ReactiveLockbox_Acid_C", 580, 0, 0, 10)
    assertTrue(g1B1 and g2B1 and g1B2 and g2B2, "both lockboxes mirrored to both guests")

    -- Verify attached World Actor was NOT mirrored separately as a loose WorldItem (only 2 WorldItems exist on guest1, owned by the 2 spawners)
    local g1WorldItems = sim.guests[1].findAllOf("BP_WorldItem_ReactiveLockbox_Base_C")
    assertEq(#g1WorldItems, 2, "attached lockbox World Actors must not be duplicated by W scan")

    -- Case A: Host takes lockbox 1 (World Actor destroyed)
    hBox1["World Actor"]:K2_DestroyActor()
    sim:advance(1.5)
    for idx, gb in ipairs({ g1B1, g2B1 }) do
        assertEq(gb["World Actor"]:IsValid(), false, "guest" .. idx .. " Box 1 World Actor destroyed")
        assertTrue(gb.handleRemovalCount >= 1, "guest" .. idx .. " Box 1 HandleRemoval ran")
    end

    -- Case B: Guest 1 takes lockbox 2
    g1B2["World Actor"]:K2_DestroyActor()
    sim:advance(1.5)
    assertEq(hBox2["World Actor"]:IsValid(), false, "host Box 2 World Actor destroyed")
    assertTrue(hBox2.handleRemovalCount >= 1, "host Box 2 HandleRemoval ran")
    assertEq(g2B2["World Actor"]:IsValid(), false, "guest2 Box 2 World Actor destroyed")
    assertTrue(g2B2.handleRemovalCount >= 1, "guest2 Box 2 HandleRemoval ran")
    sim:assertNoErrors()
end)

test("lockbox: async late World Actor spawn on guest is cleaned up after host already took lockbox", function()
    local sim = mock.newSession({ root = repoRoot, guests = 1 })
    local hBox = sim.host:spawnReactiveLockbox({ loc = { X = 600, Y = 0, Z = 0 } })
    -- Load host first so loot.lua registers the live lockbox (hadLockbox=true), then host takes it before guest joins
    sim:loadModules({ "net", "foliage", "visual", "loot", "guestact" }, { sim.host })
    sim:advance(1.0)
    hBox["World Actor"]:K2_DestroyActor()
    sim:advance(1.0)

    -- Now guest1 joins whose ConstructionScript spawns its World Actor asynchronously 800ms after the spawner spawns
    sim.guests[1].nextLockboxAsyncMs = 800
    sim:loadModules({ "net", "foliage", "visual", "loot", "guestact" }, { sim.guests[1] })
    sim:handshake()
    sim:advance(2.5)

    local gBox = findNearestActor(sim.guests[1], "BP_Spawn_Resource_ReactiveLockbox_Acid_C", 600, 0, 0, 10)
    assertTrue(gBox ~= nil, "mirrored lockbox spawner exists")
    assertEq(gBox["World Actor"]:IsValid(), false, "async late World Actor on guest was cleaned up")
    assertTrue(gBox.handleRemovalCount >= 1, "HandleRemoval ran after async cleanup")
    sim:assertNoErrors()
end)

test("lockbox: far guest (>3000 uu) denied removing host lockbox", function()
    local hBox
    local sim = makeReadySession({
        guests = 1,
        setupBeforeLoad = function(s)
            hBox = s.host:spawnReactiveLockbox({ loc = { X = 4800, Y = 0, Z = 0 } })
        end,
    })
    sim.guests[1]:setLocation({ X = 0, Y = 0, Z = 0 })
    local gBox = findNearestActor(sim.guests[1], "BP_Spawn_Resource_ReactiveLockbox_Acid_C", 4800, 0, 0, 10)
    assertTrue(gBox ~= nil, "mirrored lockbox exists")

    gBox["World Actor"]:K2_DestroyActor()
    sim:advance(1.5)
    assertEq(hBox["World Actor"]:IsValid(), true, "far guest cannot destroy host lockbox World Actor")
    sim:assertNoErrors()
end)

test("lockbox [MUTATION nolockboxsync]: guest take must NOT destroy host lockbox World Actor", function()
    local hBox
    local sim = makeReadySession({
        guests = 1,
        mutate = "nolockboxsync",
        setupBeforeLoad = function(s)
            hBox = s.host:spawnReactiveLockbox({ loc = { X = 520, Y = 0, Z = 0 } })
        end,
    })
    local gBox = findNearestActor(sim.guests[1], "BP_Spawn_Resource_ReactiveLockbox_Acid_C", 520, 0, 0, 10)
    assertTrue(gBox ~= nil, "mirrored lockbox exists")
    gBox["World Actor"]:K2_DestroyActor()
    sim:advance(1.5)
    assertEq(hBox["World Actor"]:IsValid(), true, "nolockboxsync mutation must keep host World Actor alive")
    sim:assertNoErrors()
end)

-- ============================================================================
-- Suite 8: Post-Hook regressions, real common/safety fidelity, & latency races
-- ============================================================================

test("clusters: post-hook first pick before prop scan syncs 3->2 and full-inventory PickUpItem is ignored", function()
    local sim = makeReadySession({ guests = 1 })
    -- Spawn a brand-new placed cluster on host and guest AFTER handshake so state(o) has NOT scanned it yet (clusterLast == nil)
    local hCluster = sim.host:spawnGrabCluster("BP_Spawn_Resource_Grab_Multi_CoalCluster_Large_C", {
        name = "BP_PlacedCluster_Unseeded_1",
        loc = { X = 180, Y = 0, Z = 0 },
        placed = true,
        count = 3,
    })
    local gCluster = sim.guests[1]:spawnGrabCluster("BP_Spawn_Resource_Grab_Multi_CoalCluster_Large_C", {
        name = "BP_PlacedCluster_Unseeded_1",
        loc = { X = 180, Y = 0, Z = 0 },
        placed = true,
        count = 3,
        inventoryFull = true,
    })

    -- Full inventory PickUpItem on guest (out.Success == false) must NOT send g.vis.cluster or decrement host
    sim.wireLog = {}
    gCluster:PickUpItem(true, {})
    sim:advance(0.6)
    assertEq(gCluster.NumLeftToGrab, 3, "guest count unchanged when inventory full")
    assertEq(hCluster.NumLeftToGrab, 3, "host count unchanged when guest inventory full")
    assertEq(countWire(sim, function(m) return m.data:find("g.vis.cluster", 1, true) ~= nil end), 0, "no g.vis.cluster sent on failed PickUpItem")

    -- Free inventory and pick immediately (while clusterLast is still nil!): Post-Hook must see out.Success == true and sync 3->2
    gCluster.inventoryFull = false
    gCluster:PickUpItem(true, {})
    sim:advance(0.6)
    assertEq(gCluster.NumLeftToGrab, 2, "guest decremented 3->2")
    assertEq(hCluster.NumLeftToGrab, 2, "host decremented 3->2 from unseeded post-hook pick")
    sim:assertNoErrors()
end)

test("audiolog: full-inventory interact opens lid locally without destroying host item; retry after freeing space syncs", function()
    local hLog
    local sim = makeReadySession({
        guests = 1,
        setupBeforeLoad = function(s)
            hLog = s.host:spawnAudioLog({ loc = { X = 420, Y = 50, Z = 0 }, logbookPath = "/Game/Gameplay/Narrative/Logbook/LOG_FULL.LOG_FULL" })
        end,
    })
    local gLog = findNearestActor(sim.guests[1], "BP_Spawn_Resource_Grab_AudioLog_C", 420, 50, 0, 10)
    assertTrue(gLog ~= nil, "mirrored audio log exists")

    -- Guest interacts while inventory is full: box lid opens locally, cassette stays inside, host must NOT lose item
    gLog.inventoryFull = true
    sim.wireLog = {}
    gLog["BndEvt__Highlight_K2Node_ComponentBoundEvent_0_OnHighlightInteract__DelegateSignature"](gLog)
    sim:advance(1.5)

    assertEq(gLog.open, true, "guest box lid opened locally")
    assertEq(gLog.SuccessfullyGrabbed, false, "guest did not receive cassette with full inventory")
    assertEq(gLog.GrabbableMesh:IsValid(), true, "guest cassette mesh kept intact")
    assertEq(hLog.open, false, "host audio log stays closed")
    assertEq(hLog.SuccessfullyGrabbed, false, "host audio log stays available")
    assertEq(hLog.GrabbableMesh:IsValid(), true, "host cassette mesh NOT destroyed")
    assertEq(#sim.host.logbook, 0, "host LogBook stays empty")
    assertEq(countWire(sim, function(m) return m.data:find("g.vis.audiolog", 1, true) ~= nil end), 0, "no g.vis.audiolog sent on full inventory")

    -- Guest frees a slot and grabs the cassette: must now sync to host + LogBook
    gLog.inventoryFull = false
    gLog:ShortGrabComplete({})
    sim:advance(1.5)
    assertEq(gLog.SuccessfullyGrabbed, true, "guest grabbed cassette after freeing inventory")
    assertEq(hLog.open, true, "host audio log opened after real grab")
    assertEq(hLog.SuccessfullyGrabbed, true, "host audio log marked taken")
    assertEq(hLog.GrabbableMesh:IsValid(), false, "host cassette mesh destroyed after real grab")
    assertEq(#sim.host.logbook, 1, "host LogBook credited after real grab")
    sim:assertNoErrors()
end)

test("radiobits: Long Grab Complete syncs bidirectionally without duplicate item", function()
    local hRadio, g1Radio, g2Radio
    local sim = makeReadySession({
        guests = 2,
        setupBeforeLoad = function(s)
            hRadio = s.host:spawnRadioBits({ loc = { X = 110, Y = 110, Z = 0 } })
            g1Radio = s.guests[1]:spawnRadioBits({ loc = { X = 110, Y = 110, Z = 0 } })
            g2Radio = s.guests[2]:spawnRadioBits({ loc = { X = 110, Y = 110, Z = 0 } })
        end,
    })
    g1Radio["Long Grab Complete"](g1Radio)
    sim:advance(2.5)
    assertEq(#sim.guests[1].inventory, 1, "guest1 got 1 item via Long Grab Complete")
    assertEq(#sim.host.inventory, 0, "host got no duplicate item")
    assertEq(hRadio.SuccessfullyGrabbed, true, "host marked taken")
    assertEq(#sim.host.scanned, 1, "host scanned ItemToGrab")
    assertEq(g2Radio.SuccessfullyGrabbed, true, "guest2 synced taken")
    sim:assertNoErrors()
end)

test("runtime: real common.lua PTNative_Find rejects unknown hook & real safety.lua blocks guest SaveGame slot", function()
    local sim = makeReadySession({ guests = 1 })
    local okBad, errBad = pcall(sim.guests[1].env.RegisterHook, "/Game/Nope.Nope_C:BadFn", function() end)
    assertEq(okBad, false, "unknown UFunction RegisterHook must fail fast via PTNative_Find")
    assertTrue(tostring(errBad):find("is not loaded", 1, true) ~= nil, "common.lua error mentions 'is not loaded'")

    local guestSlot = select(1, sim.guests[1]:callNative(
        "/Script/PenDriverPro.BaseSaveGameManager:SaveGame",
        sim.guests[1].saveMgr,
        function(_, slot) return slot end,
        3
    ))
    local hostSlot = select(1, sim.host:callNative(
        "/Script/PenDriverPro.BaseSaveGameManager:SaveGame",
        sim.host.saveMgr,
        function(_, slot) return slot end,
        3
    ))
    assertEq(guestSlot, -1, "real safety.lua pre-hook rewrites guest SaveGame slot to -1")
    assertEq(hostSlot, 3, "real safety.lua leaves host SaveGame slot untouched")
    sim:assertNoErrors()
end)

test("concurrency: simultaneous dual-guest grabs under 80ms latency converge cleanly with zero errors", function()
    local hCluster, hRadio, g1Radio, g2Radio, hLog, hBox
    local sim = makeReadySession({
        guests = 2,
        setupBeforeLoad = function(s)
            hCluster = s.host:spawnGrabCluster("BP_Spawn_Resource_Grab_Multi_CoalCluster_Large_C", { loc = { X = 200, Y = 0, Z = 0 }, count = 3 })
            hRadio = s.host:spawnRadioBits({ loc = { X = 220, Y = 0, Z = 0 } })
            g1Radio = s.guests[1]:spawnRadioBits({ loc = { X = 220, Y = 0, Z = 0 } })
            g2Radio = s.guests[2]:spawnRadioBits({ loc = { X = 220, Y = 0, Z = 0 } })
            hLog = s.host:spawnAudioLog({ loc = { X = 240, Y = 0, Z = 0 }, logbookPath = "/Game/Gameplay/Narrative/Logbook/LOG_RACE.LOG_RACE" })
            hBox = s.host:spawnReactiveLockbox({ loc = { X = 260, Y = 0, Z = 0 } })
        end,
    })
    local g1C = findNearestActor(sim.guests[1], "BP_Spawn_Resource_Grab_Multi_CoalCluster_Large_C", 200, 0, 0, 10)
    local g2C = findNearestActor(sim.guests[2], "BP_Spawn_Resource_Grab_Multi_CoalCluster_Large_C", 200, 0, 0, 10)
    local g1L = findNearestActor(sim.guests[1], "BP_Spawn_Resource_Grab_AudioLog_C", 240, 0, 0, 10)
    local g2L = findNearestActor(sim.guests[2], "BP_Spawn_Resource_Grab_AudioLog_C", 240, 0, 0, 10)
    local g1B = findNearestActor(sim.guests[1], "BP_Spawn_Resource_ReactiveLockbox_Acid_C", 260, 0, 0, 10)
    local g2B = findNearestActor(sim.guests[2], "BP_Spawn_Resource_ReactiveLockbox_Acid_C", 260, 0, 0, 10)

    -- Enable 80ms latency + 20ms jitter and trigger simultaneous grabs on both guests
    sim:setNetwork({ latencyMs = 80, jitterMs = 20 })
    g1C:PickUpItem(true, {})
    g2C:PickUpItem(true, {})
    g1Radio:ShortGrabComplete({})
    g2Radio:ShortGrabComplete({})
    g1L:ShortGrabComplete({})
    g2L:ShortGrabComplete({})
    g1B["World Actor"]:K2_DestroyActor()
    g2B["World Actor"]:K2_DestroyActor()
    sim:advance(3.0)

    assertTrue(hCluster.NumLeftToGrab >= 0 and hCluster.NumLeftToGrab <= 2, "cluster count valid after race")
    assertEq(g1C.NumLeftToGrab, hCluster.NumLeftToGrab, "guest1 cluster converged with host")
    assertEq(g2C.NumLeftToGrab, hCluster.NumLeftToGrab, "guest2 cluster converged with host")
    assertEq(hRadio.SuccessfullyGrabbed, true, "host RadioBits taken")
    assertEq(#sim.host.inventory, 0, "host gained zero duplicate items")
    assertEq(hLog.SuccessfullyGrabbed, true, "host AudioLog taken")
    assertEq(hLog.open, true, "host AudioLog open")
    assertEq(#sim.host.logbook, 1, "host LogBook recorded entry once")
    assertEq(hBox["World Actor"]:IsValid(), false, "host Lockbox World Actor destroyed")
    sim:assertNoErrors()
end)

-- ============================================================================
-- Suite 9: Direct execution of unmodified PacificTogetherTest scenarios/*.lua
-- ============================================================================

local function hasFailedCheck(res, name)
    for _, f in ipairs(res.failed) do
        if f.name == name then return true end
    end
    return false
end

test("scenario guestbreak: real scenarios/guestbreak.lua passes end-to-end", function()
    local res = mock.runScenario({
        root = repoRoot,
        scenario = "guestbreak",
        maxSeconds = 200,
        setupBeforeLoad = function(s)
            s.host:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 150, Y = 50, Z = 0 }, placed = true })
            s.guests[1]:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 150, Y = 50, Z = 0 }, placed = true })
        end,
    })
    assertTrue(res.ok, "guestbreak scenario failed: " .. (#res.failed > 0 and (res.failed[1].name .. " " .. res.failed[1].detail) or table.concat(res.errors, "; ")))
end)

test("scenario guestbreak [MUTATION noguestbreak]: real scenario fails host_target_broken", function()
    local res = mock.runScenario({
        root = repoRoot,
        scenario = "guestbreak",
        mutate = "noguestbreak",
        maxCheckTimeout = 10,
        maxSeconds = 150,
        setupBeforeLoad = function(s)
            s.host:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 150, Y = 50, Z = 0 }, placed = true })
            s.guests[1]:spawnCrash("BP_Destruct_ChainFence_Large_01_C", { loc = { X = 150, Y = 50, Z = 0 }, placed = true })
        end,
    })
    assertEq(res.ok, false, "noguestbreak must cause guestbreak scenario to fail")
    assertTrue(hasFailedCheck(res, "host_target_broken"), "host_target_broken check must fail under noguestbreak")
end)

test("scenario worldzone: real scenarios/worldzone.lua passes end-to-end", function()
    local res = mock.runScenario({
        root = repoRoot,
        scenario = "worldzone",
        maxSeconds = 200,
    })
    assertTrue(res.ok, "worldzone scenario failed: " .. (#res.failed > 0 and (res.failed[1].name .. " " .. res.failed[1].detail) or table.concat(res.errors, "; ")))
end)

test("scenario worldzone [MUTATION noplasma]: real scenario fails guest_generator_broken_follows_host", function()
    local res = mock.runScenario({
        root = repoRoot,
        scenario = "worldzone",
        mutate = "noplasma",
        maxCheckTimeout = 10,
        maxSeconds = 150,
    })
    assertEq(res.ok, false, "noplasma must cause worldzone scenario to fail")
    assertTrue(hasFailedCheck(res, "guest_generator_broken_follows_host"), "guest_generator_broken_follows_host must fail under noplasma")
end)

test("scenario pickupsync: real scenarios/pickupsync.lua passes end-to-end", function()
    local res = mock.runScenario({
        root = repoRoot,
        scenario = "pickupsync",
        maxSeconds = 200,
        setupBeforeLoad = function(s)
            s.host:spawnRadioBits({ name = "BP_Resource_Narrative_Q01_RadioBitsGrabbable_3", loc = { X = 100, Y = 100, Z = 0 } })
            s.guests[1]:spawnRadioBits({ name = "BP_Resource_Narrative_Q01_RadioBitsGrabbable_3", loc = { X = 100, Y = 100, Z = 0 } })
        end,
    })
    assertTrue(res.ok, "pickupsync scenario failed: " .. (#res.failed > 0 and (res.failed[1].name .. " " .. res.failed[1].detail) or table.concat(res.errors, "; ")))
end)

for _, mut in ipairs({
    { flag = "noclustersync", expectFail = "host_cluster_follows_guest" },
    { flag = "noaudiologsync", expectFail = "host_audiolog_follows_guest" },
    { flag = "nolockboxsync", expectFail = "host_lockbox_follows_guest" },
    { flag = "nograbsync", expectFail = "guest_bits_follows_host" },
}) do
    test("scenario pickupsync [MUTATION " .. mut.flag .. "]: real scenario fails " .. mut.expectFail, function()
        local res = mock.runScenario({
            root = repoRoot,
            scenario = "pickupsync",
            mutate = mut.flag,
            maxCheckTimeout = 10,
            maxSeconds = 150,
            setupBeforeLoad = function(s)
                s.host:spawnRadioBits({ name = "BP_Resource_Narrative_Q01_RadioBitsGrabbable_3", loc = { X = 100, Y = 100, Z = 0 } })
                s.guests[1]:spawnRadioBits({ name = "BP_Resource_Narrative_Q01_RadioBitsGrabbable_3", loc = { X = 100, Y = 100, Z = 0 } })
            end,
        })
        assertEq(res.ok, false, mut.flag .. " must cause pickupsync scenario to fail")
        assertTrue(hasFailedCheck(res, mut.expectFail), mut.expectFail .. " must fail under " .. mut.flag)
    end)
end

-- ============================================================================
-- Summary
-- ============================================================================
io.write(string.format("\n%d/%d checks passed (%d failed)\n", passed, total, failed))
if failed > 0 then
    os.exit(1)
end
