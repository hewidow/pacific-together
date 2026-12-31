-- Zero-game closed-loop sync test suite for guest upgrades, host ScanObject on lbadd, and wreck-part scan caching.
-- Covers:
--   1. core/net.lua protected intent wrapping for g.prog.upg & g.prog.lbadd (g.prog.hi stays unprotected before baseline)
--   2. world/progression.lua g.prog.lbadd calls ScanObject on host (setting WB.Scanning.* + LogBook) and broadcasts to guest2
--   3. world/progression.lua g.prog.upg bidirectional player-equipment upgrades, stale-save prune guard, 15 s in-flight grace, bad-path rejection
--   4. inventory/loot.lua kind P near/far timing fix
--   5. Failing mutations: noscansync, noupgsync, nopartnear
-- Usage: lua.exe tools/tests/test-prog-loot-sync.lua <repoRoot> [filter]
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
    if not cond then error(msg or "assertTrue failed", 2) end
end

local function countWire(sim, fn)
    local n = 0
    for _, m in ipairs(sim.wireLog) do if fn(m) then n = n + 1 end end
    return n
end

local function hasEntry(list, targetPath)
    for _, p in ipairs(list) do if p == targetPath then return true end end
    return false
end

local function hasUpgrade(peer, targetPath)
    local arr = peer.charMgr.PlayerUpgradesUnlocked
    for i = 1, #arr do
        local a = arr[i]
        if a and a:IsValid() and a:GetFullName():gsub("^%S+ ", "") == targetPath then return true end
    end
    return false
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

local function makeReadySession(opts)
    opts = opts or {}
    opts.root = repoRoot
    opts.guests = opts.guests or 2
    local sim = mock.newSession(opts)
    if opts.setupBeforeLoad then opts.setupBeforeLoad(sim) end
    sim:loadModules(opts.modules or { "net", "progression", "loot" })
    sim:handshake()
    sim:advance(4.0)
    return sim
end

-- ============================================================================
-- 1. Intent protection
-- ============================================================================

test("net: g.prog.upg and g.prog.lbadd are wrapped in g.net.intent while g.prog.hi stays unprotected", function()
    local sim = mock.newSession({ root = repoRoot, guests = 1 })
    sim:loadModules({ "net", "progression", "loot" })
    sim:advance(3.5)
    local g1 = sim.guests[1]
    assertTrue(countWire(sim, function(m) return m.from == "guest1" and m.kind == "g.prog.hi" end) >= 1, "g.prog.hi sent before baseline")

    sim:handshake()
    sim:advance(3.0)
    sim.wireLog = {}

    local scanPath = "/Game/Gameplay/Narrative/Logbook/LOG_Anomaly_Spark.LOG_Anomaly_Spark"
    local upgPath = "/Game/Gameplay/Inventory/Items/PlayerEquipment/Armor/IA_PlayerEquipment_Armor_Lead_T1.IA_PlayerEquipment_Armor_Lead_T1"
    g1.progMgr:ScanObject(g1:asset("LogBookData", scanPath))
    g1.charMgr["Add Player Upgrade"](g1.charMgr, g1:asset("ItemArchetype", upgPath))
    sim:advance(2.5)

    assertEq(countWire(sim, function(m) return m.from == "guest1" and m.kind == "g.prog.lbadd" end), 0, "raw g.prog.lbadd forbidden")
    assertEq(countWire(sim, function(m) return m.from == "guest1" and m.kind == "g.prog.upg" end), 0, "raw g.prog.upg forbidden")
    assertEq(countWire(sim, function(m) return m.from == "guest1" and m.kind == "g.net.intent" and m.data:find("|g.prog.lbadd|", 1, true) ~= nil end), 1, "wrapped lbadd")
    assertEq(countWire(sim, function(m) return m.from == "guest1" and m.kind == "g.net.intent" and m.data:find("|g.prog.upg|", 1, true) ~= nil end), 1, "wrapped upg")
    sim:assertNoErrors()
end)

-- ============================================================================
-- 2. Enhanced g.prog.lbadd (ScanObject + WB.Scanning.* + broadcast)
-- ============================================================================

