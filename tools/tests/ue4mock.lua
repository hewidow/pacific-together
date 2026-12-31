-- Reusable in-process multi-peer (Host + N Guests) UE4/UE4SS mock runtime for zero-game Lua closed-loop tests.
-- Adapted for Pacific Together 0.9.8.5+ subfolder layout (core/, vehicle/, player/, inventory/, stations/, world/, anomalies/, ui/).
-- Loads unmodified shipping scripts (core/net.lua, world/progression.lua, inventory/loot.lua, etc.) with deterministic virtual time,
-- Pre-Hook dispatch, and Blueprint-faithful mock actors.
local M = {}

local FLAGS = { PendingKill = 1, AsyncLoading = 2, Unreachable = 4 }
local SUBDIRS = { "core", "vehicle", "player", "inventory", "stations", "world", "anomalies", "ui" }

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

local function makeTArray(items)
    local arr = items or {}
    return setmetatable(arr, {
        __index = {
            GetArrayNum = function(self) return #self end,
            Empty = function(self) for i = #self, 1, -1 do self[i] = nil end end,
            ForEach = function(self, fn)
                for i = 1, #self do
                    local v = self[i]
                    fn(i, { get = function() return v end })
                end
            end,
        },
    })
end

local function makeTMap()
    local entries, byKey = {}, {}
    return {
        _entries = entries,
        _byKey = byKey,
        ForEach = function(_, fn)
            for _, e in ipairs(entries) do
                fn({ get = function() return e.k end }, { get = function() return e.v end })
            end
        end,
        Set = function(_, keyName, kObj, v)
            local idx = byKey[keyName]
            if idx then entries[idx].v = v
            else
                entries[#entries + 1] = { keyName = keyName, k = kObj, v = v }
                byKey[keyName] = #entries
            end
        end,
        Clear = function(_, keyName)
            local idx = byKey[keyName]
            if idx then
                table.remove(entries, idx)
                byKey = {}
                for i, e in ipairs(entries) do byKey[e.keyName] = i end
            end
        end,
        Get = function(_, keyName)
            local idx = byKey[keyName]
            return idx and entries[idx].v or nil
        end,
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
    def("ItemArchetype", "/Script/PenDriverInventory.ItemArchetype", "Object")
    def("ItemInstance", "/Script/PenDriverInventory.ItemInstance", "Object")
    def("LogBookData", "/Script/PenDriverPro.LogBookData", "Object")
    def("StaticMesh", "/Script/Engine.StaticMesh", "Object")
    def("BP_ProgressionManager_C", "/Game/Systems/Managers/BP_ProgressionManager.BP_ProgressionManager_C", "Actor")
    def("BP_InventoryManager_C", "/Game/Systems/Managers/BP_InventoryManager.BP_InventoryManager_C", "Actor")
    def("BP_MainCharacterManager_C", "/Game/Systems/Managers/BP_MainCharacterManager.BP_MainCharacterManager_C", "Actor")
    def("BP_CarManager_C", "/Game/Systems/Managers/BP_CarManager.BP_CarManager_C", "Actor")
    def("BP_QuestManager_C", "/Game/Systems/Managers/BP_QuestManager.BP_QuestManager_C", "Actor")
    def("BP_Lootable_Base_C", "/Game/Gameplay/Loot/BP_Lootable_Base.BP_Lootable_Base_C", "Actor")
    def("BP_WorldItem_C", "/Game/Gameplay/Inventory/Items/BP_WorldItem.BP_WorldItem_C", "Actor")
    def("BP_Spawn_ResourceBase_C", "/Game/Gameplay/Resources/BP_Spawn_ResourceBase.BP_Spawn_ResourceBase_C", "Actor")
    def("LootableTemplate", "/Script/PenDriverPro.LootableTemplate", "Actor")
    def("LootableTemplatePart", "/Script/PenDriverPro.LootableTemplatePart", "Actor")
    def("UMG_LogBook_NotifMain_C", "/Game/UI/UMG_LogBook_NotifMain.UMG_LogBook_NotifMain_C", "Object")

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

local function resolveScript(scriptsDir, name)
    for _, sub in ipairs(SUBDIRS) do
        local cand = scriptsDir .. sub .. "/" .. name .. ".lua"
        local f = io.open(cand, "r")
        if f then f:close(); return cand end
    end
    local flat = scriptsDir .. name .. ".lua"
    local f = io.open(flat, "r")
    if f then f:close(); return flat end
    return nil
end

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
            role = role,
            id = id,
            mode = role == "host" and "listen" or "client",
            active = true,
            worldGen = 1,
            objects = {},
            hooks = {},
            loops = {},
            timers = {},
            preMapHooks = {},
            postMapHooks = {},
            inbox = {},
            logs = {},
            toasts = {},
            scanned = {},
            logbook = {},
            assets = {},
            objSeq = 0,
            modules = {},
            guestByPcAddr = {},
        }

        local world = { _addr = nextAddr(), _name = "/Game/Maps/" .. mapName .. "." .. mapName }
        world.PersistentLevel = {
            OwningWorld = world,
            IsValid = function() return true end,
            HasAnyInternalFlags = function() return false end,
        }
        function world:IsValid() return true end
        function world:HasAnyInternalFlags() return false end
        function world:GetFullName() return "World " .. self._name end
        function world:GetFName() return makeFName(sim.mapName) end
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
                            sim.errors[#sim.errors + 1] = string.format("[%s] hook %s error: %s", self.id, key, tostring(err))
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
            local o = {
                _peer = self,
                _addr = nextAddr(),
                _class = cls,
                _name = name,
                _fullName = opts2.fullName or (cls.name .. " " .. world._name .. ":PersistentLevel." .. name),
                _valid = true,
                _flags = opts2.internalFlags or 0,
                _loc = copyVec(opts2.loc),
                _rot = copyRot(opts2.rot),
                _scale = copyVec(opts2.scale or { X = 1, Y = 1, Z = 1 }),
                Role = opts2.role or (self.role == "host" and 3 or 1),
            }
            function o:IsValid() return self._valid end
            function o:HasAnyInternalFlags(mask) return (self._flags & mask) ~= 0 end
            function o:GetAddress() return self._addr end
            function o:GetClass() return self._class end
            function o:IsA(target) return self._class:IsChildOf(target) end
            function o:GetFName() return makeFName(self._name) end
            function o:GetFullName() return self._fullName end
            function o:GetWorld() return self._peer.world end
            function o:K2_GetActorLocation() return copyVec(self._loc) end
            function o:K2_GetActorRotation() return copyRot(self._rot) end
            function o:GetActorScale3D() return copyVec(self._scale) end
            function o:K2_SetActorLocation(p) self._loc = copyVec(p); return true end
            function o:K2_DestroyActor()
                self._flags = self._flags | FLAGS.PendingKill
                self._valid = false
            end
            function o:GetAttachParentActor() return makeInvalidObject() end
            function o:K2_GetComponentsByClass() return {} end
            return self:registerObject(o)
        end

        -- Managers
        local progMgr = peer:makeBase("BP_ProgressionManager_C", { name = "BP_ProgressionManager_0" })
        progMgr.GlobalWhiteboard = {
            Entries = makeTMap(),
            SetTagFloat = function(self, tagStruct, val)
                local tn = type(tagStruct) == "table" and tagStruct.TagName and tostring(tagStruct.TagName) or tostring(tagStruct)
                self.Entries:Set(tn, { TagName = makeFName(tn) }, val)
            end,
            ClearTag = function(self, tagStruct)
                local tn = type(tagStruct) == "table" and tagStruct.TagName and tostring(tagStruct.TagName) or tostring(tagStruct)
                self.Entries:Clear(tn)
            end,
            GetTagFloat = function(self, tn) return self.Entries:Get(tostring(tn)) end,
        }
        progMgr.WorldState = {
            CurrentPhase = 0,
            CurrentLeg = makeInvalidObject(),
            LegStates = makeTMap(),
            RouteWhiteboard = { Entries = makeTMap(), IsValid = function() return true end, HasAnyInternalFlags = function() return false end },
            IsValid = function() return true end,
            HasAnyInternalFlags = function() return false end,
        }
        progMgr.LogBook = {
            Entries = makeTArray({}),
            IsValid = function() return true end,
            HasAnyInternalFlags = function() return false end,
            Reset = function(self) self.Entries:Empty(); peer.logbook = {} end,
            Clear = function(self) self.Entries:Empty(); peer.logbook = {} end,
            AddEntry = function(self, dataObj)
                if not dataObj or not dataObj:IsValid() then return end
                local p = dataObj:GetFullName():gsub("^%S+ ", "")
                for _, existing in ipairs(peer.logbook) do if existing == p then return end end
                peer.logbook[#peer.logbook + 1] = p
                self.Entries[#self.Entries + 1] = { DataObject = dataObj }
            end,
        }
        progMgr.MaxRevealCharges = 0
        progMgr.GetRevealsConsumed = function(_, out) if out then out.RevealsConsumed = 0 end end
        function progMgr:ScanObject(arch)
            self._peer:invokeHooks(self, "ScanObject", arch)
            if arch and arch:IsValid() then
                local p = arch:GetFullName():gsub("^%S+ ", "")
                peer.scanned[#peer.scanned + 1] = p
                self.LogBook:AddEntry(arch)
                local shortName = p:match("[^./]+$") or p
                self.GlobalWhiteboard:SetTagFloat({ TagName = makeFName("WB.Scanning." .. shortName) }, 1.0)
            end
            return true
        end
        peer.progMgr = progMgr

        local charMgr = peer:makeBase("BP_MainCharacterManager_C", { name = "BP_MainCharacterManager_0" })
        charMgr.PlayerUpgradesUnlocked = makeTArray({})
        charMgr.RebuildPlayerUpgrades = function() end
        charMgr["Add Player Upgrade"] = function(self, upgAsset)
            self._peer:invokeHooks(self, "Add Player Upgrade", upgAsset)
            if not upgAsset or not upgAsset:IsValid() then return false end
            local p = upgAsset:GetFullName():gsub("^%S+ ", "")
            for i = 1, #self.PlayerUpgradesUnlocked do
                local ex = self.PlayerUpgradesUnlocked[i]
                if ex and ex:IsValid() and ex:GetFullName():gsub("^%S+ ", "") == p then return false end
            end
            self.PlayerUpgradesUnlocked[#self.PlayerUpgradesUnlocked + 1] = upgAsset
            return true
        end
        peer.charMgr = charMgr

        peer.invMgr = peer:makeBase("BP_InventoryManager_C", { name = "BP_InventoryManager_0" })
        peer.invMgr.Inventories_Garage = { ForEach = function() end }
        peer.invMgr.UnlockState = {
            UnlockedNodes = makeTArray({}),
            PurchasedNodes = makeTArray({}),
            IsValid = function() return true end,
            HasAnyInternalFlags = function() return false end,
            UnlockNode = function(self, n) self.UnlockedNodes[#self.UnlockedNodes + 1] = n end,
            MarkAsPurchased = function(self, n) self.PurchasedNodes[#self.PurchasedNodes + 1] = n end,
        }
        peer.carMgr = peer:makeBase("BP_CarManager_C", { name = "BP_CarManager_0" })
        peer.questMgr = peer:makeBase("BP_QuestManager_C", { name = "BP_QuestManager_0" })
        peer.questMgr.ActiveObjectives = makeTArray({})
        peer.questMgr.CompletedObjectives = makeTArray({})
        peer.questMgr.CompletedMissions = makeTArray({})

        peer.pawn = peer:makeBase("PDP_MainCharacter_C", { name = "PDP_MainCharacter_" .. id, loc = { X = 0, Y = 0, Z = 0 } })
        peer.localPC = peer:makeBase("PlayerController", { name = "PlayerController_" .. id })
        peer.localPC._isLocal = true
        peer.localPC.Pawn = peer.pawn
        peer.localPC.PlayerState = { PlayerId = role == "host" and 1 or (10 + #sim.guests), IsValid = function() return true end }
        peer.localPC.bShowMouseCursor = false
        function peer.localPC:IsLocalController() return self._isLocal end

        function peer:spawnWreckPart(o2)
            o2 = o2 or {}
            local a = self:makeBase("LootableTemplatePart", o2)
            a.ItemInstance = self:makeBase("ItemInstance")
            a.ItemInstance.Archetype = self:asset("ItemArchetype", o2.archetype or "/Game/Gameplay/Inventory/Items/Car/FuelTank/IA_CarPart_FuelTank_01.IA_CarPart_FuelTank_01")
            a.ItemInstance._fuel = o2.fuel or 5.0
            a.ItemInstance._dur = o2.dur or 100
            a.RequestedMesh = self:asset("StaticMesh", o2.meshPath or "/Game/Env/Props/SM_WreckPart.SM_WreckPart")
            return a
        end

        local gameplayStatics = {
            GetCurrentLevelName = function() return makeFName(sim.mapName) end,
            BeginDeferredActorSpawnFromClass = function(_, _, cls, xf)
                if cls.name == "LootableTemplatePart" then
                    return peer:spawnWreckPart({ loc = xf and xf.Translation or { X = 0, Y = 0, Z = 0 } })
                end
                return peer:makeBase(cls.name, { loc = xf and xf.Translation or { X = 0, Y = 0, Z = 0 } })
            end,
            FinishSpawningActor = function(_, a) return a end,
        }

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
            MOD_VERSION = "0.9.8.5",
            PROTOCOL_VERSION = 14,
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
        }

        loaded["common"] = commonMock
        loaded["safety"] = { active = function() return peer.active end, guest = function() return peer.role == "guest" end }
        loaded["UEHelpers"] = {
            GetWorld = function() return peer.world end,
            GetWorldContextObject = function() return peer.world end,
            GetPlayerController = function() return peer.localPC end,
            GetGameplayStatics = function() return gameplayStatics end,
        }
        loaded["overlay"] = {
            settled = function() return true end,
            post = function(txt, kind, key) peer.toasts[#peer.toasts + 1] = { text = txt, kind = kind, key = key } end,
            nameOf = function(pc) return pc and pc:GetFName():ToString() or "Partner" end,
            other = function() return "Partner" end,
        }
        loaded["session"] = {
            guestInfo = function(pc)
                if peer.role == "host" and peer.guestByPcAddr[pc:GetAddress()] then
                    return { caps = "mv", version = "0.9.8.5" }
                end
                return nil
            end,
        }
        loaded["itemmesh"] = { rememberActor = function() end, applyActor = function() end, apply = function() end }
        loaded["storage"] = { owns = function() return false end }
        loaded["ids"] = {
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
            spec = function(inst)
                if not (inst and inst.Archetype) then return "" end
                local base = inst.Archetype:GetFullName():gsub("^%S+ ", "")
                if inst._fuel ~= nil or inst._dur ~= nil then
                    return string.format("%s:f%.2f:d%d", base, inst._fuel or 0, inst._dur or 0)
                end
                return base
            end,
            setProps = function(inst, spec)
                if not (inst and type(spec) == "string") then return end
                local f = spec:match(":f([%-%.%d]+)")
                local d = spec:match(":d(%d+)")
                if f then inst._fuel = tonumber(f) end
                if d then inst._dur = tonumber(d) end
            end,
            applyLayout = function() end,
            apply = function() end,
        }

        local function customRequire(name)
            if loaded[name] ~= nil then return loaded[name] end
            local fp = assert(resolveScript(scriptsDir, name), "ue4mock module not found: " .. tostring(name))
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
            if p:find("^/Game/") or p:find("^/PDFeature_Fig/") then return peer:asset("Object", p) end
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

    sim.host = createPeer("host", "host")
    sim.peers[#sim.peers + 1] = sim.host

    function sim:addGuest(guestOpts)
        guestOpts = guestOpts or {}
        local idx = #self.guests + 1
        local g = createPeer("guest", "guest" .. idx)
        if guestOpts.loc then g.pawn:K2_SetActorLocation(guestOpts.loc) end
        local rpc = self.host:makeBase("PlayerController", { name = "RemotePC_" .. g.id })
        rpc._isLocal = false
        local rpawn = self.host:makeBase("PDP_MainCharacter_C", { name = "RemotePawn_" .. g.id, loc = guestOpts.loc or { X = 0, Y = 0, Z = 0 } })
        rpc.Pawn = rpawn
        rpc.PlayerState = { PlayerId = 10 + idx, IsValid = function() return true end }
        function rpc:IsLocalController() return false end
        g.hostPC, g.hostPawn, g.hostPcAddr = rpc, rpawn, rpc:GetAddress()
        self.host.guestByPcAddr[g.hostPcAddr] = g
        self.guests[idx] = g
        self.peers[#self.peers + 1] = g
        return g
    end

    for _ = 1, numGuests do sim:addGuest() end

    function sim:loadModules(names, targetPeers)
        names = names or { "net", "progression", "loot" }
        for _, p in ipairs(targetPeers or self.peers) do
            for _, n in ipairs(names) do
                p.modules[n] = p.require(n)
            end
        end
    end

    function sim:advance(seconds, stepSec)
        stepSec = stepSec or 0.05
        local target = self.time + seconds
        while self.time < target - 1e-9 do
            self.time = math.min(target, self.time + stepSec)
            for _, p in ipairs(self.peers) do
                local i = 1
                while i <= #p.timers do
                    local tm = p.timers[i]
                    if tm.at <= self.time + 1e-9 then
                        table.remove(p.timers, i)
                        if tm.gen == p.worldGen then
                            local ok, err = pcall(tm.fn)
                            if not ok then self.errors[#self.errors + 1] = string.format("[%s] timer error: %s", p.id, tostring(err)) end
                        end
                    else i = i + 1 end
                end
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

    function sim:handshake(maxSeconds)
        maxSeconds = maxSeconds or 20
        local deadline = self.time + maxSeconds
        while self.time < deadline do
            for _, g in ipairs(self.guests) do
                if g.modules.net then
                    g.modules.net.baselineComplete("car")
                    g.modules.net.baselineComplete("visual")
                end
            end
            self:advance(0.25, 0.05)
            local allReady = true
            for _, g in ipairs(self.guests) do
                if g.modules.net then
                    g.modules.net.baselineComplete("car")
                    g.modules.net.baselineComplete("visual")
                    if g.modules.net.lifecycle() ~= "active" or self.host.modules.net.lifecycle(g.hostPC) ~= "active" then
                        allReady = false
                    end
                end
            end
            if allReady then
                self:advance(4.0, 0.1)
                return true
            end
        end
        error("handshake timed out (host/guest never reached active baseline)")
    end

    function sim:assertNoErrors()
        if #self.errors > 0 then
            error("Unexpected runtime errors:\n  " .. table.concat(self.errors, "\n  "))
        end
    end

    return sim
end

return M
