-- Host break events remove the same visual on the guest, including unswapped mesh instances.
local common,net=require("common"),require("net")
local safety=require("safety")
local UEHelpers=require("UEHelpers")
local M={}
local records,pending,seen,work,admitted={}, {}, {}, nil, {}
-- not still async-loading/unreachable either: a guest crashed walking FindAllOf here while a sublevel streamed in (AV reading a
-- class at 0x100000001, soak 20261117-122320, same as the host's loot scan crash)
local SETTLING = EInternalObjectFlags.PendingKill | EInternalObjectFlags.AsyncLoading | EInternalObjectFlags.Unreachable
local function live(a) return a and a:IsValid() and not a:HasAnyInternalFlags(SETTLING) end
local function inWorld(a)
    if not live(a) then return false end
    local w=a:GetWorld()
    if not live(w)then return false end
    -- UE4SS returns a streamed actor's package world, not its level's active owning world.
    local level=w.PersistentLevel;local owner=live(level)and level.OwningWorld
    return live(owner) and owner:GetFullName()==UEHelpers.GetWorld():GetFullName()
end
local function path(a) return a:GetFullName():match("^%S+ (.+)$") end
local function close(p,q,r) r=r or 5; return (p.X-q.X)^2+(p.Y-q.Y)^2+(p.Z-q.Z)^2<r*r end
local function dist2(p,q) return (p.X-q.X)^2+(p.Y-q.Y)^2+(p.Z-q.Z)^2 end
local function source(a)
    local s=a.InstanceSwappableData
    if s.Initialized_13_A81C055B4B2DB6E0D27C5292D399C857 and live(s.StaticMesh_8_8CBDF16941839081660D19B1C70D18EF) then
        local p=s.InstanceTransform_11_06A4F5C7447701E17A7210BD5DE540B7.Translation
        return {p={X=p.X,Y=p.Y,Z=p.Z},mesh=path(s.StaticMesh_8_8CBDF16941839081660D19B1C70D18EF)}
    end
    return {p=a:K2_GetActorLocation(),mesh=path(a.BaseMesh.StaticMesh)}
end
local crashRows={}
local function isCrash(a,which)
    local c=StaticFindObject('/Game/Gameplay/Destruction/Base/BP_Crash_'..which..'_Base.BP_Crash_'..which..'_Base_C')
    return live(c)and a:IsA(c)
end
local applying=0
-- visual.lua and the foliage apply paths run the host's break on the guest: those breaks are the host's, not a guest kick.
function M.suppress(fn)
    applying=applying+1
    local ok,err=pcall(fn)
    applying=applying-1
    if not ok then error(err,0) end
end
local function kindOf(a)
    local cls=StaticFindObject('/Game/Gameplay/Destruction/Base/BP_Crash_Complex_Foliage_Base.BP_Crash_Complex_Foliage_Base_C')
    -- Signs, barrels, fences, floating rocks: same swap-in mechanism as foliage, so same mesh+position identity.
    return live(cls)and a:IsA(cls)and"F"or isCrash(a,"Complex")and"C"or isCrash(a,"Simple")and"S"
end
local kickSeen={}
RegisterLoadMapPreHook(function() kickSeen={} end)
-- A break the guest runs locally (its own F kick on a fence/crate, its car hitting a prop, ...) asks the host to break the
-- matching actor there. The host's PostBreakLogic then sends the usual g.foliage.crash rows back. The actor class rides along
-- because the guest's copy of a BP_Destruct_* prop carries the host's class; mesh+position are the identity.
local function guestKick(a)
    if applying>0 or common.netMode()~="client" then return end
    if os.getenv("PT_MUTATE")=="nofoliage" or os.getenv("PT_MUTATE")=="noguestbreak" then return end
    if not (safety.active() and net.hostSupports("intents")) then return end
    if not inWorld(a) or not live(a.BaseMesh) or not live(a.BaseMesh.StaticMesh) then return end
    local kind=kindOf(a);if not kind then return end
    local state=source(a);local p=state.p
    local row=string.format("%s|%s|%s|%s|%.1f|%.1f|%.1f",kind,a:GetClass():GetFName():ToString(),net.worldToken(),state.mesh,p.X,p.Y,p.Z)
    if kickSeen[row] then return end
    kickSeen[row]=true
    common.log('PT|foliage kick sent %s %.1f %.1f %.1f',kind,p.X,p.Y,p.Z)
    net.toHost("g.foliage.kick",row)
end
local function publish(a)
    if common.netMode()~="listen" or os.getenv("PT_MUTATE")=="nofoliage" or not inWorld(a) then return end
    local kind=kindOf(a)
    if not kind or os.getenv("PT_MUTATE")=="nocarbreak"and kind~="F" then return end
    if not live(a.BaseMesh) or not live(a.BaseMesh.StaticMesh) then return end
    local state=source(a);local p=state.p
    local row=string.format("%s|%s|%.1f|%.1f|%.1f",net.worldToken(),state.mesh,p.X,p.Y,p.Z)
    if records[row] then return end
    records[row]=true
    common.log('PT|foliage break %s %.1f %.1f %.1f',kind,p.X,p.Y,p.Z)
    if kind=="F"then -- 0.9.2 guests get the plain row; newer ones the crash row with the car's velocity (impulse for the fall)
        local cm=FindFirstOf("BP_CarManager_C");local v={X=0,Y=0,Z=0}
        if live(cm)and live(cm.NewCarActor)then local ok,r=pcall(function()return cm.NewCarActor:GetVelocity()end);if ok and r then v=r end end
        local crow=string.format("%s|F|%.0f|%.0f|%.0f",row,v.X,v.Y,v.Z);crashRows[row]=crow
        for _,pc in ipairs(net.guests())do if net.peerSupports(pc,"foliage")then
            if net.peerSupports(pc,"foliage-impulse")then net.toGuest(pc,"g.foliage.crash",crow)else net.toGuest(pc,"g.foliage.break",row)end
        end end
        return
    end
    -- Physics starts after the hook returns: read the knocked-flying velocity a moment later.
    common.defer(150,function()
        local v={X=0,Y=0,Z=0}
        if kind=="S"and live(a)and live(a.BaseMesh)then local ok,r=pcall(function()return a.BaseMesh:GetComponentVelocity()end);if ok and r then v=r end end
        local crow=string.format("%s|%s|%.0f|%.0f|%.0f",row,kind,v.X,v.Y,v.Z);crashRows[row]=crow
        for _,pc in ipairs(net.guests())do if net.peerSupports(pc,"foliage")then net.toGuest(pc,"g.foliage.crash",crow)end end
    end)
end
local function listCrash()
    local l={}
    for _,n in ipairs{"BP_Crash_Simple_Base_C","BP_Crash_Complex_Base_C"}do for _,a in ipairs(FindAllOf(n)or{})do l[#l+1]=a end end
    return l
end
-- BP_FoliageManager's own swap (what an overlap does on the host): spawns the crash actor from the instance, hides the instance.
local function swapInstance(c,idx,xf)
    if os.getenv("PT_MUTATE")=="noswap" or c:GetClass():GetFName():ToString()~="FoliageInstancedStaticMeshComponent" then return false end
    local m=FindFirstOf("BP_FoliageManager_C");if not live(m) then return false end
    return (pcall(function()
        m:ConvertInstanceToSwappable({OwningComponent_14_6824D4974A5EB8C238B737B8507E9571=c,InstanceIndex_2_4C12DC584DB750C0F6F37E9B65AB16C4=idx,
            InstanceTransform_11_06A4F5C7447701E17A7210BD5DE540B7=xf,StaticMesh_8_8CBDF16941839081660D19B1C70D18EF=c.StaticMesh,
            Initialized_13_A81C055B4B2DB6E0D27C5292D399C857=false})
    end))
end
net.on("g.foliage.kick",function(pc,data)
    if common.netMode()~="listen" or os.getenv("PT_MUTATE")=="nofoliage" or os.getenv("PT_MUTATE")=="noguestbreak" then return end
    if not (safety.active() and net.peerSupports(pc,"foliage")) then return end
    local kind,cls,epoch,mesh,x,y,z=data:match("^([SCF])|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)$")
    x,y,z=tonumber(x),tonumber(y),tonumber(z)
    if not(kind and cls and mesh and x and y and z) or epoch~=net.worldToken() or not mesh:find("^/Game/") or #mesh>512
        or not cls:match("^[%w_]+_C$") or #cls>128 or x~=x or y~=y or z~=z
        or math.abs(x)>1e8 or math.abs(y)>1e8 or math.abs(z)>1e8 then return end
    local pawn=live(pc)and pc.Pawn
    if not live(pawn) then return end
    local g=pawn:K2_GetActorLocation()
    -- 1200 uu allows wide fences/barricades whose pivot is metres from the kicked end, guest movement lag, and car hits
    if dist2(g,{X=x,Y=y,Z=z})>1200^2 then
        common.log('PT|foliage kick denied far guest %.0f %.0f %.0f',x,y,z);return
    end
    local p={X=x,Y=y,Z=z}
    local function findBest(list,r)
        local best,bestD,tried=nil,r*r,{}
        for _,a in ipairs(list or {})do
            if live(a) and not tried[a:GetAddress()] then
                tried[a:GetAddress()]=true
                if inWorld(a) and live(a.BaseMesh) and live(a.BaseMesh.StaticMesh) and kindOf(a)==kind and path(a.BaseMesh.StaticMesh)==mesh then
                    local s=source(a)
                    local d=math.min(dist2(s.p,p),dist2(a:K2_GetActorLocation(),p))
                    if d<bestD then best,bestD=a,d end
                end
            end
        end
        return best
    end
    local function breakActor(a)
        if not a.IsBroken then
            pcall(function()
                if kind=="S"then a:SimpleBreak({X=0,Y=0,Z=0})else a:ComplexBreak({X=0,Y=0,Z=0},a.BaseMesh)end
            end)
        end
        local s=source(a)
        common.log('PT|foliage kick host broke %s %.1f %.1f %.1f',cls,s.p.X,s.p.Y,s.p.Z)
    end
    local hit=findBest(FindAllOf(cls),50) or findBest(kind=="F"and FindAllOf("BP_Crash_Complex_Foliage_Base_C")or listCrash(),50)
    if hit then breakActor(hit);return end
    for _,c in ipairs(FindAllOf("InstancedStaticMeshComponent")or{})do
        if live(c) and live(c.StaticMesh) and inWorld(c) and path(c.StaticMesh)==mesh then
            for _,i in ipairs(c:GetInstancesOverlappingSphere(p,100,true))do
                local idx=i:get();local xf={}
                if c:GetInstanceTransform(idx,xf,true) and close(xf.Translation,p,50) then
                    if swapInstance(c,idx,xf) then
                        common.log('PT|foliage kick swapped instance %.1f %.1f %.1f',x,y,z)
                        -- ConvertInstanceToSwappable spawns an intact crash actor; break it once it exists so PostBreakLogic publishes
                        common.defer(50,function()
                            local a=findBest(FindAllOf(cls),50) or findBest(kind=="F"and FindAllOf("BP_Crash_Complex_Foliage_Base_C")or listCrash(),50)
                            if a then breakActor(a) end
                        end)
                        return
                    end
                    if c:RemoveInstance(idx) then
                        local row=string.format("%s|%s|%.1f|%.1f|%.1f",net.worldToken(),mesh,xf.Translation.X,xf.Translation.Y,xf.Translation.Z)
                        if not records[row] then
                            records[row]=true
                            local crow=string.format("%s|%s|0|0|0",row,kind);crashRows[row]=crow
                            for _,gpc in ipairs(net.guests())do if net.peerSupports(gpc,"foliage")then net.toGuest(gpc,"g.foliage.crash",crow)end end
                        end
                        common.log('PT|foliage kick removed instance %.1f %.1f %.1f',x,y,z);return
                    end
                end
            end
        end
    end
    common.log('PT|foliage kick missing %s %.1f %.1f %.1f',cls,x,y,z)
end)
local hooked=false
local polled={} -- broken foliage actors the host poll already published (address)
RegisterLoadMapPreHook(function() polled={} end)
RegisterLoadMapPreHook(function() records,pending,seen,work,admitted,crashRows={},{},{},nil,{},{} end)
net.on("g.foliage.break",function(_,data)
    if common.netMode()~="client" or not net.hostSupports("foliage") or #data>4096 then return end
    local epoch,mesh,x,y,z=data:match("^([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)$")
    x,y,z=tonumber(x),tonumber(y),tonumber(z)
    if epoch~=net.worldToken() or not mesh or not mesh:find("^/Game/") or not x or not y or not z
        or x~=x or y~=y or z~=z or math.abs(x)>1e8 or math.abs(y)>1e8 or math.abs(z)>1e8 then return end
    if seen[data] or #pending>=256 then return end
    seen[data]=true;pending[#pending+1]={mesh=mesh,p={X=x,Y=y,Z=z}}
end)
net.on("g.foliage.crash",function(_,data)
    if common.netMode()~="client" or not net.hostSupports("foliage") or #data>4096 or seen[data] or #pending>=256 then return end
    local epoch,mesh,x,y,z,kind,vx,vy,vz=data:match("^([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)|([SCF])|([^|]+)|([^|]+)|([^|]+)$")
    local n={tonumber(x),tonumber(y),tonumber(z),tonumber(vx),tonumber(vy),tonumber(vz)}
    if epoch~=net.worldToken() or not mesh or not mesh:find("^/Game/") then return end
    for i=1,6 do if not n[i] or n[i]~=n[i] or math.abs(n[i])>1e8 then return end end
    seen[data]=true;pending[#pending+1]={mesh=mesh,p={X=n[1],Y=n[2],Z=n[3]},kind=kind,v={X=n[4],Y=n[5],Z=n[6]}}
end)
LoopInGameThreadWithDelay(250,function()
    local mode=common.netMode()
    if mode~="listen" and mode~="client" then return end
    if os.getenv("PT_MUTATE")=="nofoliage" or mode=="client" and os.getenv("PT_MUTATE")=="noguestbreak" then return end
    if not hooked and not (mode=="listen" and os.getenv('PT_MUTATE')=='nofoliageedge') then
        -- A swapped actor can disappear between polls; its saved instance transform survives the break.
        -- Guest: the guest's own breaks ask the host (g.foliage.kick); the host only sends.
        hooked=pcall(RegisterHook,"/Game/Gameplay/Destruction/Base/BP_Crash_Base.BP_Crash_Base_C:PostBreakLogic",function(self)
            local a=self:get()
            if common.netMode()=="client" then guestKick(a) else publish(a) end
        end)
    end
    if mode~="listen" then return end
    local guests=net.guests()
    -- host perf (foliage.lua:94, 2026-11-15): IsBroken first (a plain read), each broken actor published once, inWorld only then
    for _,a in ipairs(FindAllOf("BP_Crash_Complex_Foliage_Base_C") or {}) do
        if live(a) and a.IsBroken and not polled[a:GetAddress()] and inWorld(a) and live(a.BaseMesh) and live(a.BaseMesh.StaticMesh) then
            polled[a:GetAddress()]=true;publish(a)
        end
    end
    for _,pc in ipairs(guests)do
        local key=common.identity(pc)
        if key and net.peerSupports(pc,"foliage") and net.lifecycle(pc)=="active" and not admitted[key] then
            admitted[key]=true
            for row in pairs(records)do net.toGuest(pc,"g.foliage.break",row)end
            for _,row in pairs(crashRows)do net.toGuest(pc,"g.foliage.crash",row)end
        end
    end
end)
-- Guest perf (2026-11-15: 5.9 ms a call, 9.8 s/min): the actor lists and the mesh -> instanced components index are built at most
-- once a second and shared by every job (retries included) instead of FindAllOf + GetFullName per job.
local scan={t=-10}
local function scanned()
    if os.clock()-scan.t<1 and os.getenv("PT_MUTATE")~="nofoliagecache" then return scan end
    local function list(actors)
        local r={}
        for _,a in ipairs(actors or {})do
            if inWorld(a) and live(a.BaseMesh) and live(a.BaseMesh.StaticMesh) then r[#r+1]={a=a,s=source(a)} end
        end
        return r
    end
    local ism={}
    for _,c in ipairs(FindAllOf("InstancedStaticMeshComponent") or {})do
        if live(c) and live(c.StaticMesh) and inWorld(c) then
            local m=path(c.StaticMesh);ism[m]=ism[m] or {};table.insert(ism[m],c)
        end
    end
    scan={t=os.clock(),foliage=list(FindAllOf("BP_Crash_Complex_Foliage_Base_C")),crash=list(listCrash()),ism=ism}
    return scan
end
RegisterLoadMapPreHook(function() scan={t=-10} end)
LoopInGameThreadWithDelay(16,function()
    if common.netMode()~="client" then return end
    if not work then
        local p=table.remove(pending,1);if not p then return end
        local sc=scanned()
        for _,x in ipairs(p.kind and p.kind~="F" and sc.crash or sc.foliage)do
            local a,s=x.a,x.s
            if live(a) and live(a.BaseMesh) then
                if s.mesh==p.mesh and close(s.p,p.p) then
                    if not a.IsBroken then
                        M.suppress(function()
                            if p.kind=="S"then
                                a:SimpleBreak({X=0,Y=0,Z=0})
                                if p.v.X~=0 or p.v.Y~=0 or p.v.Z~=0 then pcall(function()a.BaseMesh:SetAllPhysicsLinearVelocity(p.v,false)end)end
                            else -- the host's car hit it: same push (velocity x ~car mass, as the game's own hit does)
                                local v=p.v or{X=0,Y=0,Z=0};a:ComplexBreak({X=v.X*1000,Y=v.Y*1000,Z=v.Z*1000},a.BaseMesh)
                            end
                        end)
                    end
                    common.log('PT|foliage applied actor %.1f %.1f %.1f',p.p.X,p.p.Y,p.p.Z)
                    return
                end
            end
        end
        local components={}
        for _,c in ipairs(sc.ism[p.mesh] or {})do
            if live(c) and live(c.StaticMesh) then
                local lease=common.lease(c)
                if lease then
                    local indices={}
                    for _,i in ipairs(c:GetInstancesOverlappingSphere(p.p,100,true))do indices[#indices+1]=i:get() end
                    components[#components+1]={lease=lease,indices=indices}
                end
            end
        end
        work={job=p,components=components,component=1,index=1}
    end
    local w=work;local start=os.clock();local calls=0
    while w.component<=#w.components and calls<64 and os.clock()-start<0.002 do
        local entry=w.components[w.component];local c=common.resolve(entry.lease)
        if live(c) and w.index<=#entry.indices then
            local idx=entry.indices[w.index]
            local xf={};local ok=c:GetInstanceTransform(idx,xf,true);calls=calls+1
            if ok and close(xf.Translation,w.job.p) then
                -- Do what the host's game did: swap the instance into its crash actor (it falls), break that next pass.
                if not w.job.swapped and swapInstance(c,idx,xf)then
                    common.log('PT|foliage swapped instance %.1f %.1f %.1f',w.job.p.X,w.job.p.Y,w.job.p.Z)
                    w.job.swapped=true;w.job.tries=0;local j=w.job;scan.t=-10 -- the new crash actor is not in the cache yet
                    table.insert(pending,1,j);work=nil;return -- next tick: a far-away swapped actor deswaps itself within a second
                end
                if c:RemoveInstance(idx) then
                    common.log('PT|foliage applied instance %.1f %.1f %.1f',w.job.p.X,w.job.p.Y,w.job.p.Z)
                    work=nil;return
                end
            end
            w.index=w.index+1
        else w.component=w.component+1;w.index=1 end
    end
    if w.component>#w.components then
        -- shortcut: retry streamed-out foliage for five minutes; increase only with a streaming regression.
        w.job.tries=(w.job.tries or 0)+1
        if w.job.tries<(w.job.swapped and 10 or 300) then common.defer(1000,function()pending[#pending+1]=w.job end)end
        work=nil
    end
end)
-- A saved host world can already lack foliage before any break observer runs.
local presence,readyAt=nil,0
local lastPresence -- see g.foliage.presence below
RegisterLoadMapPreHook(function()presence=nil;lastPresence=nil;readyAt=os.clock()+5 end)
local function vegetation(mesh)
    return mesh and mesh:find('^/Game/') and (mesh:find('/Trees/',1,true)or mesh:find('/Shrubs/',1,true))
end
local function inside(p,c,r)return(p.X-c.X)^2+(p.Y-c.Y)^2+(p.Z-c.Z)^2<r*r end
local function finite(v)return v and v==v and math.abs(v)<1e8 end
-- lastPresence: the host resends the same rows every second while the car stands: rebuilding the component list each time
-- (FindAllOf + GetWorld) was the guest's crash site in two soaks (AV in prepare_to_handle, 20261117-122320, -161732)
net.on('g.foliage.presence',function(_,data)
    if common.netMode()~='client' or not net.hostSupports('foliage-state')or #data>30000 then return end
    if data==lastPresence and os.getenv('PT_MUTATE')~='presenceeach' then return end
    lastPresence=data
    local header,body=data:match('^([^\n]+)\n(.*)$');if not header then return end
    local epoch,x,y,z,r=header:match('^([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)$')
    x,y,z,r=tonumber(x),tonumber(y),tonumber(z),tonumber(r)
    if epoch~=net.worldToken()or not finite(x)or not finite(y)or not finite(z)or not r or r~=r or r<100 or r>2500 then return end
    local groups,n,total={},0,0
    for row in body:gmatch('[^\n]+')do
        local mesh,points=row:match('^([^|]+)|(.*)$')
        if not vegetation(mesh)or #mesh>512 or groups[mesh]then return end
        n=n+1;if n>256 then return end
        local list={};groups[mesh]=list
        for point in points:gmatch('[^;]+')do
            local a,b,c=point:match('^([^,]+),([^,]+),([^,]+)$');a,b,c=tonumber(a),tonumber(b),tonumber(c)
            if not finite(a)or not finite(b)or not finite(c)then return end
            total=total+1;if total>2048 then return end
            list[#list+1]={X=a,Y=b,Z=c}
        end
    end
    presence={p={X=x,Y=y,Z=z},r=r,groups=groups,components=nil,i=1}
end)
LoopInGameThreadWithDelay(1000,function()
    if common.netMode()~='listen' or os.clock()<readyAt or os.getenv('PT_MUTATE')=='nofoliagepresence'then return end
    local guests={}
    for _,pc in ipairs(net.guests())do if net.peerSupports(pc,'foliage-state')and net.lifecycle(pc)=='active'then guests[#guests+1]=pc end end
    if #guests==0 then return end
    local cm=FindFirstOf('BP_CarManager_C');local car=live(cm)and cm.NewCarActor
    if not live(car)then return end
    local center,radius=car:K2_GetActorLocation(),2000
    local groups={}
    local function include(mesh,p)
        if not vegetation(mesh)then return end
        groups[mesh]=groups[mesh]or{}
        if p and inside(p,center,radius)then groups[mesh][#groups[mesh]+1]=string.format('%.1f,%.1f,%.1f',p.X,p.Y,p.Z)end
    end
    for _,c in ipairs(FindAllOf('FoliageInstancedStaticMeshComponent')or{})do
        if inWorld(c)and live(c.StaticMesh)then
            local mesh=path(c.StaticMesh);include(mesh)
            if vegetation(mesh)then for _,i in ipairs(c:GetInstancesOverlappingSphere(center,radius,true))do
                local xf={};if c:GetInstanceTransform(i:get(),xf,true)then include(mesh,xf.Translation)end
            end end
        end
    end
    for _,a in ipairs(FindAllOf('BP_Crash_Complex_Foliage_Base_C')or{})do
        if live(a)and live(a.BaseMesh)and live(a.BaseMesh.StaticMesh)then
            -- Preview actors supply mesh names only, never world instances at the origin.
            include(path(a.BaseMesh.StaticMesh))
            if inWorld(a)and not a.IsBroken then local s=source(a);include(s.mesh,s.p)end
        end
    end
    local rows={string.format('%s|%.1f|%.1f|%.1f|%d',net.worldToken(),center.X,center.Y,center.Z,radius)}
    for mesh,points in pairs(groups)do rows[#rows+1]=mesh..'|'..table.concat(points,';')end
    local data=table.concat(rows,'\n');if #data>30000 or #rows>257 then return end
    for _,pc in ipairs(guests)do net.toGuest(pc,'g.foliage.presence',data)end
end)
LoopInGameThreadWithDelay(16,function()
    local w=presence
    if common.netMode()~='client' or not w then return end
    local function missing(mesh,p)
        local list=w.groups[mesh]
        if not list or not inside(p,w.p,w.r-5)then return false end
        for _,q in ipairs(list)do if close(p,q)then return false end end
        return true
    end
    if not w.components then
        w.components={}
        for _,c in ipairs(FindAllOf('FoliageInstancedStaticMeshComponent')or{})do
            if inWorld(c)and live(c.StaticMesh)and w.groups[path(c.StaticMesh)]then w.components[#w.components+1]=common.lease(c)end
        end
        for _,a in ipairs(FindAllOf('BP_Crash_Complex_Foliage_Base_C')or{})do
            if inWorld(a)and not a.IsBroken and live(a.BaseMesh)and live(a.BaseMesh.StaticMesh)then
                local s=source(a);if missing(s.mesh,s.p)then
                    M.suppress(function()a:ComplexBreak({X=0,Y=0,Z=0},a.BaseMesh)end)
                    common.log('PT|foliage saved actor removed %.1f %.1f %.1f',s.p.X,s.p.Y,s.p.Z)
                end
            end
        end
    end
    local start,removed=os.clock(),0
    while w.i<=#w.components and os.clock()-start<0.002 do
        local c=common.resolve(w.components[w.i]);local done=true
        if live(c)and live(c.StaticMesh)then
            local mesh=path(c.StaticMesh);local indices={}
            for _,i in ipairs(c:GetInstancesOverlappingSphere(w.p,w.r,true))do indices[#indices+1]=i:get()end
            table.sort(indices,function(a,b)return a>b end)
            for _,i in ipairs(indices)do
                local xf={}
                if c:GetInstanceTransform(i,xf,true)and missing(mesh,xf.Translation)and c:RemoveInstance(i)then
                    removed=removed+1
                    common.log('PT|foliage saved instance removed %.1f %.1f %.1f',xf.Translation.X,xf.Translation.Y,xf.Translation.Z)
                    if removed>=8 then done=false;break end
                end
            end
        end
        if done then w.i=w.i+1 end
    end
    if w.i>#w.components then presence=nil end
end)
return M