test("prog lbadd: host calls ScanObject (WB.Scanning.* + LogBook) and broadcasts to guest2", function()
    local sim = makeReadySession({ guests = 2 })
    local scanPath = "/Game/Gameplay/Narrative/Logbook/LOG_Hazard_Tesla.LOG_Hazard_Tesla"
    sim.guests[1].progMgr:ScanObject(sim.guests[1]:asset("LogBookData", scanPath))
    sim:advance(4.0)

    assertTrue(hasEntry(sim.host.logbook, scanPath), "host LogBook has scanned entry")
    assertTrue(sim.host.progMgr.GlobalWhiteboard:GetTagFloat("WB.Scanning.LOG_Hazard_Tesla") ~= nil, "host WB.Scanning tag set via ScanObject")
    assertTrue(hasEntry(sim.guests[2].logbook, scanPath), "guest2 received LogBook entry")
    assertTrue(sim.guests[2].progMgr.GlobalWhiteboard:GetTagFloat("WB.Scanning.LOG_Hazard_Tesla") ~= nil, "guest2 received WB.Scanning tag")
    sim:assertNoErrors()
end)

-- ============================================================================
-- 3. Bidirectional player-equipment upgrades (g.prog.upg)
-- ============================================================================

test("prog upg: guest upgrade reaches host and guest2 without echo; bad paths rejected", function()
    local sim = makeReadySession({ guests = 2 })
    local upgPath = "/Game/Gameplay/Inventory/Items/PlayerEquipment/Backpack/IA_PlayerEquipment_Backpack_T2.IA_PlayerEquipment_Backpack_T2"
    sim.wireLog = {}

    sim.guests[1].charMgr["Add Player Upgrade"](sim.guests[1].charMgr, sim.guests[1]:asset("ItemArchetype", upgPath))
    sim:advance(3.0)

    assertTrue(hasUpgrade(sim.host, upgPath), "host unlocked guest upgrade")
    assertTrue(hasUpgrade(sim.guests[2], upgPath), "guest2 received upgrade from host")
    assertEq(countWire(sim, function(m) return m.from == "guest2" and m.kind == "g.net.intent" and m.data:find("|g.prog.upg|", 1, true) ~= nil end), 0, "guest2 must not echo")

    local before = #sim.host.charMgr.PlayerUpgradesUnlocked
    sim.guests[1].env.PTNative_MsgToHost(sim.guests[1].localPC:GetAddress(), "g.prog.upg", "/Game/Gameplay/Inventory/Items/Resources/IA_Resource_Steel.IA_Resource_Steel")
    sim.guests[1].env.PTNative_MsgToHost(sim.guests[1].localPC:GetAddress(), "g.prog.upg", "/Game/Gameplay/Inventory/Items/PlayerEquipment/../Bad/IA_PlayerEquipment_Bad.IA_PlayerEquipment_Bad")
    sim:advance(1.0)
    assertEq(#sim.host.charMgr.PlayerUpgradesUnlocked, before, "invalid upgrade paths rejected")
    sim:assertNoErrors()
end)

test("prog upg: stale prior-save upgrade is pruned and never uploaded; in-flight upgrade survives stale g.prog.pu", function()
    local stalePath = "/Game/Gameplay/Inventory/Items/PlayerEquipment/Armor/IA_PlayerEquipment_Armor_Stale_T3.IA_PlayerEquipment_Armor_Stale_T3"
    local freshPath = "/Game/Gameplay/Inventory/Items/PlayerEquipment/Gloves/IA_PlayerEquipment_Gloves_Fresh_T1.IA_PlayerEquipment_Gloves_Fresh_T1"
    local sim = mock.newSession({ root = repoRoot, guests = 1 })
    sim.guests[1].charMgr["Add Player Upgrade"](sim.guests[1].charMgr, sim.guests[1]:asset("ItemArchetype", stalePath))
    sim:loadModules({ "net", "progression", "loot" })
    sim:handshake()
    sim:advance(3.0)

    assertTrue(not hasUpgrade(sim.host, stalePath), "stale prior-save upgrade must NOT upload to host")
    assertTrue(not hasUpgrade(sim.guests[1], stalePath), "stale prior-save upgrade pruned on guest")

    -- Simulate guest crafting a new upgrade and immediately receiving an older empty g.prog.pu snapshot
    sim.guests[1].charMgr["Add Player Upgrade"](sim.guests[1].charMgr, sim.guests[1]:asset("ItemArchetype", freshPath))
    sim.host.env.PTNative_MsgToGuest(sim.guests[1].hostPcAddr, "g.prog.pu", "")
    sim:advance(0.5)
    assertTrue(hasUpgrade(sim.guests[1], freshPath), "15 s puSentUp grace keeps newly crafted upgrade alive")
    sim:advance(2.5)
    assertTrue(hasUpgrade(sim.host, freshPath), "newly crafted upgrade reached host")
    sim:assertNoErrors()
end)

-- ============================================================================
-- 4. inventory/loot.lua kind P near/far timing regression fix
-- ============================================================================

test("loot P: nearby wreck part syncs promptly and far part syncs within 15 s", function()
    local sim = makeReadySession({
        guests = 1,
        setupBeforeLoad = function(s)
            s.host:spawnWreckPart({ loc = { X = 100, Y = 0, Z = 0 }, fuel = 5.0 })
            for i = 1, 30 do
                s.host:spawnWreckPart({ loc = { X = 8000 + i * 200, Y = 0, Z = 0 }, fuel = 5.0 })
            end
        end,
    })
    local gParts = sim.guests[1].findAllOf("LootableTemplatePart")
    assertEq(#gParts, 31, "guest received all 31 wreck parts")

    local hNear, hFar, gNear, gFar
    for _, p in ipairs(sim.host.findAllOf("LootableTemplatePart")) do
        if p:K2_GetActorLocation().X < 1000 then hNear = p elseif not hFar then hFar = p end
    end
    for _, p in ipairs(gParts) do
        local x = p:K2_GetActorLocation().X
        if x < 1000 then gNear = p elseif math.abs(x - hFar:K2_GetActorLocation().X) < 10 then gFar = p end
    end
    sim:advance(15.0)
    gNear.ItemInstance._fuel = 1.25
    sim:advance(4.0)
    assertEq(hNear.ItemInstance._fuel, 1.25, "host received nearby wreck part fuel within 4 s")

    gFar.ItemInstance._fuel = 2.50
    sim:advance(15.0)
    assertEq(hFar.ItemInstance._fuel, 2.50, "host received far wreck part fuel within 15 s")
    sim:assertNoErrors()
end)

-- ============================================================================
-- 5. Failing mutations
-- ============================================================================

test("mutation noscansync: guest scan does not reach host", function()
    local sim = makeReadySession({ guests = 1, mutate = "noscansync" })
    local scanPath = "/Game/Gameplay/Narrative/Logbook/LOG_Mut_Scan.LOG_Mut_Scan"
    sim.guests[1].progMgr:ScanObject(sim.guests[1]:asset("LogBookData", scanPath))
    sim:advance(4.0)
    assertTrue(not hasEntry(sim.host.logbook, scanPath), "noscansync blocks guest scan")
    sim:assertNoErrors()
end)

test("mutation noupgsync: guest player upgrade does not reach host", function()
    local sim = makeReadySession({ guests = 1, mutate = "noupgsync" })
    local upgPath = "/Game/Gameplay/Inventory/Items/PlayerEquipment/Armor/IA_PlayerEquipment_Armor_Mut_T1.IA_PlayerEquipment_Armor_Mut_T1"
    sim.guests[1].charMgr["Add Player Upgrade"](sim.guests[1].charMgr, sim.guests[1]:asset("ItemArchetype", upgPath))
    sim:advance(4.0)
    assertTrue(not hasUpgrade(sim.host, upgPath), "noupgsync blocks guest upgrade")
    sim:assertNoErrors()
end)

test("mutation nopartnear: far wreck part lags behind under 30 s cooldown", function()
    local sim = makeReadySession({
        guests = 1,
        mutate = "nopartnear",
        setupBeforeLoad = function(s)
            for i = 1, 30 do
                s.host:spawnWreckPart({ loc = { X = 8000 + i * 200, Y = 0, Z = 0 }, fuel = 5.0 })
            end
        end,
    })
    local gParts = sim.guests[1].findAllOf("LootableTemplatePart")
    assertEq(#gParts, 30, "guest received all 30 far wreck parts")
    sim:advance(1.0)
    for _, p in ipairs(gParts) do p.ItemInstance._fuel = 1.11 end
    sim:advance(12.0)
    local updated = 0
    for _, p in ipairs(sim.host.findAllOf("LootableTemplatePart")) do
        if p.ItemInstance._fuel == 1.11 then updated = updated + 1 end
    end
    assertTrue(updated < 30, string.format("nopartnear should lag on 30 s cooldown (updated=%d/30)", updated))
    sim:assertNoErrors()
end)

io.write(string.format("\nSummary: %d/%d passed (%d failed)\n", passed, total, failed))
if failed > 0 then os.exit(1) end
