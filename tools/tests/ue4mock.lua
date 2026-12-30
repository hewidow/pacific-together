-- Reusable in-process multi-peer (Host + N Guests) UE4/UE4SS mock runtime for zero-game Lua closed-loop tests.
-- Loads unmodified shipping scripts from mod/PacificTogether/Scripts/ (including real net.lua, foliage.lua, loot.lua,
-- visual.lua, guestact.lua, replica.lua, itemmotion.lua) with deterministic virtual time, Pre-Hook dispatch, and
-- Blueprint-faithful mock actors derived from the game's cooked UE 4.27 Blueprints.
local M = {}

local FLAGS = { PendingKill = 1, AsyncLoading = 2, Unreachable = 4 }
local RF_WasLoaded = 0x00080000

local function copyVec(v)
    if not v then return { X = 0, Y = 0, Z = 0 } end
    return { X = v.X or 0, Y = v.Y or 0, Z = v.Z or 0 }
end
local function copyRot(r)
    if not r then return { Pitch = 0, Yaw = 0, Roll = 0 } end
    return { Pitch = r.Pitch or 0, Yaw = r.Yaw or 0, Roll = r.Roll or 0 }
end

local FNameMT = {
    __eq = function(a, b) return type(a) == "table" and type(b) == "table" and a._s == b._s end,
    __tostring = function(self) return self._s end,
}
local function makeFName(s)
    return setmetatable({
        _s = tostring(s or "None"),
        ToString = function(self) return self._s end,
    }, FNameMT)
end

local function makeInvalidObject()
    return {
        _invalid = true,
        IsValid = function() return false end,
        HasAnyInternalFlags = function() return true end,
        HasAnyFlags = function() return false end,
        GetAddress = function() return 0 end,
        GetFName = function() return makeFName("None") end,
        GetFullName = function() return "None" end,
        IsA = function() return false end,
    }
end

local function buildClassRegistry(nextAddr)
    local byName, byPath = {}, {}
    local function def(name, path, superName)
        local addr = nextAddr()
        local c = {
            _isClass = true,
            _addr = addr,
            name = name,
            path = path,
            super = superName and byName[superName] or nil,
        }
        function c:IsValid() return true end
        function c:HasAnyInternalFlags() return false end
        function c:GetAddress() return self._addr end
        function c:GetFName() return makeFName(self.name) end
        function c:GetFullName() return "BlueprintGeneratedClass " .. self.path end
        function c:GetSuperStruct() return self.super or makeInvalidObject() end
        function c:IsChildOf(other)
            if not other then return false end
            local target = type(other) == "string" and other or other.name
            local cur = self
            while cur do
                if cur.name == target or cur.path == target then return true end
                cur = cur.super
            end
            return false
        end
        byName[name] = c
        byPath[path] = c
        return c
    end

    def("Object", "/Script/CoreUObject.Object", nil)
    def("Actor", "/Script/Engine.Actor", "Object")
    def("PlayerController", "/Script/Engine.PlayerController", "Actor")
    def("BaseCharacter", "/Script/PenDriverPro.BaseCharacter", "Actor")
    def("PDP_MainCharacter_C", "/Game/Gameplay/Player/PDP_MainCharacter.PDP_MainCharacter_C", "BaseCharacter")
    def("StaticMeshActor", "/Script/Engine.StaticMeshActor", "Actor")
    def("PrimitiveComponent", "/Script/Engine.PrimitiveComponent", "Object")
    def("StaticMeshComponent", "/Script/Engine.StaticMeshComponent", "PrimitiveComponent")
    def("InstancedStaticMeshComponent", "/Script/Engine.InstancedStaticMeshComponent", "StaticMeshComponent")
    def("FoliageInstancedStaticMeshComponent", "/Script/Foliage.FoliageInstancedStaticMeshComponent", "InstancedStaticMeshComponent")
    def("HighlightComponent", "/Script/PenDriverPro.HighlightComponent", "PrimitiveComponent")
    def("SpotLightComponent", "/Script/Engine.SpotLightComponent", "PrimitiveComponent")
    def("AkComponent", "/Script/AkAudio.AkComponent", "Object")
    def("StaticMesh", "/Script/Engine.StaticMesh", "Object")
    def("ItemArchetype", "/Script/PenDriverInventory.ItemArchetype", "Object")
    def("ItemInstance", "/Script/PenDriverInventory.ItemInstance", "Object")
    def("LogBookData", "/Script/PenDriverPro.LogBookData", "Object")

    -- Managers
    def("BP_FoliageManager_C", "/Game/Systems/Managers/BP_FoliageManager.BP_FoliageManager_C", "Actor")
    def("BP_ProgressionManager_C", "/Game/Systems/Managers/BP_ProgressionManager.BP_ProgressionManager_C", "Actor")
    def("BP_InventoryManager_C", "/Game/Systems/Managers/BP_InventoryManager.BP_InventoryManager_C", "Actor")
    def("BP_CarManager_C", "/Game/Systems/Managers/BP_CarManager.BP_CarManager_C", "Actor")

    -- Destructibles / Foliage
    def("BP_Crash_Base_C", "/Game/Gameplay/Destruction/Base/BP_Crash_Base.BP_Crash_Base_C", "Actor")
    def("BP_Crash_Simple_Base_C", "/Game/Gameplay/Destruction/Base/BP_Crash_Simple_Base.BP_Crash_Simple_Base_C", "BP_Crash_Base_C")
    def("BP_Crash_Complex_Base_C", "/Game/Gameplay/Destruction/Base/BP_Crash_Complex_Base.BP_Crash_Complex_Base_C", "BP_Crash_Base_C")
    def("BP_Crash_Complex_Foliage_Base_C", "/Game/Gameplay/Destruction/Base/BP_Crash_Complex_Foliage_Base.BP_Crash_Complex_Foliage_Base_C", "BP_Crash_Complex_Base_C")
    def("BP_Destruct_ChainFence_Large_01_C", "/Game/Gameplay/Destruction/Complex/BP_Destruct_ChainFence_Large_01.BP_Destruct_ChainFence_Large_01_C", "BP_Crash_Complex_Base_C")
    def("BP_Destruct_Road_Sign_Stop_01_C", "/Game/Gameplay/Destruction/Simple/BP_Destruct_Road_Sign_Stop_01.BP_Destruct_Road_Sign_Stop_01_C", "BP_Crash_Simple_Base_C")

    -- ResourceBase (loot kind R): PlasmaGenerator & ReactiveLockbox
    def("BP_Spawn_ResourceBase_C", "/Game/Gameplay/Resources/BP_Spawn_ResourceBase.BP_Spawn_ResourceBase_C", "Actor")
    def("BP_Spawn_Resource_Plasma_PlasmaGenerator_C", "/Game/Gameplay/Resources/PlasmaGenerator/BP_Spawn_Resource_Plasma_PlasmaGenerator.BP_Spawn_Resource_Plasma_PlasmaGenerator_C", "BP_Spawn_ResourceBase_C")
    def("BP_Spawn_Resource_ReactiveLockbox_Base_C", "/Game/Gameplay/Resources/ReactiveLockbox/BP_Spawn_Resource_ReactiveLockbox_Base.BP_Spawn_Resource_ReactiveLockbox_Base_C", "BP_Spawn_ResourceBase_C")
    def("BP_Spawn_Resource_ReactiveLockbox_Acid_C", "/Game/Gameplay/Resources/ReactiveLockbox/BP_Spawn_Resource_ReactiveLockbox_Acid.BP_Spawn_Resource_ReactiveLockbox_Acid_C", "BP_Spawn_Resource_ReactiveLockbox_Base_C")

    -- WorldItem
    def("BP_WorldItem_C", "/Game/Gameplay/Inventory/Items/BP_WorldItem.BP_WorldItem_C", "Actor")
    def("BP_WorldItem_ReactiveLockbox_Base_C", "/Game/Gameplay/Inventory/Items/Resources/ReactiveLockbox/BP_WorldItem_ReactiveLockbox_Base.BP_WorldItem_ReactiveLockbox_Base_C", "BP_WorldItem_C")
    def("BP_WorldItem_Resource_GasPumpHandle_C", "/Game/Gameplay/Resources/GasPump/BP_WorldItem_Resource_GasPumpHandle.BP_WorldItem_Resource_GasPumpHandle_C", "BP_WorldItem_C")

    -- GrabBase: RadioBits, Grab_Multi clusters, AudioLog
    def("BP_Spawn_Resource_GrabBase_C", "/Game/Gameplay/Resources/BP_Spawn_Resource_GrabBase.BP_Spawn_Resource_GrabBase_C", "Actor")
    def("BP_Resource_Narrative_Q01_RadioBitsGrabbable_C", "/Game/Gameplay/Inventory/Items/Narrative/RadioStation/BP_Resource_Narrative_Q01_RadioBitsGrabbable.BP_Resource_Narrative_Q01_RadioBitsGrabbable_C", "BP_Spawn_Resource_GrabBase_C")
    def("BP_Spawn_Resource_Grab_Multi_Base_C", "/Game/Gameplay/Resources/BP_Spawn_Resource_Grab_Multi_Base.BP_Spawn_Resource_Grab_Multi_Base_C", "BP_Spawn_Resource_GrabBase_C")
    def("BP_Spawn_Resource_Grab_Multi_CoalCluster_Large_C", "/Game/Gameplay/Resources/BurnedStump/BP_Spawn_Resource_Grab_Multi_CoalCluster_Large.BP_Spawn_Resource_Grab_Multi_CoalCluster_Large_C", "BP_Spawn_Resource_Grab_Multi_Base_C")
    def("BP_Spawn_Resource_Grab_Multi_MacrophageCluster_GenericBlob_01_C", "/Game/Gameplay/Resources/SalamanderNest/BP_Spawn_Resource_Grab_Multi_MacrophageCluster_GenericBlob_01.BP_Spawn_Resource_Grab_Multi_MacrophageCluster_GenericBlob_01_C", "BP_Spawn_Resource_Grab_Multi_Base_C")
    def("BP_Spawn_Resource_Grab_AudioLog_C", "/Game/Gameplay/Inventory/Items/Narrative/Collectible/BP_Spawn_Resource_Grab_AudioLog.BP_Spawn_Resource_Grab_AudioLog_C", "BP_Spawn_Resource_GrabBase_C")

    return { byName = byName, byPath = byPath, def = def }
