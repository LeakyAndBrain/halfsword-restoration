-- Brain Map Audio 1.0.0: additive, map-scoped native sound playback.
-- Every UObject operation runs on the game thread. Async work only queues one tick.
local Helpers = require("UEHelpers")
local Policy = require("policy")
local Config = Policy.validate(require("config"))
local S = { world = nil, world_id = nil, map = nil, ticks = 0, scans = 0,
    slots = {}, suppressed = {}, epoch = 0, pending = false, travelling = false,
    enabled = Config.enabled, command = nil, last_error = nil, failed_ticks = 0 }

local function log(message) print("[BrainMapAudio] " .. message .. "\n") end
local function valid(obj)
    if obj == nil then return false end
    local ok, yes = pcall(function() return obj:IsValid() end)
    return ok and yes == true
end
local function full(obj)
    if not valid(obj) then return "" end
    local ok, value = pcall(function() return obj:GetFullName() end)
    return ok and value or ""
end
local function identity(obj)
    local ok, addr = pcall(function() return obj:GetAddress() end)
    return ok and tostring(addr) or full(obj)
end
local function asset_path(obj)
    return full(obj):match("^[^ ]+ (.+)$") or ""
end
local function playing(component)
    if not valid(component) then return false end
    local ok, yes = pcall(function() return component:IsPlaying() end)
    return ok and yes == true
end
local function current_world()
    local viewport = Helpers.GetGameViewportClient()
    if valid(viewport) then
        local world = viewport:GetWorld()
        if valid(world) then return world end
    end
    local world = Helpers.GetWorld()
    return valid(world) and world or nil
end
local function destroy(component)
    if valid(component) then
        pcall(function() component:Stop() end)
        pcall(function() component:K2_DestroyComponent(component) end)
    end
end
local function clear(restore)
    for _, slot in pairs(S.slots) do
        if slot.owned then destroy(slot.component) end
    end
    if restore then
        for _, row in pairs(S.suppressed) do
            if valid(row.component) and not playing(row.component) then
                pcall(function() row.component:Play(0.0) end)
            end
        end
    end
    S.slots, S.suppressed = {}, {}
end
local function same_world(component)
    local ok, world = pcall(function() return component:GetWorld() end)
    return ok and valid(world) and identity(world) == S.world_id
end
local function snapshot()
    local rows = {}
    -- Scanned only during the first few settled ticks of a configured map.
    for _, component in ipairs(FindAllOf("AudioComponent") or {}) do
        if valid(component) and same_world(component) then
            local ok, sound = pcall(function() return component.Sound end)
            if ok and valid(sound) then
                rows[#rows + 1] = { id = identity(component), component = component,
                    asset = asset_path(sound), playing = playing(component) }
            end
        end
    end
    return rows
end
local function import_sound(world, path)
    -- Same engine ImportText technique used by the installed map loader's asset holders.
    -- A world-owned temporary actor holds the sound until the playback component owns it.
    local class = StaticFindObject("/Script/Engine.AmbientSound")
    if not valid(class) then return nil, nil, "AmbientSound class unavailable" end
    local actor = world:SpawnActor(class, { X = 0.0, Y = 0.0, Z = -100000.0 },
        { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 })
    if not valid(actor) then return nil, nil, "sound holder could not spawn" end
    local ok, sound = pcall(function()
        local component = actor.AudioComponent
        component:Stop()
        local property
        -- Sound is declared on UAudioComponent itself, rather than its superclass.
        component:GetClass():ForEachProperty(function(p)
            if p:GetFName():ToString() == "Sound" then property = p return true end
        end)
        assert(property, "AudioComponent.Sound property unavailable")
        local ptr = property:ContainerPtrToValuePtr(component, 0)
        property:ImportText('"' .. path .. '"', ptr, 0, component)
        return component.Sound
    end)
    if ok and valid(sound) then return sound, actor end
    pcall(function() actor:K2_DestroyActor() end)
    return nil, nil, tostring(sound)
end
local function spawn(spec)
    local sound, holder, err = import_sound(S.world, spec.asset)
    if not sound then return nil, err end
    local component
    local ok, reason = pcall(function()
        local statics = Helpers.GetGameplayStatics()
        assert(valid(statics), "GameplayStatics unavailable")
        component = statics:CreateSound2D(S.world, sound, spec.volume, 1.0, 0.0,
            CreateInvalidObject(), false, false)
        assert(valid(component), "CreateSound2D returned no component")
        -- Native cues keep their own looping/random selection and SC_Music routing.
        -- FadeVolumeLevel is a fraction of the component's calculated volume.
        component:FadeIn(Config.fade_seconds, 1.0, 0.0, 0)
        assert(playing(component), "audio component did not start playing")
    end)
    pcall(function() holder:K2_DestroyActor() end)
    if ok then return component end
    destroy(component)
    return nil, tostring(reason)
end
local function suppress(rows)
    for _, row in ipairs(rows) do
        local ok = pcall(function() row.component:Stop() end)
        if ok then S.suppressed[row.id] = row end
    end
