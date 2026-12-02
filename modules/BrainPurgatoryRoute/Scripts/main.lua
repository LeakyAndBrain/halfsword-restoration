local UE = require("UEHelpers")
local director_class = "/Game/Blueprints/Procedural/BP_Procedural_Dungeon_Director.BP_Procedural_Dungeon_Director_C"
local spawn_event = director_class .. ":Check Purgatory Spawner"
local treasury_map = "Map_Procedural_Block_Test_Module_Treasury_1"
local epoch, hook_id, settled = 0, nil, nil
local attempts = 16
local marker_offset = { X = -54.240932, Y = -6.756537, Z = -536.472151 }
local marker_yaw = -13.4375
local landing_offsets = {{-100,200},{-100,300},{-50,350}}
local landing_radii = {85,145,210,240}

local function log(message)
    print("[BrainPurgatoryRoute] " .. message .. "\n")
end

local function valid(object)
    return object ~= nil and object:IsValid()
end

local function pos(v)
    if not v then return nil end
    local x, y, z = v.X, v.Y, v.Z
    for _, value in ipairs({x or math.huge, y or math.huge, z or math.huge}) do
        if type(value) ~= "number" or value ~= value or math.abs(value) > 1e7 then return nil end
    end
    return { X = x, Y = y, Z = z }
end

local function xy_distance(a, b)
    return math.sqrt((a.X - b.X)^2 + (a.Y - b.Y)^2)
end

local function matches_world(actor, world)
    if not valid(actor) then return false end
    local own_world = actor:GetWorld()
    return valid(own_world) and own_world:GetAddress() == world:GetAddress()
end

local function state()
    local gi, world = UE.GetGameInstance(), UE.GetWorld()
    if not valid(gi) or not valid(world) or not world:GetFullName():find("Map_Procedural_Block_Test_Main", 1, true) then
        return nil
    end
    if gi["Current Game Mode enum"] ~= 5 or gi["Current Play Mode"] ~= 0 then return nil end
    return world, gi
end

local function has_owed_souls(world, gi)
    local opponents = gi["Dead Opponents"]
    if not opponents then return nil end
    local count = opponents:GetArrayNum()
    if type(count) ~= "number" or count < 0 then return nil end
    if count > 0 then return true end
    -- The director spends a roster entry as soon as its revenant spawns.
    for _, remnant in ipairs(FindAllOf("Willie_BP_Zombie_C") or {}) do
        if matches_world(remnant, world) and remnant.DED == false then return true end
    end
    return false
end

local function world_marker(world)
    for _, actor in ipairs(FindAllOf("BP_SpawnerPoint_Willies_C") or {}) do
        if matches_world(actor, world) and actor:GetFName():ToString() == "BP_SpawnerPoint_Willies_C_31"
            and actor:GetFullName():find(treasury_map, 1, true) then
            local p, r = pos(actor:K2_GetActorLocation()), actor:K2_GetActorRotation()
            if p and r and type(r.Yaw) == "number" then return p, r.Yaw end
        end
    end
    -- The arena markers may have been purged before spawn. In that case
    -- read the instantiated room's Origin Point and transform the same marker.
    for _, room in ipairs(FindAllOf("BP_Procedural_Block_Sepulchre_C") or {}) do
        if matches_world(room, world) and room["Is Entrance?"] == true and room.Generation == 0 then
            local t = room["Origin Point"]
            local origin = t and pos(t.Translation)
            local q, scale = t and t.Rotation, t and t.Scale3D
            if origin and q and scale and scale.X == 1 and scale.Y == 1 and scale.Z == 1
                and type(q.Z) == "number" and type(q.W) == "number"
                and math.abs(q.X) < 0.001 and math.abs(q.Y) < 0.001
                and math.abs(q.Z*q.Z + q.W*q.W - 1) < 0.001 then
                local yaw = 2 * math.atan(q.Z, q.W)
                local c, s = math.cos(yaw), math.sin(yaw)
                return { X = origin.X + c*marker_offset.X - s*marker_offset.Y,
                         Y = origin.Y + s*marker_offset.X + c*marker_offset.Y,
                         Z = origin.Z + marker_offset.Z }, math.deg(yaw) + marker_yaw
            end
        end
    end
    return nil
