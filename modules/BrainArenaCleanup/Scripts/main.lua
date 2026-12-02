local UE = require("UEHelpers")
local fadePath = "/Script/Engine.DecalComponent:SetFadeOut"
local materialRoot = "/Game/Effects/Blood/NewBloodSystem/SPLATS_MATS/low_vel/Materials/"
local materials = {}
for _, number in ipairs({14,15,17,18,20,21,23}) do
    local name = "D_Blood_Splatter_Lo_" .. number
    materials[materialRoot .. name .. "." .. name] = true
end

local budget, delay, fade = 64, 45, 8
local recent, slot, registered, failed = {}, 1, false, false

local function valid(object)
    return object and object:IsValid()
end

local function objectPath(object)
    return object:GetFullName():match("^[^ ]+ (.+)$")
end

local function isArena()
    local gi, world = UE.GetGameInstance(), UE.GetWorld()
    if not valid(gi) or gi["Current Game Mode enum"] ~= 1 or not valid(world) then return false end
    local path = objectPath(world) or ""
    return path:find("^/Game/Maps/Arenas/") ~= nil or path:find("^/Game/CustomMaps/") ~= nil
end

local function eligibleMaterial(decal)
    local material = decal:GetDecalMaterial()
    return valid(material) and materials[objectPath(material)] == true
end

local function trim(context, startDelay, duration, destroyOwner)
    if startDelay:get() ~= 100 or duration:get() ~= 20 or destroyOwner:get() ~= false then return end
    local decal = context:get()
    if not valid(decal) or not eligibleMaterial(decal) or not isArena() then return end
    local path, address = objectPath(decal), decal:GetAddress()
    if not path then return end

    local previous = recent[slot]
    if previous then
        local old = StaticFindObject(previous.path)
        if valid(old) and old:GetAddress() == previous.address and previous.address ~= address
            and eligibleMaterial(old) then old:SetFadeOut(0, 0.35, false) end
    end
    recent[slot] = {path=path, address=address}
    slot = slot % budget + 1
    startDelay:set(delay)
    duration:set(fade)
end

local function register()
    if registered or failed or not valid(StaticFindObject(fadePath)) then return end
    RegisterHook(fadePath, function(...)
        if failed then return end
        local ok, failure = pcall(trim, ...)
        if not ok then
            failed = true
            print("[BrainArenaCleanup] Disabled after fade-hook error: " .. tostring(failure) .. "\n")
        end
    end)
    registered = true
    print("[BrainArenaCleanup] Arena splatter budget active.\n")
end

local function reset()
    recent, slot = {}, 1
end

RegisterInitGameStatePostHook(function() reset(); register() end)
RegisterLoadMapPostHook(reset)
register()
