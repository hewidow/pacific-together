-- guestbreak: the guest breaks its own copy of a mirrored destructible (a BP_Destruct_* fence/barricade, e.g. the chain-link
-- fence): the HOST's actor must break too. The guest calls ComplexBreak on its local copy (the function the game's F kick
-- ends in; a rendered key press is not driven). Run: tools\run-test.ps1 -Scenario guestbreak -Fixture zone -Headless .
-- Mutation noguestbreak switches the guest's break request off, so this scenario must fail.
return function(T)
    local L = require("scenarios.sessionlib")(T)
    local mapName = "Rural_Forest_Radio_Scylla_02"
    local function parse(t) return t:match("^([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)$") end
    local function same(v, mesh, p)
        if not T.inWorld(v) then return false end
        local bm = v.BaseMesh
        if not (bm and bm:IsValid()) then return false end
        local sm = bm.StaticMesh
        if not (sm and sm:IsValid()) or sm:GetFullName():match("^%S+ (.+)$") ~= mesh then return false end
        local q = v:K2_GetActorLocation()
        return (q.X - p.X) ^ 2 + (q.Y - p.Y) ^ 2 + (q.Z - p.Z) ^ 2 < 30 ^ 2
    end
    local function gone(a) return not a:IsValid() or a:HasAnyInternalFlags(EInternalObjectFlags.PendingKill) or a.IsBroken end
    if T.ROLE == "host" then
        local steps, got, target, cls, mesh, p = {}, {}, nil, nil, nil, nil
        local function add(s) steps[#steps + 1] = s end
        local function poll()
            while true do
                local k, d = PTNative_MsgPoll("t.guestbreak.")
                if not k then return end
                got[k] = d
            end
        end
        for _, s in ipairs(T.loadFixture("zone")) do add(s) end
        add({ check = "host_listen", timeout = 120, cond = function() return T.netMode() == "listen" and T.listening() and T.map() == mapName end })
        add({ check = "host_guest_in", timeout = 240, cond = function() return L.guestChar() ~= nil end })
        add({ wait = 8 })
        add({ run = function()
            local me = T.myPawn():K2_GetActorLocation()
            local bd
            local function scan(list)
                for _, v in ipairs(list or {}) do
                    local n = v:GetFullName()
                    if n:find("BP_Destruct_", 1, true) and T.inWorld(v) and not v.IsBroken and v.BaseMesh and v.BaseMesh:IsValid()
                        and v.BaseMesh.StaticMesh and v.BaseMesh.StaticMesh:IsValid() then
                        local mp = v.BaseMesh.StaticMesh:GetFullName():match("^%S+ (.+)$")
                        local q = v:K2_GetActorLocation()
                        local d = (q.X - me.X) ^ 2 + (q.Y - me.Y) ^ 2 + (q.Z - me.Z) ^ 2
                        if not bd or d < bd then target, bd, mesh, p = v, d, mp, q end
                    end
                end
            end
            scan(FindAllOf("BP_Destruct_ChainFence_Large_01_C"))
            if not target then scan(FindAllOf("BP_Crash_Complex_Base_C")) end
            assert(target, "no mirrored complex BP_Destruct_* breakable in the zone")
            cls = target:GetClass():GetFName():ToString()
            local gpc = L.remotePCs()[1]
            local gl = { X = p.X + 120, Y = p.Y, Z = p.Z + 80 }
            PTNative_MsgToGuest(gpc:GetAddress(), "t.tp", string.format("%.0f\t%.0f\t%.0f", gl.X, gl.Y, gl.Z))
            pcall(function() L.guestChar():K2_TeleportTo(gl, { Pitch = 0, Yaw = 0, Roll = 0 }) end)
            PTNative_MsgToGuest(gpc:GetAddress(), "t.guestbreak.target", string.format("%s|%s|%.1f|%.1f|%.1f", cls, mesh, p.X, p.Y, p.Z))
            T.log("PT|info guestbreak target %s %s %.0f %.0f %.0f", cls, mesh, p.X, p.Y, p.Z)
        end })
        add({ check = "guest_copy_ready", timeout = 90, cond = function() poll(); return got["t.guestbreak.ready"] ~= nil end })
        add({ wait = 50 }) -- g.net.intent waits for the zone baseline (~40 s after the controller appears)
        add({ run = function() PTNative_MsgToGuest(L.remotePCs()[1]:GetAddress(), "t.guestbreak.kick", "1") end })
        add({ check = "guest_kicked", timeout = 60, cond = function() poll(); return got["t.guestbreak.kicked"] == "true" end })
        add({ check = "host_target_broken", timeout = 60, cond = function() poll(); T.log("PT|info guestbreak host broken=%s", tostring(gone(target))); return gone(target) end })
        add({ wait = 5 })
        add({ check = "no_duplicate_after", timeout = 5, cond = function() poll(); return gone(target) end })
        add({ run = function() PTNative_MsgToGuest(L.remotePCs()[1]:GetAddress(), "t.guestbreak.end", "1") end })
        add({ wait = 3 })
        return steps
    end
    local target, cls, mesh, p, kickAt, readyAt, finished, kicked = nil, nil, nil, nil, nil, nil, false, false
    local tpAt
    local function send(k, d) PTNative_MsgToHost(T.localPC():GetAddress(), "t.guestbreak." .. k, d or "1") end
    LoopInGameThreadWithDelay(1000, function() pcall(function()
        if T.netMode() ~= "client" then return end
        local me = T.myPawn()
        while true do
            local kind, data = PTNative_MsgPoll("t.")
            if not kind then break end
            if kind == "t.tp" then
                local x, y, z = data:match("^(%-?[%d%.]+)\t(%-?[%d%.]+)\t(%-?[%d%.]+)$")
                if x then tpAt = { X = tonumber(x), Y = tonumber(y), Z = tonumber(z) } end
            elseif kind == "t.guestbreak.target" then
                local c, m, x, y, z = parse(data)
                if c then cls, mesh, p = c, m, { X = tonumber(x), Y = tonumber(y), Z = tonumber(z) } end
            elseif kind == "t.guestbreak.kick" then
                kickAt = os.clock()
            elseif kind == "t.guestbreak.end" then
                finished = true
            end
        end
        if tpAt and me and me:IsValid() then
            local l = me:K2_GetActorLocation()
            if (l.X - tpAt.X) ^ 2 + (l.Y - tpAt.Y) ^ 2 + (l.Z - tpAt.Z) ^ 2 > 300 ^ 2 then
                pcall(function() me:K2_SetActorLocation(tpAt, false, {}, true) end)
            end
        end
        if cls and not target then
            for _, v in ipairs(FindAllOf(cls) or {}) do
                if same(v, mesh, p) then target = v; break end
            end
            if target then
                readyAt = os.clock()
                T.log("PT|info guestbreak copy found %s", T.name(target))
                send("ready")
            end
        end
        if target and kickAt and not kicked then
            kicked = true
            local ok, err = pcall(function()
                if target.IsBroken then error("already broken") end
                target:ComplexBreak({ X = 0, Y = 0, Z = 0 }, target.BaseMesh)
            end)
            T.log("PT|info guestbreak kicked ok=%s %s", tostring(ok), ok and "" or tostring(err))
            send("kicked", tostring(ok))
        end
    end) end)
    return {
        T.onMap("RB_MainMenu", 90),
        { check = "client_in_zone", timeout = 400, cond = function() return T.netMode() == "client" and T.map() == mapName and T.myPawn() ~= nil end },
        { check = "client_done", timeout = 600, cond = function() return finished end },
    }
end