end

local function route(world, from, stock, pawn)
    local nav = StaticFindObject("/Script/NavigationSystem.Default__NavigationSystemV1")
    if not valid(nav) then return nil, "navigation unavailable" end
    local path = nav:FindPathToLocationSynchronously(world, from, stock, pawn, nil)
    if not valid(path) or path:IsPartial() ~= false then return nil, "no complete navigation path" end
    local length = path:GetPathLength()
    if type(length) ~= "number" or length ~= length or length < 700 or length > 18000 then
        return nil, "navigation path length outside range"
    end
    local points = path.PathPoints
    local n = points and points:GetArrayNum() or 0
    if n < 2 or n > 256 then return nil, "navigation endpoints unavailable" end
    local first, last, forward
    points:ForEach(function(_, item)
        local p = pos(item:get())
        if not first then first = p
        elseif not forward and p and xy_distance(p, first)>75 then forward=p end
        last = p
    end)
    if not first or not last or xy_distance(first, from) > 90 or xy_distance(last, stock) > 120
        or math.abs(first.Z - from.Z) > 130 or math.abs(last.Z - stock.Z) > 180 then
        return nil, "navigation projected to another floor or corridor"
    end
    if xy_distance(first, from)>24 then return nil, "resolved path starts outside the safe floor" end
    local lift = math.max(55, math.min(100, stock.Z - last.Z))
    local heading = forward and math.deg(math.atan(forward.Y-first.Y,forward.X-first.X))
    return { X = first.X, Y = first.Y, Z = first.Z + lift }, length, heading
end

-- This function is inserted inside the route script after its nav helpers.
local function relocate_body(pawn, stock, deep, yaw)
    local mesh = pawn.Mesh
    if not valid(mesh) then return false, "player mesh unavailable" end
    local pelvis_name = FName("pelvis")
    local pelvis_before = pos(mesh:GetSocketLocation(pelvis_name))
    if not pelvis_before or xy_distance(stock, pelvis_before) > 160 or math.abs(stock.Z-pelvis_before.Z) > 160 then
        return false, "player body is outside its spawn pose"
    end
    local old = pawn:K2_GetActorRotation()
    local rotation = { Pitch=old.Pitch, Yaw=old.Yaw, Roll=old.Roll }
    if pawn:K2_TeleportTo(deep, { Pitch=0, Yaw=yaw, Roll=0 }) ~= true then
        return false, "engine rejected the deep placement"
    end

    local target_pelvis
    local moved, reason = pcall(function()
        local arrival = pos(pawn:K2_GetActorLocation())
        if not arrival or xy_distance(arrival, deep) > 100 or math.abs(arrival.Z-deep.Z) > 120 then
            error("engine adjusted the arrival outside the lower landing")
        end
        local pelvis = pos(mesh:GetSocketLocation(pelvis_name))
        if not pelvis then error("player body position unavailable after the move") end
        target_pelvis = { X=pelvis_before.X+arrival.X-stock.X,
                          Y=pelvis_before.Y+arrival.Y-stock.Y,
                          Z=pelvis_before.Z+arrival.Z-stock.Z }
        if xy_distance(pelvis, target_pelvis) > 65 or math.abs(pelvis.Z-target_pelvis.Z) > 65 then
            local delta = { X=target_pelvis.X-pelvis.X, Y=target_pelvis.Y-pelvis.Y, Z=target_pelvis.Z-pelvis.Z }
            mesh:K2_AddWorldOffset(delta, false, {}, true)
            pelvis = pos(mesh:GetSocketLocation(pelvis_name))
        end
        if not pelvis or xy_distance(pelvis, target_pelvis) > 70 or math.abs(pelvis.Z-target_pelvis.Z) > 70 then
            error("simulated player body did not follow the pawn")
        end
    end)
    if moved then return true end

    -- Restore both parts of the same sleeping pawn if a move fails readback.
    pawn:K2_SetActorLocationAndRotation(stock, rotation, false, {}, true)
    local pelvis = pos(mesh:GetSocketLocation(pelvis_name))
    if pelvis and (xy_distance(pelvis, pelvis_before) > 65 or math.abs(pelvis.Z-pelvis_before.Z) > 65) then
        mesh:K2_AddWorldOffset({ X=pelvis_before.X-pelvis.X, Y=pelvis_before.Y-pelvis.Y,
                                Z=pelvis_before.Z-pelvis.Z }, false, {}, true)
    end
    return false, tostring(reason)
