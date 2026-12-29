-- pickupsync: world pickups that used to duplicate or stay missing on the guest (0.9.7.2 follow-up).
--   guest_sees_cluster              a host-spawned grab cluster (BP_Spawn_Resource_Grab_Multi_CoalCluster_Large) is mirrored to the guest
--   host_cluster_follows_guest      guest PickUpItem reduces the host's NumLeftToGrab (mutation noclustersync fails)
--   guest_cluster_follows_host      host PickUpItem reduces the guest's NumLeftToGrab (mutation noclustersync fails)
--   guest_sees_audiolog             a host-spawned BP_Spawn_Resource_Grab_AudioLog is mirrored to the guest
--   host_audiolog_follows_guest     guest grabbing its audio-log copy marks the host's copy taken/open (mutation noaudiologsync fails)
--   guest_lockbox_follows_host      destroying the host's reactive lockbox World Actor removes the guest's copy (mutation nolockboxsync fails)
--   host_lockbox_follows_guest      destroying the guest's reactive lockbox World Actor removes the host's copy (mutation nolockboxsync fails)
--   guest_bits_follows_host         host grabbing BP_Resource_Narrative_Q01_RadioBitsGrabbable marks the guest's copy grabbed (mutation nograbsync fails)
-- Run: tools/run-test.ps1 -Scenario pickupsync -Fixture gateway -Headless [-Root .. -Port ..]
return function(T)
    local L = require("scenarios.sessionlib")(T)
    local CLUSTER = "/Game/Gameplay/Resources/BurnedStump/BP_Spawn_Resource_Grab_Multi_CoalCluster_Large.BP_Spawn_Resource_Grab_Multi_CoalCluster_Large_C"
    local AUDIOLOG = "/Game/Gameplay/Inventory/Items/Narrative/Collectible/BP_Spawn_Resource_Grab_AudioLog.BP_Spawn_Resource_Grab_AudioLog_C"
    local LOCKBOX = "/Game/Gameplay/Resources/ReactiveLockbox/BP_Spawn_Resource_ReactiveLockbox_Acid.BP_Spawn_Resource_ReactiveLockbox_Acid_C"
    local BITS_CLS = "BP_Resource_Narrative_Q01_RadioBitsGrabbable_C"

    local function alive(o) return o ~= nil and o:IsValid() and not o:HasAnyInternalFlags(EInternalObjectFlags.PendingKill) end
    local function d3(a, b) return math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2) end
    local function spawn(path, p)
        if not StaticFindObject(path):IsValid() then pcall(LoadAsset, path) end
        local cls = StaticFindObject(path)
        local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
        local xf = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = p, Scale3D = { X = 1, Y = 1, Z = 1 } }
        local a = gs:BeginDeferredActorSpawnFromClass(T.myPawn(), cls, xf, 1, nil)
        return gs:FinishSpawningActor(a, xf)
    end
    local function near(cn, p, r)
        for _, o in ipairs(FindAllOf(cn) or {}) do
            if alive(o) and not o:GetFullName():find("/Engine/Transient", 1, true) and d3(o:K2_GetActorLocation(), p) < r then return o end
        end
    end
    local function lbActor(a)
        local ok, w = pcall(function() return a["World Actor"] end)
        return ok and alive(w) and w or nil
    end
    local got = {}
    local function poll()
        while true do
            local k, d = PTNative_MsgPoll("t.pick.")
            if not k then return end
            got[k] = d
        end
    end
    local function pt(s) local x, y, z = s:match("^([^,]+),([^,]+),([^,]+)$"); return { X = tonumber(x), Y = tonumber(y), Z = tonumber(z) } end
    local function str(p) return string.format("%.1f,%.1f,%.1f", p.X, p.Y, p.Z) end

    if T.ROLE == "host" then
        local steps = {}
        local function add(s) steps[#steps + 1] = s end
        local function toGuest(k, v) PTNative_MsgToGuest(L.remotePCs()[1]:GetAddress(), "t.pick." .. k, v or "1") end
        local cl, al, lb1, lb2, bits, clStart
        for _, s in ipairs(T.loadFixture(os.getenv("PT_FIXTURE") or "gateway")) do add(s) end
        add({ check = "host_listen_zone", timeout = 60, cond = function() return T.netMode() == "listen" and T.listening() end })
        add({ check = "host_guest_in_zone", timeout = 240, cond = function() return L.guestChar() ~= nil end })
        add({ check = "guest_ready", timeout = 300, cond = function() poll(); return got["t.pick.ready"] ~= nil end })
        add({ run = function()
            local l = T.myPawn():K2_GetActorLocation()
            cl = spawn(CLUSTER, { X = l.X + 200, Y = l.Y + 400, Z = l.Z + 20 })
            al = spawn(AUDIOLOG, { X = l.X - 200, Y = l.Y + 400, Z = l.Z + 20 })
            lb1 = spawn(LOCKBOX, { X = l.X + 400, Y = l.Y + 400, Z = l.Z + 20 })
            lb2 = spawn(LOCKBOX, { X = l.X - 400, Y = l.Y + 400, Z = l.Z + 20 })
            clStart = cl.NumLeftToGrab
            for _, o in ipairs(FindAllOf(BITS_CLS) or {}) do
                if alive(o) and not o:GetFullName():find("/Engine/Transient", 1, true) and not o.SuccessfullyGrabbed then bits = o; break end
            end
            toGuest("spawned", table.concat({
                str(cl:K2_GetActorLocation()), str(al:K2_GetActorLocation()),
                str(lb1:K2_GetActorLocation()), str(lb2:K2_GetActorLocation()),
                bits and bits:GetFName():ToString() or "-",
            }, ";"))
            T.log("PT|info pickupsync spawned cluster=%s(n=%s) audiolog=%s lb1=%s lb2=%s bits=%s",
                tostring(cl ~= nil), tostring(clStart), tostring(al ~= nil), tostring(lb1 ~= nil), tostring(lb2 ~= nil), tostring(bits ~= nil))
        end })
        add({ check = "guest_sees_cluster", timeout = 120, cond = function() poll(); return got["t.pick.clseen"] ~= nil end })
        add({ check = "guest_sees_audiolog", timeout = 120, cond = function() poll(); return got["t.pick.alseen"] ~= nil end })
        add({ check = "host_lockboxes_ready", timeout = 30, cond = function() return lbActor(lb1) ~= nil and lbActor(lb2) ~= nil end })
        add({ check = "guest_lockboxes_ready", timeout = 120, cond = function() poll(); return got["t.pick.lbready"] ~= nil end })
        add({ run = function() toGuest("go_guest", "1") end })
        add({ check = "host_cluster_follows_guest", timeout = 30, cond = function() poll(); return alive(cl) and cl.NumLeftToGrab < clStart end })
        add({ check = "host_audiolog_follows_guest", timeout = 30, cond = function() poll(); return alive(al) and (al.SuccessfullyGrabbed == true or al.open == true) end })
        add({ check = "host_lockbox_follows_guest", timeout = 30, cond = function() poll(); return lbActor(lb2) == nil end })
        add({ run = function()
            cl:PickUpItem(false, {})
            local w = lbActor(lb1)
            if w then w:K2_DestroyActor() end
            if bits and alive(bits) then bits:ShortGrabComplete({}) end
            toGuest("host_took", tostring(cl.NumLeftToGrab))
        end })
        add({ check = "guest_cluster_follows_host", timeout = 30, cond = function() poll(); return got["t.pick.clhost"] ~= nil end })
        add({ check = "guest_lockbox_follows_host", timeout = 30, cond = function() poll(); return got["t.pick.lbhost"] ~= nil end })
        add({ check = "guest_bits_follows_host", timeout = 30, cond = function() poll(); return (not bits) or got["t.pick.bitshost"] ~= nil end })
        add({ wait = 2 })
        return steps
    end

    local cp, ap, lp1, lp2, bitsName
    local cl, al, lb1, lb2
    local function toHost(k, v) PTNative_MsgToHost(T.localPC():GetAddress(), "t.pick." .. k, v or "1") end
    return {
        T.onMap("RB_MainMenu", 90),
        { check = "client_in_zone", timeout = 400, cond = function() return T.netMode() == "client" and T.cls(T.myPawn()) == T.CHAR end },
        { wait = 25 },
        { run = function() toHost("ready", "1") end },
        { check = "got_spawned", timeout = 60, cond = function()
            poll()
            if not got["t.pick.spawned"] then return false end
            local a, b, c, d, e = got["t.pick.spawned"]:match("^([^;]+);([^;]+);([^;]+);([^;]+);([^;]+)$")
            if a then cp, ap, lp1, lp2, bitsName = pt(a), pt(b), pt(c), pt(d), e; return true end
        end },
        { check = "guest_sees_cluster", timeout = 120, cond = function()
            cl = near("BP_Spawn_Resource_Grab_Multi_CoalCluster_Large_C", cp, 120)
            if cl then toHost("clseen", "1"); return true end
        end },
        { check = "guest_sees_audiolog", timeout = 120, cond = function()
            al = near("BP_Spawn_Resource_Grab_AudioLog_C", ap, 120)
            if al then toHost("alseen", "1"); return true end
        end },
        { check = "guest_lockboxes_ready", timeout = 120, cond = function()
            lb1 = lb1 or near("BP_Spawn_Resource_ReactiveLockbox_Acid_C", lp1, 150)
            lb2 = lb2 or near("BP_Spawn_Resource_ReactiveLockbox_Acid_C", lp2, 150)
            if lb1 and lb2 and lbActor(lb1) and lbActor(lb2) then toHost("lbready", "1"); return true end
        end },
        { check = "guest_runs_picks", timeout = 60, cond = function()
            poll()
            if not got["t.pick.go_guest"] then return false end
            cl:PickUpItem(false, {})
            al:ShortGrabComplete({})
            local w = lbActor(lb2)
            if w then w:K2_DestroyActor() end
            return true
        end },
        { check = "guest_host_picks_mirrored", timeout = 60, cond = function()
            poll()
            local wantCl = tonumber(got["t.pick.host_took"])
            if not wantCl then return false end
            if cl.NumLeftToGrab <= wantCl then toHost("clhost", "1") end
            if lbActor(lb1) == nil then toHost("lbhost", "1") end
            local bitsOk = bitsName == "-"
            if not bitsOk then
                for _, o in ipairs(FindAllOf(BITS_CLS) or {}) do
                    if alive(o) and o:GetFName():ToString() == bitsName and o.SuccessfullyGrabbed == true then bitsOk = true; break end
                end
            end
            if bitsOk then toHost("bitshost", "1") end
            return cl.NumLeftToGrab <= wantCl and lbActor(lb1) == nil and bitsOk
        end },
        { wait = 3 },
    }
end
