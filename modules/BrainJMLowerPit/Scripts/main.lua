local UE = require("UEHelpers")

local maps = {
    ["/Game/CustomMaps/jmblocks.jmblocks"] = 3,
    ["/Game/CustomMaps/jmblocksalt.jmblocksalt"] = 4,
    ["/Game/CustomMaps/mud.mud"] = 3,
    ["/Game/CustomMaps/octagon.octagon"] = 3,
}
-- Stock Yard and Pit use the same four perimeter brushes. Keep their horizontal
-- bounds and top heights, and cover the space below the original brush bottoms.
local stockPerimeter = {
    {name="south perimeter", x=-3, y=-1150, dx=1103, dy=328, entry=572, deep=572, head=572, stranded=-250, boundary=true},
    {name="north perimeter", x=-3, y=1180, dx=1103, dy=357, entry=572, deep=572, head=572, stranded=-250, boundary=true},
    {name="east perimeter", x=1014, y=-6, dx=194, dy=1473, entry=572, deep=572, head=572, stranded=-250, boundary=true},
    {name="west perimeter", x=-1037, y=-6, dx=194, dy=1473, entry=572, deep=572, head=572, stranded=-250, boundary=true},
}
local arenaFields = {
    ["/Game/Maps/Arenas/Map_Arena_Yard.Map_Arena_Yard"] = stockPerimeter,
    ["/Game/Maps/Arenas/Map_Arena_Slums.Map_Arena_Slums"] = {
        {name="Slums far boundary", x=3055, y=2276, dx=608, dy=2871, entry=1789, deep=1789, head=1789, stranded=570,
            boundary=true},
        -- Arena spawns are above Z 800, while the lower cliff terrain continues outwards.
        {name="Slums cliffs", x=0, y=0, dx=math.huge, dy=math.huge, entry=740, deep=645, head=725, stranded=570},
    },
    ["/Game/Maps/Arenas/Map_Arena_Pit.Map_Arena_Pit"] = {
        -- Use the full lower trigger footprint. The crossing is at Z 0 and the spikes at Z -1028.
        {name="Native Pit", x=-3, y=-33, dx=1103, dy=1116, entry=-185, deep=-465, head=-365, stranded=-465},
        table.unpack(stockPerimeter),
    },
    ["/Game/Mods/Smitor/Maps/Drawbridge/Drawbridge.Drawbridge"] = {
        -- The deck is around Z 1840. Wait until the fighter has cleared the banks and rails.
        {name="Drawbridge ravine", x=0, y=0, dx=math.huge, dy=math.huge, entry=1515, deep=1190, head=1300,
            stranded=1190},
    },
}
-- Depths are in world units. The upper bridge deck is around Z 335–372.
-- The side walkways are at Z 108, so high side spikes also accept a real hit.
local fields = {
    {name="west trench", x=-2030, y=-65, dx=116, dy=400, entry=265, deep=60, hit=260, head=105, stranded=-70},
    {name="east trench", x=2165, y=-65, dx=175, dy=400, entry=265, deep=60, hit=260, head=105, stranded=-70},
    {name="circular pit", x=20, y=985, dx=550, dy=470, entry=320, deep=255, head=325, stranded=185, round=true},
    {name="lower shaft", x=-30, y=-940, dx=275, dy=178, entry=-710, deep=-760, head=-610, stranded=-865},
}
local spikeClassPath = "/Game/Assets/Weapons/Blueprints/Built_Weapons/Trap/BP_Weapon_Trap_Spikes_Pit.BP_Weapon_Trap_Spikes_Pit_C"
local damagePath = "/Game/Character/Blueprints/Willie_BP.Willie_BP_C:Get Damage"
local active, hooked, pelvisName, headName

local function valid(value) return value and value:IsValid() end
local function log(message) print("[BrainJMLowerPit] " .. message .. "\n") end

local function inside(field, position, margin)
    local x = math.abs(position.X - field.x) / (field.dx + margin)
    local y = math.abs(position.Y - field.y) / (field.dy + margin)
    if field.round then return x*x + y*y <= 1 end
    return x <= 1 and y <= 1
end

local function pitAt(state, position, margin)
    for i = 1, state.count do
        local field = state.fields[i]
        if position.Z <= field.entry + 45 and inside(field, position, margin) then return field end
    end
end

local function arenaFight()
    local game = UE.GetGameInstance()
    return valid(game) and game["Current Game Mode enum"] == 1
end

local function holdingEdge(pawn)
    if pawn["Climbing In Air"] == true then return true end
    for _, hand in ipairs({"L", "R"}) do
        if pawn["Grabbed " .. hand] == true then
            local part = pawn["Grab Component " .. hand]
            if valid(part) and (part.Mobility == 0 or part.Mobility == 1) then return true end
        end
    end
    return false
end

local function secureDefeat(pawn, first)
    local match, ai = pawn["HS Game Mode"], pawn.Controller
    if not valid(match) or match["Match Won"] ~= false
        or not valid(ai) or ai["Is Zombie?"] ~= false then return false end
    -- The native rally event checks this flag before it clears surrender and reopens
    -- the loss event's once-per-defeat gate. Use the same lock only for ring-outs.
    if pawn["Give Up 2 (Temp)"] ~= true then pawn["Give Up 2 (Temp)"] = true end
    if ai["My Give Up"] ~= true then ai["My Give Up"] = true end
    local wasActive = pawn["Give Up"] == false
    if wasActive then pawn["Give Up"] = true end
    if first or wasActive then
        -- Native Event Lose Match has a gate. The rally event normally reopens
        -- it, so the call is safe for a prior defeat that is still counted.
        pawn["Event Lose Match"](pawn)
    end
    return true