end

local function safe_landing(world, pawn, marker, yaw)
    local nav = StaticFindObject("/Script/NavigationSystem.Default__NavigationSystemV1")
    local trace = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    if not valid(nav) or not valid(trace) then return nil end
    local color = {R=0,G=0,B=0,A=0}
    local ignored = {pawn}
    local extent = {X=24,Y=24,Z=110}
    local world_yaw = math.rad(yaw - marker_yaw)
    local function translated(x,y)
        return {X=marker.X+x*math.cos(world_yaw)-y*math.sin(world_yaw),
                Y=marker.Y+x*math.sin(world_yaw)+y*math.cos(world_yaw),Z=marker.Z}
    end
    local function project(p)
        local out = {}
        if nav:K2_ProjectPointToNavigation(world,p,out,nil,nil,extent) ~= true then return nil end
        local q = pos(out.ProjectedLocation or out)
        if q and xy_distance(q,p)<=24 and math.abs(q.Z-p.Z)<110 then return q end
    end
    local function ray(x,y,top,bottom,out)
        return trace:LineTraceSingle(world,{X=x,Y=y,Z=top},{X=x,Y=y,Z=bottom},
                                     0,false,ignored,0,out,true,color,color,0)
    end
    local function floor(p)
        local out = {}
        if ray(p.X,p.Y,p.Z+105,p.Z-95,out) ~= true then return nil end
        local hit = out.OutHit or out
        local at = pos(hit.ImpactPoint)
        if at and math.abs(at.Z-p.Z)<=45 then return at.Z end
    end
    local function drop_clearance(p,z)
        -- The sleeping capsule and physics body can move over a meter during
        -- wake-up. Test more than the immediate spawn footprint.
        for _, radius in ipairs(landing_radii) do
            for k=0,15 do
                local angle=k*math.pi/8
                local x,y=p.X+radius*math.cos(angle),p.Y+radius*math.sin(angle)
                local out={}
                if ray(x,y,z+95,z-70,out)~=true then return false end
                local at=pos((out.OutHit or out).ImpactPoint)
                if not at or at.Z<z-65 then return false end
            end
        end
        return true
    end
    -- The offsets are on the same lower platform, farther inland.
    for _, offset in ipairs(landing_offsets) do
        local p = project(translated(offset[1],offset[2]))
        local z = p and floor(p)
        if z and ray(p.X,p.Y,z+85,z+215,{})==false and drop_clearance(p,z) then
            return p,z
        end
    end
end

local function light_landing(world, deep, ground)
    local candle_class = StaticFindObject("/Game/Assets/Props/Lights/Blueprints/BP_CandleLight.BP_CandleLight_C")
    if not valid(candle_class) then return nil, "the native candle class is not ready" end
    local candle = world:SpawnActor(candle_class,{X=deep.X,Y=deep.Y,Z=ground+210},{Pitch=0,Yaw=0,Roll=0})
    if not valid(candle) then return nil, "could not spawn the landing light" end
    local ok, reason = pcall(function()
        local light = candle.PointLight
        if not valid(light) then error("native candle has no light component") end
        candle["Light Inensity"] = 650
        light:SetIntensity(500)
        light:SetAttenuationRadius(450)
        if math.abs(light.AttenuationRadius-450)>1 or light.Intensity<=0 then error("light settings did not apply") end
    end)
    if not ok then candle:K2_DestroyActor(); return nil,tostring(reason) end
    return candle