end

local function makeAsset(addr, kind, path)
    return {
        _addr = addr,
        _path = path,
        IsValid = function() return true end,
        HasAnyInternalFlags = function() return false end,
        GetAddress = function(self) return self._addr end,
        GetFullName = function(self) return kind .. " " .. self._path end,
        GetFName = function(self) return makeFName(self._path:match("[^./]+$") or self._path) end,
    }
end

-- Create a simulated multiplayer session with 1 host and `opts.guests` (default 1) guests.
-- opts: { root = repoRoot, guests = 1|2, mutate = "noguestbreak"|..., map = "Rural_Forest_Radio_Scylla_02" }
function M.newSession(opts)
    opts = opts or {}
    local root = assert(opts.root, "opts.root required"):gsub("\\", "/")
    local scriptsDir = root .. "/mod/PacificTogether/Scripts/"
    local numGuests = opts.guests or 1
    local mapName = opts.map or "Rural_Forest_Radio_Scylla_02"
    local mutate = opts.mutate or ""

    local sim = {
        time = 10.0,
        mutate = mutate,
        mapName = mapName,
        nextAddrId = 1000,
        peers = {},
        guests = {},
        host = nil,
        errors = {},
        wireLog = {},
    }
    local function nextAddr()
        sim.nextAddrId = sim.nextAddrId + 1
        return sim.nextAddrId
    end

    local classes = buildClassRegistry(nextAddr)
    sim.classes = classes

    local function createPeer(role, id)
        local peer = {
            role = role, -- "host" | "guest"
            id = id,
            mode = role == "host" and "listen" or "client",
            active = true,
            worldGen = 1,
            objects = {},      -- all live UObjects / Actors / Components
            hooks = {},        -- "classPath:method" -> { fn, ... }
            loops = {},        -- { interval, nextAt, fn }
            timers = {},       -- { at, gen, fn }
            preMapHooks = {},
            postMapHooks = {},
            inbox = {},        -- { kind, data, from }
            logs = {},
            toasts = {},
            inventory = {},    -- array of granted item names
            scanned = {},      -- array of scanned archetype paths
            logbook = {},      -- array of added LogBookData paths
            assets = {},       -- path -> mock asset object
            objSeq = 0,
            modules = {},
            netPeerPc = nil,   -- for guests: their PC address on the host; for host: map addr -> guest peer
            guestByPcAddr = {},
        }

        -- World + PersistentLevel
        local world = { _addr = nextAddr(), _name = "/Game/Maps/" .. mapName .. "." .. mapName }
        world.PersistentLevel = {
            OwningWorld = world,
            IsValid = function() return true end,
            HasAnyInternalFlags = function() return false end,
        }
        function world:IsValid() return true end
        function world:HasAnyInternalFlags() return false end
        function world:GetFullName() return "World " .. self._name end
        function world:GetAddress() return self._addr end
        peer.world = world

        function peer:asset(kind, path)
            if not self.assets[path] then
                self.assets[path] = makeAsset(nextAddr(), kind, path)
            end
            return self.assets[path]
        end

        function peer:nextName(prefix)
            self.objSeq = self.objSeq + 1
            return string.format("%s_%d", prefix, self.objSeq)
        end

        function peer:registerObject(o)
            self.objects[#self.objects + 1] = o
            return o
        end

        function peer:invokeHooks(obj, methodName, ...)
            local cls = obj.GetClass and obj:GetClass() or nil
            local args = { ... }
            local refs = {}
            for i = 1, #args do
                local v = args[i]
                refs[i] = { get = function() return v end, set = function(_, nv) v = nv end }
            end
            local selfRef = { get = function() return obj end }
            while cls and cls.IsValid and cls:IsValid() do
                local key = cls.path .. ":" .. methodName
                local list = self.hooks[key]
                if list then
                    for _, fn in ipairs(list) do
                        local ok, err = pcall(fn, selfRef, table.unpack(refs))
                        if not ok then
                            local msg = string.format("[%s] hook %s error: %s", self.id, key, tostring(err))
                            sim.errors[#sim.errors + 1] = msg
                        end
                    end
                end
                cls = cls.super
            end
        end

        function peer:makeBase(className, opts2)
            opts2 = opts2 or {}
            local cls = assert(classes.byName[className] or classes.byPath[className], "unknown class: " .. tostring(className))
            local name = opts2.name or self:nextName(cls.name)
            local addr = nextAddr()
            local o = {
                _peer = self,
                _addr = addr,
                _class = cls,
                _name = name,
                _fullName = opts2.fullName or (cls.name .. " " .. world._name .. ":PersistentLevel." .. name),
                _valid = true,
                _flags = opts2.internalFlags or 0,
                _objFlags = opts2.placed and RF_WasLoaded or 0,
                _loc = copyVec(opts2.loc),
                _rot = copyRot(opts2.rot),
                _scale = copyVec(opts2.scale or { X = 1, Y = 1, Z = 1 }),
                _components = {},
                _attachParent = nil,
                _onDestroyed = {},
                Role = opts2.role or (self.role == "host" and 3 or 1),
            }
            function o:IsValid() return self._valid end
            function o:HasAnyInternalFlags(mask) return (self._flags & mask) ~= 0 end
            function o:HasAnyFlags(mask) return (self._objFlags & mask) ~= 0 end
            function o:GetAddress() return self._addr end
            function o:GetClass() return self._class end
            function o:IsA(target) return self._class:IsChildOf(target) end
            function o:GetFName() return makeFName(self._name) end
            function o:GetFullName() return self._fullName end
            function o:GetWorld() return self._peer.world end
            function o:K2_GetActorLocation() return copyVec(self._loc) end
            function o:K2_GetActorRotation() return copyRot(self._rot) end
            function o:GetActorScale3D() return copyVec(self._scale) end
            function o:SetActorScale3D(s) self._scale = copyVec(s) end
            function o:K2_SetActorLocation(p) self._loc = copyVec(p); return true end
            function o:K2_SetActorLocationAndRotation(p, r) self._loc = copyVec(p); self._rot = copyRot(r); return true end
            function o:GetAttachParentActor() return self._attachParent or makeInvalidObject() end
            function o:K2_AttachToActor(parent) self._attachParent = parent; return true end
            function o:K2_DestroyActor()
                if not self._valid or (self._flags & FLAGS.PendingKill) ~= 0 then return end
                self._flags = self._flags | FLAGS.PendingKill
                self._valid = false
                for _, cb in ipairs(self._onDestroyed) do pcall(cb, self) end
            end
            function o:K2_GetComponentsByClass(targetCls)
                local res = {}
                for _, c in ipairs(self._components) do
                    if c:IsValid() and (not targetCls or c:IsA(targetCls)) then
                        res[#res + 1] = { get = function() return c end }
                    end
                end
                return res
            end
            function o:addComponent(c)
                self._components[#self._components + 1] = c
                return c
            end
            return self:registerObject(o)
        end

        function peer:makePrimitiveComp(className, opts2)
            opts2 = opts2 or {}
            local c = self:makeBase(className, opts2)
            c._visible = opts2.visible ~= false
            c._collision = opts2.collision or 3
            c._active = opts2.active ~= false
            c._tags = {}
            for _, tag in ipairs(opts2.tags or {}) do c._tags[tag] = true end
            c._responses = {}
            c.StaticMesh = opts2.meshPath and self:asset("StaticMesh", opts2.meshPath) or makeInvalidObject()
            function c:IsVisible() return self._visible end
            function c:SetVisibility(v) self._visible = v == true end
            function c:SetCollisionEnabled(v) self._collision = v end
            function c:SetCollisionResponseToChannel(ch, resp) self._responses[ch] = resp end
            function c:SetActive(v) self._active = v == true end
            function c:SetStaticMesh(m) self.StaticMesh = m end
            function c:SetMobility(m) self.Mobility = m end
            function c:SetIntensity(v) self.Intensity = v end
            function c:Stop() self.stopped = true end
            function c:ComponentHasTag(tag) return self._tags[tostring(tag)] == true end
            function c:K2_DestroyComponent()
                self._flags = self._flags | FLAGS.PendingKill
                self._valid = false
                self._visible = false
            end
            function c:IsSimulatingPhysics() return false end
            function c:SetSimulatePhysics() end
            function c:GetComponentVelocity() return { X = 0, Y = 0, Z = 0 } end
            return c
        end

        -- Managers present on every peer
        local progMgr = peer:makeBase("BP_ProgressionManager_C", { name = "BP_ProgressionManager_0" })
        progMgr.LogBook = {
            Entries = {},
            IsValid = function() return true end,
            HasAnyInternalFlags = function() return false end,
            AddEntry = function(self, dataObj)
                if not dataObj or not dataObj:IsValid() then return end
                local p = dataObj:GetFullName():gsub("^%S+ ", "")
                for _, existing in ipairs(peer.logbook) do if existing == p then return end end
                peer.logbook[#peer.logbook + 1] = p
                self.Entries[#self.Entries + 1] = { DataObject = dataObj }
            end,
        }
        function progMgr:ScanObject(arch)
            if arch and arch:IsValid() then
                peer.scanned[#peer.scanned + 1] = arch:GetFullName():gsub("^%S+ ", "")
            end
            return true
        end
        peer.progMgr = progMgr

        local foliageMgr = peer:makeBase("BP_FoliageManager_C", { name = "BP_FoliageManager_0" })
        function foliageMgr:ConvertInstanceToSwappable(data)
            local c = data.OwningComponent_14_6824D4974A5EB8C238B737B8507E9571
            local idx = data.InstanceIndex_2_4C12DC584DB750C0F6F37E9B65AB16C4
            local xf = data.InstanceTransform_11_06A4F5C7447701E17A7210BD5DE540B7
            local sm = data.StaticMesh_8_8CBDF16941839081660D19B1C70D18EF
            if not (c and c:IsValid() and c._instances[idx]) then return false end
            c._instances[idx] = nil
            local mp = sm:GetFullName():match("^%S+ (.+)$")
            peer:spawnCrash("BP_Crash_Complex_Foliage_Base_C", {
                loc = xf.Translation,
                meshPath = mp,
                swappedFromInstance = true,
            })
            return true
        end
        peer.foliageMgr = foliageMgr

        peer.carMgr = peer:makeBase("BP_CarManager_C", { name = "BP_CarManager_0" })
        peer.invMgr = peer:makeBase("BP_InventoryManager_C", { name = "BP_InventoryManager_0" })
        peer.invMgr.Inventories_Garage = { ForEach = function() end }

        -- Local pawn & controller
        peer.pawn = peer:makeBase("PDP_MainCharacter_C", { name = "PDP_MainCharacter_" .. id, loc = { X = 0, Y = 0, Z = 0 } })
        peer.localPC = peer:makeBase("PlayerController", { name = "PlayerController_" .. id })
        peer.localPC._isLocal = true
        peer.localPC.Pawn = peer.pawn
        peer.localPC.PlayerState = { PlayerId = role == "host" and 1 or (10 + #sim.guests), IsValid = function() return true end }
        peer.localPC.bShowMouseCursor = false
        function peer.localPC:IsLocalController() return self._isLocal end

        -- ---- Blueprint-faithful Actor Factories ----

        -- Destructible / Foliage crash actor
        function peer:spawnCrash(className, o2)
            o2 = o2 or {}
            local a = self:makeBase(className, o2)
            local meshPath = o2.meshPath or "/Game/Env/Props/SM_ChainFence_01.SM_ChainFence_01"
            a.BaseMesh = a:addComponent(self:makePrimitiveComp("StaticMeshComponent", { meshPath = meshPath }))
            a.IsBroken = o2.broken == true
            a.breakCalls = 0
            a.InstanceSwappableData = {
                Initialized_13_A81C055B4B2DB6E0D27C5292D399C857 = o2.swappedFromInstance == true,
                StaticMesh_8_8CBDF16941839081660D19B1C70D18EF = o2.swappedFromInstance and a.BaseMesh.StaticMesh or makeInvalidObject(),
                InstanceTransform_11_06A4F5C7447701E17A7210BD5DE540B7 = { Translation = copyVec(o2.loc) },
            }
            function a:PostBreakLogic()
                self._peer:invokeHooks(self, "PostBreakLogic")
            end
            function a:ComplexBreak()
                self.breakCalls = self.breakCalls + 1
                self.IsBroken = true
                self:PostBreakLogic()
            end
            function a:SimpleBreak()
                self.breakCalls = self.breakCalls + 1
                self.IsBroken = true
                self:PostBreakLogic()
            end
            return a
        end

        -- InstancedStaticMesh / FoliageInstancedStaticMesh
        function peer:spawnISM(className, meshPath, positions)
            local c = self:makePrimitiveComp(className, { meshPath = meshPath })
            c._instances = {}
            for i, p in ipairs(positions or {}) do c._instances[i - 1] = copyVec(p) end
            function c:GetInstancesOverlappingSphere(center, radius)
                local out = {}
                for idx, p in pairs(self._instances) do
                    local d2 = (p.X - center.X) ^ 2 + (p.Y - center.Y) ^ 2 + (p.Z - center.Z) ^ 2
                    if d2 <= radius * radius then out[#out + 1] = { get = function() return idx end } end
                end
                return out
            end
            function c:GetInstanceTransform(idx, outXf)
                local p = self._instances[idx]
                if not p then return false end
                outXf.Translation = copyVec(p)
                return true
            end
            function c:RemoveInstance(idx)
                if not self._instances[idx] then return false end
                self._instances[idx] = nil
                return true
            end
            return c
        end

        -- Plasma Generator (loot kind R)
        function peer:spawnPlasmaGenerator(o2)
            o2 = o2 or {}
            local a = self:makeBase("BP_Spawn_Resource_Plasma_PlasmaGenerator_C", o2)
            a.Broken = o2.broken == true
            a.BrokenMesh = self:asset("StaticMesh", "/Game/Env/Props/SM_Plasma_Glass_Broken.SM_Plasma_Glass_Broken")
            a.SM_Plasma_Generator_Glass = a:addComponent(self:makePrimitiveComp("StaticMeshComponent", {
                meshPath = "/Game/Env/Props/SM_Plasma_Glass_Whole.SM_Plasma_Glass_Whole",
            }))
            a.SpotLight = a:addComponent(self:makePrimitiveComp("SpotLightComponent"))
            a.SpotLight.Intensity = a.Broken and 0.0 or 500.0
            a.Highlight = a:addComponent(self:makePrimitiveComp("HighlightComponent", { active = not a.Broken }))
            a.harvestCount = 0
            function a:harvest()
                if self.Broken then return end
                self.harvestCount = self.harvestCount + 1
                self.SM_Plasma_Generator_Glass:SetStaticMesh(self.BrokenMesh)
                self.SpotLight:SetIntensity(0.0)
                self.Highlight:SetActive(false, false)
                self.Broken = true
            end
            return a
        end

        -- Broadcast Transmitter (BP_Resource_Narrative_Q01_RadioBitsGrabbable_C)
        function peer:spawnRadioBits(o2)
            o2 = o2 or {}
            local a = self:makeBase("BP_Resource_Narrative_Q01_RadioBitsGrabbable_C", {
                name = o2.name or "BP_Resource_Narrative_Q01_RadioBitsGrabbable_1",
                loc = o2.loc,
                placed = true,
            })
            a.SuccessfullyGrabbed = o2.grabbed == true
            a.inventoryFull = o2.inventoryFull == true
            a.ItemToGrab = self:asset("ItemArchetype", "/Game/Gameplay/Inventory/Items/Narrative/RadioStation/IA_Narrative_Q01_RadioBits.IA_Narrative_Q01_RadioBits")
            a.GrabbableMesh = a:addComponent(self:makePrimitiveComp("StaticMeshComponent", {
                meshPath = "/Game/Gameplay/Inventory/Items/Narrative/RadioStation/SM_RadioBits.SM_RadioBits",
                visible = not a.SuccessfullyGrabbed,
            }))
            a.Highlight = a:addComponent(self:makePrimitiveComp("HighlightComponent", { active = not a.SuccessfullyGrabbed }))
            a.BP_AkComponent_Ambient = a:addComponent(self:makePrimitiveComp("AkComponent"))
            function a:ShortGrabComplete(out)
                self._peer:invokeHooks(self, "ShortGrabComplete", out or {})
                if not self.inventoryFull and not self.SuccessfullyGrabbed then
                    self._peer.inventory[#self._peer.inventory + 1] = "IA_Narrative_Q01_RadioBits"
                    self.GrabbableMesh:K2_DestroyComponent(self)
                    self.Highlight:SetActive(false, false)
                    self.SuccessfullyGrabbed = true
                    if out then out.Success = true end
                elseif out then
                    out.Success = false
                end
                self._peer.progMgr:ScanObject(self.ItemToGrab)
                self.BP_AkComponent_Ambient:Stop()
            end
            a["Long Grab Complete"] = function(self)
                self._peer:invokeHooks(self, "Long Grab Complete")
                if not self.inventoryFull and not self.SuccessfullyGrabbed then
                    self._peer.inventory[#self._peer.inventory + 1] = "IA_Narrative_Q01_RadioBits"
                    self.GrabbableMesh:K2_DestroyComponent(self)
                    self.Highlight:SetActive(false, false)
                    self.SuccessfullyGrabbed = true
                end
                self._peer.progMgr:ScanObject(self.ItemToGrab)
                self.BP_AkComponent_Ambient:Stop()
            end
            return a
        end

        -- Grab Cluster (BP_Spawn_Resource_Grab_Multi_*)
        function peer:spawnGrabCluster(className, o2)
            o2 = o2 or {}
            local clsName = className or "BP_Spawn_Resource_Grab_Multi_CoalCluster_Large_C"
            local count = o2.count or 3
            local a = self:makeBase(clsName, o2)
            a.NumLeftToGrab = count
            a.SuccessfullyGrabbed = count <= 0
            a.Highlight = a:addComponent(self:makePrimitiveComp("HighlightComponent", { active = count > 0 }))
            a.baseMesh = a:addComponent(self:makePrimitiveComp("StaticMeshComponent", {
                meshPath = "/Game/Env/Props/SM_ClusterBase.SM_ClusterBase",
                tags = { "NeverHideMesh" },
            }))
            a.clusterMeshes = {}
            for i = 1, count do
                a.clusterMeshes[i] = a:addComponent(self:makePrimitiveComp("StaticMeshComponent", {
                    meshPath = "/Game/Env/Props/SM_ClusterItem.SM_ClusterItem",
                }))
            end
            a.hiddenCalls = 0
            a.inventoryFull = o2.inventoryFull == true
            function a:HideNextClusterMesh(out)
                self.hiddenCalls = self.hiddenCalls + 1
                for _, m in ipairs(self.clusterMeshes) do
                    if m:IsValid() and m:IsVisible() then
                        m:SetVisibility(false, false)
                        if out then out.MeshHidden = m end
                        return
                    end
                end
            end
            local function finishDeplete(self)
                if self.NumLeftToGrab <= 0 then
                    for _, m in ipairs(self.clusterMeshes) do m:SetVisibility(false, false); m:SetCollisionEnabled(0) end
                    self.Highlight:SetActive(false, false)
                    self.SuccessfullyGrabbed = true
                end
            end
            function a:PickUpItem(toHand, out)
                self._peer:invokeHooks(self, "PickUpItem", toHand, out or {})
                if self.inventoryFull or self.NumLeftToGrab <= 0 then
                    if out then out.Success = false end
                    return
                end
                self._peer.inventory[#self._peer.inventory + 1] = "ClusterItem"
                self.NumLeftToGrab = self.NumLeftToGrab - 1
                self:HideNextClusterMesh({})
                finishDeplete(self)
                if out then out.Success = true end
            end
            function a:SpawnVacuumItem(suckDir, strength)
                self._peer:invokeHooks(self, "SpawnVacuumItem", suckDir, strength)
                if self.NumLeftToGrab <= 0 then return end
                self.NumLeftToGrab = self.NumLeftToGrab - 1
                self:HideNextClusterMesh({})
                finishDeplete(self)
            end
            return a
        end

        -- Collectible AudioLog Box (BP_Spawn_Resource_Grab_AudioLog_C)
        function peer:spawnAudioLog(o2)
            o2 = o2 or {}
            local a = self:makeBase("BP_Spawn_Resource_Grab_AudioLog_C", o2)
            a.open = o2.open == true
            a.SuccessfullyGrabbed = o2.grabbed == true
            a.openLoadCalls = 0
            a.GrabbableMesh = a:addComponent(self:makePrimitiveComp("StaticMeshComponent", {
                meshPath = "/Game/Env/Props/SM_AudioLog.SM_AudioLog",
                visible = not a.SuccessfullyGrabbed,
            }))
            a.Highlight = a:addComponent(self:makePrimitiveComp("HighlightComponent", { active = not a.SuccessfullyGrabbed }))
            a.LogbookData = self:asset("LogBookData", o2.logbookPath or "/Game/Gameplay/Narrative/Logbook/LOG_AudioLog_01.LOG_AudioLog_01")
            function a:DataBlock_OpenLoad()
                self.openLoadCalls = self.openLoadCalls + 1
                self.open = true
            end
            a["BndEvt__Highlight_K2Node_ComponentBoundEvent_0_OnHighlightInteract__DelegateSignature"] = function(self, comp, data)
                self._peer:invokeHooks(self, "BndEvt__Highlight_K2Node_ComponentBoundEvent_0_OnHighlightInteract__DelegateSignature", comp, data)
                self.open = true
                self:ShortGrabComplete({})
            end
            function a:ShortGrabComplete(out)
                self._peer:invokeHooks(self, "ShortGrabComplete", out or {})
                if not self.SuccessfullyGrabbed then
                    self._peer.inventory[#self._peer.inventory + 1] = "AudioLogItem"
                    self.GrabbableMesh:K2_DestroyComponent(self)
                    self.Highlight:SetActive(false, false)
                    self.SuccessfullyGrabbed = true
                    self._peer.progMgr.LogBook:AddEntry(self.LogbookData)
                end
                if out then out.Success = true end
            end
            return a
        end

        -- Reactive Lockbox Spawner (BP_Spawn_Resource_ReactiveLockbox_Acid_C, loot kind R)
        function peer:spawnReactiveLockbox(o2)
            o2 = o2 or {}
            local a = self:makeBase("BP_Spawn_Resource_ReactiveLockbox_Acid_C", o2)
            a.handleRemovalCount = 0
            a.SpotLight = a:addComponent(self:makePrimitiveComp("SpotLightComponent"))
            a.SpotLight.Intensity = 500.0
            a["World Actor"] = makeInvalidObject()
            function a:HandleRemoval()
                self.handleRemovalCount = self.handleRemovalCount + 1
                self.SpotLight:SetVisibility(false, false)
            end
            local function attachWorldActor()
                if not a:IsValid() then return end
                local w = self:makeBase("BP_WorldItem_ReactiveLockbox_Base_C", { loc = a:K2_GetActorLocation() })
                w._attachParent = a
                w.Instance = self:makeBase("ItemInstance")
                w.Instance.Archetype = self:asset("ItemArchetype", "/Game/Gameplay/Inventory/Items/Resources/ReactiveLockbox/IA_Resource_ReactiveLockbox_Acid.IA_Resource_ReactiveLockbox_Acid")
                w._onDestroyed[#w._onDestroyed + 1] = function() a:HandleRemoval(w) end
                a["World Actor"] = w
            end
            if o2.asyncDelayMs and o2.asyncDelayMs > 0 then
                self.timers[#self.timers + 1] = { at = sim.time + o2.asyncDelayMs / 1000, gen = self.worldGen, fn = attachWorldActor }
            elseif o2.noWorldActor ~= true then
                attachWorldActor()
            end
            return a
        end

        -- SpawnActor on world (used by visual.lua) and BeginDeferredActorSpawnFromClass (used by loot.lua)
        local function spawnByClass(cls, loc, rot)
            local cn = cls.name
            if cn == "BP_Spawn_Resource_Plasma_PlasmaGenerator_C" then
                return peer:spawnPlasmaGenerator({ loc = loc, rot = rot, broken = peer.nextSpawnBroken == true })
            elseif cn == "BP_Spawn_Resource_ReactiveLockbox_Acid_C" or cn == "BP_Spawn_Resource_ReactiveLockbox_Base_C" then
                return peer:spawnReactiveLockbox({ loc = loc, rot = rot, asyncDelayMs = peer.nextLockboxAsyncMs })
            elseif cn:find("^BP_Spawn_Resource_Grab_Multi_") then
                return peer:spawnGrabCluster(cn, { loc = loc, rot = rot, count = peer.nextClusterCount or 3 })
            elseif cn == "BP_Spawn_Resource_Grab_AudioLog_C" then
                return peer:spawnAudioLog({ loc = loc, rot = rot })
            elseif cn:find("^BP_Destruct_") or cn:find("^BP_Crash_") then
                return peer:spawnCrash(cn, { loc = loc, rot = rot })
            end
            return peer:makeBase(cn, { loc = loc, rot = rot })
        end
        function world:SpawnActor(cls, loc, rot)
            return spawnByClass(cls, loc, rot)
        end

        local gameplayStatics = {
            GetCurrentLevelName = function() return makeFName(sim.mapName) end,
            BeginDeferredActorSpawnFromClass = function(_, _, cls, xf)
                return spawnByClass(cls, xf and xf.Translation or { X = 0, Y = 0, Z = 0 })
            end,
            FinishSpawningActor = function(_, a) return a end,
        }

        -- ---- Per-peer UE4SS Sandbox Environment ----
        local loaded = {}
        local env

        local function logFn(fmt, ...)
            local msg = string.format(fmt, ...)
            peer.logs[#peer.logs + 1] = msg
            if msg:find("^PT|error ") then
                sim.errors[#sim.errors + 1] = string.format("[%s] %s", peer.id, msg)
            end
        end

        local commonMock = {
            MOD_VERSION = "0.9.7.2",
            PROTOCOL_VERSION = 10,
            log = logFn,
            crumb = function() end,
            netMode = function() return peer.mode end,
            identity = function(o)
                if not (o and o:IsValid()) or o:HasAnyInternalFlags(FLAGS.PendingKill) then return nil end
                return tostring(o:GetAddress()) .. ":" .. tostring(o._name or "")
            end,
            lease = function(o)
                if not (o and o:IsValid()) or o:HasAnyInternalFlags(FLAGS.PendingKill) then return nil end
                return { object = o, key = tostring(o:GetAddress()) .. ":" .. tostring(o._name or ""), world = peer.worldGen }
            end,
            resolve = function(l)
                if not l or l.world ~= peer.worldGen then return nil end
                local o = l.object
                if o and o:IsValid() and not o:HasAnyInternalFlags(FLAGS.PendingKill) then return o end
                return nil
            end,
            defer = function(ms, fn)
                peer.timers[#peer.timers + 1] = { at = sim.time + ms / 1000, gen = peer.worldGen, fn = fn }
            end,
            portalKey = function() return "0,0,0" end,
            findPortal = function() return nil end,
        }

        local safetyMock = {
            active = function() return peer.active end,
            guest = function() return peer.role == "guest" end,
        }

        local ueHelpersMock = {
            GetWorld = function() return peer.world end,
            GetWorldContextObject = function() return peer.world end,
            GetPlayerController = function() return peer.localPC end,
            GetGameplayStatics = function() return gameplayStatics end,
        }

        local overlayMock = {
            settled = function() return true end,
            post = function(txt, kind, key) peer.toasts[#peer.toasts + 1] = { text = txt, kind = kind, key = key } end,
            nameOf = function(pc) return pc and pc:GetFName():ToString() or "Partner" end,
            other = function() return "Partner" end,
        }

        local sessionMock = {
            guestInfo = function(pc)
                if peer.role == "host" and peer.guestByPcAddr[pc:GetAddress()] then
                    return { caps = "mv", version = "0.9.7.2" }
                end
                return nil
            end,
        }

        local carMock = {
            theCar = function() return nil end,
            carManager = function() return peer.carMgr end,
            equipped = function() return nil end,
            healHold = {},
        }

        local idsMock = {
            alive = function(o) return o ~= nil and o:IsValid() and not o:HasAnyInternalFlags(FLAGS.PendingKill) end,
            settled = function(o) return o ~= nil and o:IsValid() and not o:HasAnyInternalFlags(FLAGS.PendingKill | FLAGS.AsyncLoading | FLAGS.Unreachable) end,
            path = function(o) return o:GetFullName():gsub("^%S+ ", "") end,
            path2 = function(o) return o:GetFullName():gsub("^%S+ ", "") end,
            asset = function(p) return classes.byPath[p] or peer:asset("Object", p) end,
            archetype = function(p) return peer:asset("ItemArchetype", p) end,
            system = function() return nil end,
            bfl = function() return nil end,
            layout = function() return "@;" end,
            encode = function() return "" end,
            decode = function() return {} end,
            count = function() return {} end,
            numItems = function() return 0 end,
            spec = function(inst) return inst and inst.Archetype and inst.Archetype:GetFullName():gsub("^%S+ ", "") or "" end,
            setProps = function() end,
            applyLayout = function() end,
            apply = function() end,
        }

        loaded["common"] = commonMock
        loaded["safety"] = safetyMock
        loaded["UEHelpers"] = ueHelpersMock
        loaded["overlay"] = overlayMock
        loaded["session"] = sessionMock
        loaded["car"] = carMock
        loaded["ids"] = idsMock

        local function customRequire(name)
            if loaded[name] ~= nil then return loaded[name] end
            local fp = scriptsDir .. name .. ".lua"
            local chunk, err = loadfile(fp, "t", env)
            if not chunk then error("ue4mock require(" .. tostring(name) .. ") failed: " .. tostring(err)) end
            local res = chunk()
            loaded[name] = res ~= nil and res or true
            return loaded[name]
        end

        local function findAllOf(className)
            local out = {}
            for _, o in ipairs(peer.objects) do
                if o:IsValid() and not o:HasAnyInternalFlags(FLAGS.PendingKill) and o._class and o._class:IsChildOf(className) then
                    out[#out + 1] = o
                end
            end
            return out
        end

        local function findFirstOf(className)
            for _, o in ipairs(peer.objects) do
                if o:IsValid() and not o:HasAnyInternalFlags(FLAGS.PendingKill) and o._class and o._class:IsChildOf(className) then
                    return o
                end
            end
            return makeInvalidObject()
        end

        local function staticFindObject(p)
            if classes.byPath[p] then return classes.byPath[p] end
            if classes.byName[p] then return classes.byName[p] end
            if p == "/Script/Engine.Default__KismetMathLibrary" then return { RLerp = function(_, a, b) return b end, IsValid = function() return true end } end
            if p:find("^/Game/") then return peer:asset("Object", p) end
            return makeInvalidObject()
        end

        local function msgToHost(_, kind, data)
            if peer.role ~= "guest" or not sim.host then return false end
            sim.wireLog[#sim.wireLog + 1] = { from = peer.id, to = "host", kind = kind, data = data }
            sim.host.inbox[#sim.host.inbox + 1] = { kind = kind, data = data, from = peer.hostPcAddr }
            return true
        end

        local function msgToGuest(pcAddr, kind, data)
            if peer.role ~= "host" then return false end
            local g = peer.guestByPcAddr[pcAddr]
            if not g then return false end
            sim.wireLog[#sim.wireLog + 1] = { from = "host", to = g.id, kind = kind, data = data }
            g.inbox[#g.inbox + 1] = { kind = kind, data = data, from = g.localPC:GetAddress() }
            return true
        end

        local function msgPoll(prefix)
            for i = 1, #peer.inbox do
                local m = peer.inbox[i]
                if m.kind:sub(1, #prefix) == prefix then
                    table.remove(peer.inbox, i)
                    return m.kind, m.data, m.from
                end
            end
            return nil
        end

        local osProxy = setmetatable({
            clock = function() return sim.time end,
            time = function() return math.floor(sim.time) end,
            getenv = function(k)
                if k == "PT_MUTATE" then return peer.mutate ~= nil and peer.mutate or sim.mutate end
                if k == "PT_VISUAL_ZONE" then return "1" end
                return nil
            end,
        }, { __index = os })

        env = setmetatable({
            os = osProxy,
            require = customRequire,
            package = { loaded = loaded },
            print = function() end,
            EInternalObjectFlags = FLAGS,
            FName = makeFName,
            CreateInvalidObject = makeInvalidObject,
            StaticFindObject = staticFindObject,
            LoadAsset = staticFindObject,
            FindAllOf = findAllOf,
            FindFirstOf = findFirstOf,
            RegisterHook = function(path, fn)
                peer.hooks[path] = peer.hooks[path] or {}
                peer.hooks[path][#peer.hooks[path] + 1] = fn
            end,
            LoopInGameThreadWithDelay = function(ms, fn)
                peer.loops[#peer.loops + 1] = { interval = ms / 1000, nextAt = sim.time + ms / 1000, fn = fn }
            end,
            ExecuteInGameThreadWithDelay = function(ms, fn)
                peer.timers[#peer.timers + 1] = { at = sim.time + ms / 1000, gen = peer.worldGen, fn = fn }
            end,
            RegisterLoadMapPreHook = function(fn) peer.preMapHooks[#peer.preMapHooks + 1] = fn end,
            RegisterLoadMapPostHook = function(fn) peer.postMapHooks[#peer.postMapHooks + 1] = fn end,
            PTNative_MsgReset = function() peer.inbox = {} end,
            PTNative_MsgToHost = msgToHost,
            PTNative_MsgToGuest = msgToGuest,
            PTNative_MsgMotionToGuest = msgToGuest,
            PTNative_MsgPoll = msgPoll,
        }, { __index = _G })

        peer.env = env
        peer.loaded = loaded
        peer.require = customRequire
        peer.findAllOf = findAllOf
        peer.findFirstOf = findFirstOf
        return peer
    end

    -- Build host and guests
    sim.host = createPeer("host", "host")
    sim.peers[#sim.peers + 1] = sim.host

    function sim:addGuest(guestOpts)
        guestOpts = guestOpts or {}
        local idx = #self.guests + 1
        local g = createPeer("guest", "guest" .. idx)
        if guestOpts.loc then g.pawn:K2_SetActorLocation(guestOpts.loc) end

        -- Create the host-side remote PlayerController + Pawn representing this guest
        local rpc = self.host:makeBase("PlayerController", { name = "RemotePC_" .. g.id })
        rpc._isLocal = false
        local rpawn = self.host:makeBase("PDP_MainCharacter_C", { name = "RemotePawn_" .. g.id, loc = guestOpts.loc or { X = 0, Y = 0, Z = 0 } })
        rpc.Pawn = rpawn
        rpc.PlayerState = { PlayerId = 10 + idx, IsValid = function() return true end }
        function rpc:IsLocalController() return false end

        g.hostPC = rpc
        g.hostPawn = rpawn
        g.hostPcAddr = rpc:GetAddress()
        self.host.guestByPcAddr[g.hostPcAddr] = g

        self.guests[idx] = g
        self.peers[#self.peers + 1] = g

        -- Move both guest local pawn and host-side guest pawn together in tests
        function g:setLocation(p)
            self.pawn:K2_SetActorLocation(p)
            self.hostPawn:K2_SetActorLocation(p)
        end
        return g
    end

    for _ = 1, numGuests do sim:addGuest() end

    -- Load shipping modules in dependency order on all peers (or a specific peer)
    function sim:loadModules(names, targetPeers)
        names = names or { "net", "foliage", "visual", "loot", "guestact" }
        for _, p in ipairs(targetPeers or self.peers) do
            for _, n in ipairs(names) do
                p.modules[n] = p.require(n)
            end
        end
    end

    -- Advance virtual time deterministically in small increments, running timers and loops
    function sim:advance(seconds, stepSec)
        stepSec = stepSec or 0.05
        local target = self.time + seconds
        while self.time < target - 1e-9 do
            local nextT = math.min(target, self.time + stepSec)
            self.time = nextT
            for _, p in ipairs(self.peers) do
                -- One-shot timers
                local i = 1
                while i <= #p.timers do
                    local tm = p.timers[i]
                    if tm.at <= self.time + 1e-9 then
                        table.remove(p.timers, i)
                        if tm.gen == p.worldGen then
                            local ok, err = pcall(tm.fn)
                            if not ok then self.errors[#self.errors + 1] = string.format("[%s] timer error: %s", p.id, tostring(err)) end
                        end
                    else
                        i = i + 1
                    end
                end
                -- Repeating loops
                for _, lp in ipairs(p.loops) do
                    if lp.nextAt <= self.time + 1e-9 then
                        lp.nextAt = self.time + lp.interval
                        local ok, err = pcall(lp.fn)
                        if not ok then self.errors[#self.errors + 1] = string.format("[%s] loop error: %s", p.id, tostring(err)) end
                    end
                end
            end
        end
    end

    -- Complete the real net.lua + loot.lua + visual.lua handshake so all guests reach lifecycle == "active"
    function sim:handshake(maxSeconds)
        maxSeconds = maxSeconds or 20
        -- car.lua is mocked, so mark car baseline complete on every guest (just like car.lua does on first car snapshot)
        for _, g in ipairs(self.guests) do
            if g.modules.net then g.modules.net.baselineComplete("car") end
        end
        local deadline = self.time + maxSeconds
        while self.time < deadline do
            self:advance(0.25, 0.05)
            local allReady = true
            for _, g in ipairs(self.guests) do
                if g.modules.net then
                    -- Re-signal car baseline after g.net.cap resets baselineParts/baselineComplete
                    g.modules.net.baselineComplete("car")
                    if g.modules.net.lifecycle() ~= "active" or self.host.modules.net.lifecycle(g.hostPC) ~= "active" then
                        allReady = false
                    end
                end
            end
            if allReady then
                -- Extra 12 s of virtual time (instant in CPU!) so visual.lua's beat%40==5 hooks & guestact hooks register naturally
                self:advance(12, 0.1)
                return true
            end
        end
        error("handshake timed out (host/guest never reached active baseline)")
    end

    function sim:triggerMapChange(peerList)
        for _, p in ipairs(peerList or self.peers) do
            p.worldGen = p.worldGen + 1
            for _, fn in ipairs(p.preMapHooks) do pcall(fn) end
            for _, fn in ipairs(p.postMapHooks) do pcall(fn) end
        end
    end

    function sim:assertNoErrors()
        if #self.errors > 0 then
            error("Unexpected runtime errors:\n  " .. table.concat(self.errors, "\n  "))
        end
    end

    return sim
end

return M