end
local function ensure(kind, spec, rows)
    local slot = S.slots[kind]
    if not slot then slot = { attempts = 0 }; S.slots[kind] = slot end
    local own_id = valid(slot.component) and identity(slot.component) or nil
    local native, other = Policy.action(kind, spec, rows, own_id)
    if native then
        if slot.owned then destroy(slot.component) end
        slot.component, slot.owned, slot.adopted = native.component, false, true
        slot.attempts = 0
        if kind == "music" then suppress(other) end
        return
    end
    if valid(slot.component) and playing(slot.component) then
        if kind == "music" then suppress(other) end
        return
    end
    if slot.adopted then
        -- Native actors own their lifecycle. Never restart their sounds after the game stops them.
        return
    end
    if valid(slot.component) and slot.owned then
        -- Raw ambience waves can be finite; restart only our own component on completion.
        local ok = pcall(function()
            slot.component:FadeIn(Config.fade_seconds, 1.0, 0.0, 0)
            assert(playing(slot.component), "audio component did not restart")
        end)
        if ok then return end
        destroy(slot.component)
        slot.component = nil
    end
    if slot.attempts >= Config.attempts then return end
    slot.attempts = slot.attempts + 1
    local component, err = spawn(spec)
    if valid(component) then
        slot.component, slot.owned, slot.adopted = component, true, false
        log(kind .. " started: " .. spec.asset)
        if kind == "music" then suppress(other) end
    else
        log(kind .. " unavailable (" .. slot.attempts .. "/" .. Config.attempts .. "): " .. tostring(err))
    end
end
local function tick()
    if S.command then
        local command = S.command; S.command = nil
        if command == "off" then S.enabled = false; clear(true); log("Disabled; original stopped music restored.")
        elseif command == "on" then S.enabled = true; S.ticks = 0; S.scans = 0; log("Enabled.") end
    end
    if S.travelling then return end
    local world = current_world()
    if not valid(world) then return end
    local id = identity(world)
    if id ~= S.world_id then
        clear(false)
        S.world, S.world_id = world, id
        S.map = Config.maps[Policy.package(full(world))]
        S.ticks, S.scans = 0, 0
        S.last_error, S.failed_ticks = nil, 0
        if S.map then log("Map: " .. S.map.name) end
    end
    if not S.enabled or not S.map or (not S.map.music and not S.map.ambience) then return end
    S.ticks = S.ticks + 1
    if S.ticks <= Config.settle_ticks then return end
    local rows = {}
    if S.scans < Config.scan_passes then rows = snapshot(); S.scans = S.scans + 1 end
    for _, kind in ipairs({ "music", "ambience" }) do
        if S.map[kind] then ensure(kind, S.map[kind], rows) end
    end
end

local function protect(fn)
    local ok, err = xpcall(fn, debug.traceback)
    if not ok then
        S.failed_ticks = S.failed_ticks + 1
        local message = tostring(err)
        if message ~= S.last_error then log("Error: " .. message); S.last_error = message end
        if S.failed_ticks >= 3 then
            clear(true); S.enabled = false
            log("Disabled after repeated runtime errors; use brainmusic status to inspect.")
        end
    end
end

-- The pre-hook invalidates queued work before level destruction. No native sounds
-- are restarted while leaving; the outgoing world's normal destruction owns those.
pcall(RegisterLoadMapPreHook, function()
    S.travelling = true; S.epoch = S.epoch + 1
    protect(function() clear(false) end)
    S.world, S.world_id, S.map = nil, nil, nil
end)
pcall(RegisterLoadMapPostHook, function()
    S.travelling = false; S.ticks, S.scans = 0, 0
end)

local timer_ok, timer_err = pcall(LoopAsync, Config.poll_ms, function()
    if S.pending then return false end
    S.pending = true
    local epoch = S.epoch
    local ok, err = pcall(ExecuteInGameThread, function()
        S.pending = false
        if epoch == S.epoch then protect(tick) end
    end)
    if not ok then
        S.pending = false
        if tostring(err) ~= S.last_error then log("Scheduler error: " .. tostring(err)); S.last_error = tostring(err) end
    end
    return false
end)
if not timer_ok then log("Timer unavailable: " .. tostring(timer_err)) end

pcall(RegisterConsoleCommandHandler, "brainmusic", function(_, params, ar)
    local command = params and params[1] or "status"
    if command == "off" or command == "on" then S.command = command
    else
        local text = "v1.0.0 | " .. (S.enabled and "enabled" or "disabled") .. " | "
            .. (S.map and S.map.name or "unmanaged map")
        for _, kind in ipairs({ "music", "ambience" }) do
            local slot = S.slots[kind]
            if slot then text = text .. " | " .. kind .. ": " .. (slot.owned and "mod" or slot.adopted and "native" or "pending/failed") end
        end
        if S.last_error then text = text .. " | " .. S.last_error end
        log(text)
        if ar then pcall(function() ar:Log(text) end) end
    end
    return true
end)
log("v1.0.0 ready. Applies on map entry. Console: brainmusic status / off / on")