end

local function updateFighter(state, pawn, record)
    local mesh = pawn.Mesh
    if not valid(mesh) then return end
    local p = mesh:GetSocketLocation(pelvisName)
    if record.ringOut then
        -- A match reset can reuse a pawn. A native unlock back above the arena lip
        -- clears the old record; a reset at the bottom cannot put it back in play.
        if pawn["Give Up 2 (Temp)"] ~= false or p.Z <= record.ringOut.entry + 45 then
            secureDefeat(pawn)
            return
        end
        record.ringOut = nil
    end

    local field = pitAt(state, p, 60)
    local last = record.last
    record.last = {X=p.X,Y=p.Y,Z=p.Z}
    if field ~= record.field or not field or p.Z > field.entry + 45 then
        record.field, record.armed, record.hits, record.samples, record.caught = field, false, false, 0, false
    end
    if not field or not last then return end

    local head = mesh:GetSocketLocation(headName)
    local stranded = p.Z <= field.stranded and head.Z <= field.head
    local outsideArena = field.boundary and head.Z <= field.head and inside(field, head, 0)
    if not stranded and holdingEdge(pawn) then
        record.caught, record.samples, record.hits = true, 0, false
        return
    end
    local descent = last.Z - p.Z
    if record.caught and not stranded and not outsideArena then
        -- Waiting on an edge (including a released grip) cannot count by itself.
        if descent < 12 then return end
        record.caught = false
    end
    if descent >= 8 and last.Z >= field.entry and p.Z < field.entry then record.armed = true end
    if (not record.armed and not stranded and not outsideArena) or not inside(field, p, 0) then
        record.samples = 0
        return
    end

    local settledDeep = p.Z <= field.deep and head.Z <= field.head
    local landedOnSpikes = record.hits and field.hit and p.Z <= field.hit
    if not settledDeep and not landedOnSpikes then record.samples = 0 return end
    if descent < -10 then record.samples = 0 return end
    record.samples = record.samples + 1
    if record.samples >= 3 and secureDefeat(pawn, true) then
        record.ringOut = field
        log(field.name .. " locked a ring-out for " .. tostring(pawn:GetAddress()) .. ".")
    end
end

local function watch(state)
    ExecuteInGameThreadWithDelay(60, function()
        if active ~= state or not valid(state.world) then return end
        if arenaFight() then
            local seen = {}
            for _, pawn in ipairs(FindAllOf("Willie_BP_C") or {}) do
                if valid(pawn) and pawn.Player == false and pawn.DED == false and pawn.Health > 0
                    and pawn:GetWorld():GetAddress() == state.address then
                    local address = pawn:GetAddress()
                    local record = state.fighters[address]
                    if not record or record.pawn ~= pawn then
                        record = {pawn=pawn}
                        state.fighters[address] = record
                    end
                    seen[address] = true
                    local ok, err = pcall(updateFighter, state, pawn, record)
                    if not ok and state.error ~= err then state.error = err; log("Field check failed: " .. tostring(err)) end
                end
            end
            for address in pairs(state.fighters) do
                if not seen[address] then state.fighters[address] = nil end
            end
        elseif next(state.fighters) then
            state.fighters = {}
        end
        watch(state)
    end)
end

local function recordSpikeHit(pawn, hitBy)
    local state = active
    if not state or not state.spikeClass or not valid(pawn) or pawn.Player ~= false
        or pawn:GetWorld():GetAddress() ~= state.address then return end
    local record = state.fighters[pawn:GetAddress()]
    if not record or not record.armed or not record.field.hit or record.ringOut or holdingEdge(pawn) then return end
    local component = hitBy:get()
    local trap = valid(component) and component:GetOwner()
    if valid(trap) and trap:IsA(state.spikeClass)
        and trap:GetWorld():GetAddress() == state.address
        and inside(record.field, trap:K2_GetActorLocation(), 0) then
        record.hits = true
    end
end

local function installDamageHook()
    local fn = StaticFindObject(damagePath)
    assert(valid(fn), "Willie damage event is unavailable")
    if hooked == fn:GetAddress() then return end
    local id = RegisterHook("Function " .. damagePath, function(context, ...)
        if not active or select("#", ...) ~= 19 then return end
        -- Reflected parameter 13 is the component that hit this fighter.
        local ok, err = pcall(recordSpikeHit, context:get(), select(13, ...))
        if not ok and active and active.error ~= err then active.error = err; log("Spike check failed: " .. tostring(err)) end
    end)
    assert(type(id) == "number", "Could not register the spike-hit hook")
    hooked = fn:GetAddress()
end

RegisterLoadMapPostHook(function(_, param)
    active = nil
    local world = param:get()
    if not valid(world) then return end
    local map = world:GetFullName():match("^%S+ (.+)$")
    local groundFalls = arenaFields[map]
    local count = groundFalls and #groundFalls or maps[map]
    if not count then return end
    pelvisName, headName = FName("pelvis"), FName("head")
    active = {world=world, address=world:GetAddress(), count=count, fighters={}, fields=groundFalls or fields}
    if not groundFalls then
        local class = StaticFindObject(spikeClassPath)
        active.spikeClass = valid(class) and class
        local ok, err = pcall(installDamageHook)
        if not ok then log("Spike hook failed: " .. tostring(err)) end
    end
    log(tostring(count) .. " fall-out fields ready for " .. map .. ".")
    watch(active)
end)