end


local function try_entry()
    local world, gi = state()
    if not world then return true, "outside progression Purgatory" end
    local burdened = has_owed_souls(world, gi)
    if burdened == nil then return true, "sin roster unavailable" end
    if not burdened then return true, "no sins on the roster and no active revenants" end
    local pawn = UE.GetPlayer()
    if not matches_world(pawn, world) or pawn.Player ~= true then return false, "waiting for stock pawn" end
    local key = pawn:GetAddress()
    if settled == key then return true, "already checked this spawn" end
    if pawn.DED == true or pawn.Asleep ~= true then return true, "stock pawn is no longer asleep" end
    local stock, marker, yaw = pos(pawn:K2_GetActorLocation())
    marker, yaw = world_marker(world)
    if not stock or not marker then return false, "waiting for the loaded Sepulchre marker" end
    local gap = xy_distance(stock, marker)
    local height = math.abs(stock.Z - marker.Z)
    if gap * gap + height * height < 500 * 500 or gap > 6500 or height > 2100 then
        return true, "stock spawn and marker are outside the permitted range"
    end
    local site, ground = safe_landing(world,pawn,marker,yaw)
    if not site then return false, "no lower landing passed the wider drop check" end
    local deep, length, heading = route(world, site, stock, pawn)
    if not deep then return false, length end
    local candle, why = light_landing(world,deep,ground)
    if not candle then return false, why end
    settled = key  -- Never repeat a move for the same body, including on teleport failure.
    local moved, failure = relocate_body(pawn, stock, deep, heading or yaw)
    if moved then
        log(string.format("Moved the pawn and body to the lit lower landing (%.0f, %.0f, %.0f). Floor %.0f; drop check to %d cm; return path %.0f cm.",
                          deep.X,deep.Y,deep.Z,ground,landing_radii[#landing_radii],length))
    else
        candle:K2_DestroyActor()
        log("Kept stock placement: " .. failure)
    end
    return true, "entry checked"
end

local sequence = 0
local function schedule()
    sequence = sequence + 1
    local token, world_epoch = sequence, epoch
    local function step(n)
        if token ~= sequence or epoch ~= world_epoch then return end
        local ok, stop, reason = pcall(try_entry)
        if not ok then
            log("Route check failed; kept stock spawn: " .. tostring(stop))
        elseif stop then
            if reason ~= "outside progression Purgatory" and reason ~= "entry checked" and reason ~= "already checked this spawn" then
                log("Kept stock spawn: " .. reason)
            end
        elseif n < attempts then
            ExecuteInGameThreadWithDelay(250, function() step(n + 1) end)
        else
            log("Kept stock spawn: " .. tostring(reason))
        end
    end
    ExecuteInGameThreadWithDelay(250, function() step(1) end)
end

local function bind()
    local fn = StaticFindObject(spawn_event)
    if not valid(fn) or fn:GetAddress() == hook_id then return end
    local pre, post = RegisterHook("Function " .. spawn_event, schedule)
    if type(pre) == "number" and type(post) == "number" then hook_id = fn:GetAddress() end
end

local function guarded_bind()
    local ok, err = pcall(bind)
    if not ok then log("Could not hook the Purgatory spawn event: " .. tostring(err)) end
end
NotifyOnNewObject(director_class, function() ExecuteInGameThread(guarded_bind) end)
RegisterLoadMapPostHook(function()
    epoch, settled = epoch + 1, nil
    ExecuteInGameThread(guarded_bind)
    schedule()
end)
ExecuteInGameThread(guarded_bind)
log("Loaded. Stock spawn remains the fallback.")

-- Scope gate polling to the active Sepulchre streaming instance.
do
local UE = require("UEHelpers")
local root_map = "/Game/Maps/Test/ProceduralBlocksTest/Map_Procedural_Block_Test_Main."
local level_pattern = "^/Game/Maps/Test/ProceduralBlocksTest/Logic/Map_Procedural_Block_Test_Module_Treasury_1_Arena_Logic_LevelInstance_%d+$"
local class = "BP_Plug_Corridor_Rubble_C"
local cleared, epoch = {}, 0
local function valid(object) return object and object:IsValid() end
local function log(line) print("[SepulchreGates] " .. line .. "\n") end

local function entrance_level(world)
    if not world:GetFullName():find(root_map, 1, true) then return nil end
    local package
    for _, room in ipairs(FindAllOf("BP_Procedural_Block_Sepulchre_C") or {}) do
        if valid(room) and room["Is Entrance?"] == true and room.Generation == 0 then
            local owner = room:GetWorld()
            if valid(owner) and owner:GetAddress() == world:GetAddress() then
                if package then return nil end
                local stream = room["My Logic Level"]
                if valid(stream) and stream:IsLevelLoaded() and stream:IsLevelVisible() then
                    local name = stream:GetWorldAssetPackageFName():ToString()
                    if name:match(level_pattern) then package = name end
                end
            end
        end
    end
    return package
end

local function clear(actor, package)
    if not valid(actor) or actor:GetClass():GetFName():ToString() ~= class then return false end
    local number = actor:GetFName():ToString():match("^BP_Plug_Corridor_Rubble_C_(%d+)$")
    if not number or tonumber(number) > 10 then return false end
    local world = actor:GetWorld()
    if not valid(world) or world:GetFullName():match("^World ([^.]+)%.") ~= package then return false end
    local key = actor:GetAddress()
    if cleared[key] then return false end
    -- Streamed rubble can remain instantiated after the destroy request.
    actor:SetActorEnableCollision(false)
    actor:SetActorHiddenInGame(true)
    actor:K2_DestroyActor()
    cleared[key] = true
    return true
end

local function scan()
    local world, gi = state()
    -- Keep the original gates at the coffin for a clean entrant. Retry while
    -- loading, since the roster and its already spawned revenants can arrive separately.
    if not world or has_owed_souls(world, gi) ~= true then return false end
    local package = entrance_level(world)
    if not package then return false end
    local n = 0
    for _, actor in ipairs(FindAllOf(class) or {}) do
        if clear(actor, package) then n = n + 1 end
    end
    if n > 0 then log("Opened " .. n .. " gates in " .. package) end
    return true
end

local function schedule()
    epoch, cleared = epoch + 1, {}
    local token = epoch
    local function tick(n)
        if token ~= epoch then return end
        local ok, ready = pcall(scan)
        if not ok then log("Scan failed: " .. tostring(ready))
        elseif not ready and n < 24 then
            ExecuteWithDelay(250, function() ExecuteInGameThread(function() tick(n+1) end) end)
        end
    end
    ExecuteInGameThread(function() tick(1) end)
end
RegisterLoadMapPostHook(schedule)
schedule()
end

do
-- Keep the native hanging lantern closest to the lower spawn in progression Purgatory.
local UE = require("UEHelpers")
local root_map = "/Game/Maps/Test/ProceduralBlocksTest/Map_Procedural_Block_Test_Main."
local lamp_class = "BP_Weapon_Improv_Lantern_Chain_C"
local fixture_class = "BP_Loot_Lantern_Hanging_C"
local fixture_name = fixture_class .. "_11"
local stream_pattern = "^/Game/Maps/Test/ProceduralBlocksTest/Lighting/Map_Procedural_Block_Test_Module_Treasury_1_Lighting_LevelInstance_%d+$"
local handled = {}
local function valid(object) return object and object:IsValid() end
local function log(line) print("[SepulchreLantern] " .. line .. "\n") end
local function scope()
    local world, gi = UE.GetWorld(), UE.GetGameInstance()
    if not valid(world) or not valid(gi) or not world:GetFullName():find(root_map, 1, true) or
        gi["Current Game Mode enum"] ~= 5 or gi["Current Play Mode"] ~= 0 then return nil end
    return world
end

local function owning_stream(world)
    local stream_package
    for _, room in ipairs(FindAllOf("BP_Procedural_Block_Sepulchre_C") or {}) do
        if valid(room) and room["Is Entrance?"] == true and room.Generation == 0 then
            local owner = room:GetWorld()
            if valid(owner) and owner:GetAddress() == world:GetAddress() then
                if stream_package then return nil end
                local stream = room["My Lighting Level"]
                if valid(stream) then
                    local name = stream:GetWorldAssetPackageFName():ToString()
                    if name:match(stream_pattern) then stream_package = name end
                end
            end
        end
    end
    return stream_package
end

local function tune_lantern(world_address, package, mount, attempt)
    local world = scope()
    if not valid(world) or world:GetAddress() ~= world_address then return end
    local picked
    for _, lamp in ipairs(FindAllOf(lamp_class) or {}) do
        if valid(lamp) then
            local owner, p = lamp:GetWorld(), lamp:K2_GetActorLocation()
            if valid(owner) and (owner:GetAddress() == world_address or owner:GetFullName():match("^World ([^.]+)%.") == package) and
                (p.X-mount.X)^2 + (p.Y-mount.Y)^2 < 85^2 and math.abs(p.Z-mount.Z) < 110 then
                if picked then return end
                picked = lamp
            end
        end
    end
    local part = picked and picked.Light
    local light_actor = valid(part) and part.ChildActor
    if picked and not valid(light_actor) then
        for _, candle in ipairs(FindAllOf("BP_CandleLight_C") or {}) do
            if valid(candle) then
                local ok, parent = pcall(function() return candle:GetParentActor() end)
                if ok and valid(parent) and parent:GetAddress() == picked:GetAddress() then
                    light_actor = candle
                    break
                end
            end
        end
    end
    local light = valid(light_actor) and light_actor.PointLight
    if valid(light) then
        local radius = math.max(900, light.AttenuationRadius)
        light:SetAttenuationRadius(radius)
        if light.AttenuationRadius >= 900 then
            log(string.format("Native chain lantern present at the lower mount; light radius %.0f cm.", light.AttenuationRadius))
        end
    elseif attempt < 12 then
        ExecuteInGameThreadWithDelay(250, function()
            local ok, reason = pcall(tune_lantern, world_address, package, mount, attempt+1)
            if not ok then log("Native lantern light check failed: " .. tostring(reason)) end
        end)
    else
        log("Timed out identifying the native chain lantern at the lower mount.")
    end
end

RegisterLoadMapPostHook(function() handled = {} end)
RegisterBeginPlayPreHook(function(context)
    local ok, reason = pcall(function()
        local actor = context:get()
        if not valid(actor) or actor:GetFName():ToString() ~= fixture_name or
            actor:GetClass():GetFName():ToString() ~= fixture_class then return end
        local world = scope()
        if not valid(world) then return end
        local owner, package = actor:GetWorld(), owning_stream(world)
        if not package or not valid(owner) or owner:GetFullName():match("^World ([^.]+)%.") ~= package then return end
        local key = actor:GetAddress()
        if handled[key] then return end
        handled[key] = true
        local pos = actor:K2_GetActorLocation()
        local mount = { X=pos.X,Y=pos.Y,Z=pos.Z }
        local world_address = world:GetAddress()
        actor["Spawn Chance"] = 1.0
        log("Guaranteed the closest authored hanging lantern at the lower mount.")
        ExecuteInGameThreadWithDelay(100, function()
            local applied, failure = pcall(tune_lantern, world_address, package, mount, 1)
            if not applied then log("Native lantern light check failed: " .. tostring(failure)) end
        end)
    end)
    if not ok then log("Lantern setup failed: " .. tostring(reason)) end
end)
end
