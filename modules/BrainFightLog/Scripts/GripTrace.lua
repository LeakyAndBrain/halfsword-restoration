local UE = require("UEHelpers")

local Grip = {}
local prefix = "[BrainGripTrace] "
local durationSeconds = 12
local sampleIntervalMs = 33
local sampleLimit = math.ceil(durationSeconds * 1000 / sampleIntervalMs) + 1
local active
local playerPath = "/Game/Character/Blueprints/Willie_BP.Willie_BP_C:"
local widgetPath = "/Game/UI/UI_Weapon_Reload_Crossbow.UI_Weapon_Reload_Crossbow_C:"
local weaponPath = "/Game/Assets/Weapons/Blueprints/Built_Weapons/Ranged/Weapon/BP_Weapon_Ranged_Weapon_Crossbow_Light.BP_Weapon_Ranged_Weapon_Crossbow_Light_C"
local registered = {}
local events = {
    {playerPath, "InpActEvt_Grab Left_K2Node_InputActionEvent_18", "grab-left-18"},
    {playerPath, "InpActEvt_Grab Left_K2Node_InputActionEvent_19", "grab-left-19"},
    {playerPath, "InpActEvt_Grab Right_K2Node_InputActionEvent_20", "grab-right-20"},
    {playerPath, "InpActEvt_Grab Right_K2Node_InputActionEvent_21", "grab-right-21"},
    {playerPath, "Attach L Hand To Offhand Position", "offhand-attach"},
    {playerPath, "InpActEvt_Inventory_K2Node_InputActionEvent_31", "R-down"},
    {playerPath, "InpActEvt_Inventory_K2Node_InputActionEvent_32", "R-up"},
    {playerPath, "Grab Bolt From Quiver", "quiver-grab"},
    {playerPath, "Load Bolt To Crossbow", "seat-bolt"},
    {widgetPath, "Construct", "widget-open"},
    {widgetPath, "Grab Bolt", "widget-grab"},
    {widgetPath, "Release Bolt", "widget-release"},
    {weaponPath .. ":", "Event Load String", "string-load"},
    {weaponPath .. ":", "Event Load Bolt", "bolt-load"},
    {weaponPath .. ":", "Unload Bolt", "bolt-unload"},
    {weaponPath .. ":", "Event Shoot", "shoot"},
}

local function valid(object)
    return object and object:IsValid()
end

local function name(object)
    if not valid(object) then return "-" end
    local path = object:GetFullName():match("^[^ ]+ (.+)$") or ""
    return (path:match("([^./:]+)$") or "-"):gsub("%s+", "_")
end

local function number(value)
    return type(value) == "number" and string.format("%.1f", value) or "-"
end

local function flag(value)
    if value == true then return "1" end
    if value == false then return "0" end
    return "-"
end

local function constraintState(pawn, side)
    local constraint = pawn["PhysicsConstraint " .. side .. " Hand"]
    if not valid(constraint) then return "missing" end
    return constraint:IsBroken() and "broken" or "intact"
end

local function reloadState(pawn, weapon, class)
    if not valid(weapon) or not valid(class) or not weapon:IsA(class) then return "" end
    local quiver = pawn["Attached Bolt Quiver"]
    return (" reload=down:%s,held:%s,block:%s,active:%s,rate:%s "
        .. "bow=start:%s,string:%s,grabbed:%s,canCock:%s,bolt:%s,locked:%s,ammo:%s projectile=%s quiver=%s/%s"):format(
        flag(pawn["Reload Key Down"]), flag(pawn["Reload Key Held"]), flag(pawn["Block Reload UI"]),
        flag(pawn.Reloading), number(pawn["Reload Rate"]), flag(weapon["Start Loaded"]),
        flag(weapon["String Loaded"]), flag(weapon["String Grabbed"]), flag(weapon["Can Load String"]),
        flag(weapon["Bolt Loaded"]), flag(weapon["Bolt Locked"]), flag(weapon["Ammo Loaded"]),
        name(weapon["Loaded Ammo"]), name(quiver), valid(quiver) and number(quiver["Projectile Count"]) or "-"
    )
end

local function registerEvents()
    local count = 0
    for _, event in ipairs(events) do
        local scope, fn, label = table.unpack(event)
        local path = scope .. fn
        if not registered[path] and valid(StaticFindObject(path)) then
            local ok = pcall(RegisterHook, path, function(context)
                local run = active
                if not run or run.events >= 96 then return end
                local success, err = pcall(function()
                    local object = context:get()
                    if scope == widgetPath and valid(object) then object = object.MyMaster end
                    local pawn = run.pawn
                    if not valid(pawn) or not valid(object) then return end
                    local weapon = pawn["Weapon R"]
                    local expected = scope == playerPath or scope == widgetPath
                    expected = expected and pawn or weapon
                    if not valid(expected) or object:GetAddress() ~= expected:GetAddress() then return end
                    local elapsed = run.statics:GetRealTimeSeconds(run.world) - run.started
                    if elapsed >= durationSeconds or run.lastEvent[label] == elapsed then return end
                    run.lastEvent[label] = elapsed
                    run.events = run.events + 1
                    run.rows[#run.rows + 1] = ("t=%.0fms event=%s keys=%s%s search=%s attached=%s block=%s%s"):format(
                        elapsed * 1000, label, flag(pawn["L Down"]), flag(pawn["R Down"]),
                        flag(pawn["L Offhand Searching Grip"]), flag(pawn["L Hand In Offhand Attached"]),
                        flag(pawn["Block Offhand Attach"]), reloadState(pawn, weapon, run.crossbow))
                end)
                if not success then
                    run.events = run.events + 1
                    run.rows[#run.rows + 1] = "event=" .. label .. " error=" .. tostring(err)
                end
            end)
            registered[path] = ok or nil
        end
        if registered[path] then count = count + 1 end
    end
    return count
end

local function record(run, elapsed)
    local pawn = run.pawn
    local right = pawn["Weapon R"]
    local targetName, distance, lateral = "-", nil, nil
    if valid(right) then
        -- Use the game's selected component and the same socket as its reach test.
        local target = pawn["Current Offhand Position Scene"](pawn)
        if valid(target) then
            targetName = name(target)
            if run.hasSocket and valid(pawn.Mesh) then
                local targetLocation = target:K2_GetComponentLocation()
                local x, y, z = targetLocation.X, targetLocation.Y, targetLocation.Z
                local transform = pawn.Mesh:GetSocketTransform(run.socket, 0)
                local hand = transform.Translation
                local dx, dy, dz = x - hand.X, y - hand.Y, z - hand.Z
                distance = math.sqrt(dx * dx + dy * dy + dz * dz)
                local localOffset = run.mathLibrary:InverseTransformLocation(transform, {X=x, Y=y, Z=z})
                lateral = math.sqrt(localOffset.X * localOffset.X + localOffset.Y * localOffset.Y)
            end
        end
    end
    local switchType = valid(right) and tostring(right["Alt Grip Switch Type"]) or "-"
    local leftWeapon = name(pawn["Weapon L"])
    run.rows[#run.rows + 1] = (
        "t=%.0fms weaponR=%s weaponL=%s switchType=%s target=%s gapCm=%s socketXYCm=%s "
        .. "input=%s%s search=%s attached=%s block=%s twoHand=%s alt=%s mordhau=%s swapped=%s "
        .. "switching=%s justChanged=%s grabL=%s gripR=%s softR=%s constraints=%s/%s armL=%s armR=%s stamina=%s "
        .. "crouched=%s kneel=%s%s fallingKnee=%s%s legL=%s legR=%s tonus=%s consciousness=%s getUp=%s "
        .. "floorGap=%s/%s rootPower=%s%s"
    ):format(
        elapsed * 1000, name(right), leftWeapon, switchType, targetName, number(distance), number(lateral),
        flag(pawn["L Down"]), flag(pawn["R Down"]), flag(pawn["L Offhand Searching Grip"]),
        flag(pawn["L Hand In Offhand Attached"]), flag(pawn["Block Offhand Attach"]),
        flag(pawn["R Two Handed Grip"]), flag(pawn["R Alt Grip"]), flag(pawn["Mordhau Grip"]),
        flag(pawn["2H Switched Hands (Temp)"]), flag(pawn["Hands Switching (2H)"]),
        flag(pawn["Grip Just Changed 2H"]), flag(pawn["Grabbed L"]),
        tostring(pawn.R_GripType_Current), flag(pawn["R Hand Soft Not Attached"]),
        constraintState(pawn, "L"), constraintState(pawn, "R"),
        number(pawn["Arm_L Health"]), number(pawn["Arm_R Health"]), number(pawn.Stamina),
        flag(pawn["Is Crouched??"]), flag(pawn["L Kneel"]), flag(pawn["R Kneel"]),
        flag(pawn["L Kneel Falling"]), flag(pawn["R Kneel Falling"]),
        number(pawn["Leg_L Health"]), number(pawn["Leg_R Health"]), number(pawn["All Body Tonus"]),
        number(pawn.Consciousness), number(pawn["Get Up Rate"]),
        number(pawn["Distance To Ground Left"]), number(pawn["Distance To Ground Right"]),
        number(pawn["Root Linear Constraint Power"]), reloadState(pawn, right, run.crossbow)
    )
end

function Grip.cancel(reason)
    if not active then return end
    local run = active
    local rows = run.rows
    active = nil
    for first = 1, #rows, 8 do
        print(prefix .. table.concat(rows, "\n" .. prefix, first, math.min(first + 7, #rows)) .. "\n")
    end
    print(("%send reason=%s samples=%d events=%d\n"):format(prefix, reason, run.samples, run.events))
end

local function sample(run)
    if active ~= run then return end
    local ok, reason = pcall(function()
        local pawn = valid(run.controller) and run.controller.Pawn or nil
        if not valid(pawn) or pawn:GetAddress() ~= run.address then return "player changed" end
        local elapsed = run.statics:GetRealTimeSeconds(run.world) - run.started
        if elapsed >= durationSeconds or run.samples >= sampleLimit then return "complete" end
        record(run, elapsed)
        run.samples = run.samples + 1
    end)
    if not ok then
        Grip.cancel("sample failed: " .. tostring(reason))
    elseif reason then
        Grip.cancel(reason)
    else
        ExecuteInGameThreadWithDelay(sampleIntervalMs, function() sample(run) end)
    end
end

function Grip.start()
    if active then return end
    local ok, failure = pcall(function()
        local world, controller = UE.GetWorld(), UE.GetPlayerController()
        local pawn = valid(controller) and controller.Pawn or nil
        if not valid(world) or not valid(pawn) or pawn.Player ~= true then
            print(prefix .. "skipped; no local Willie\n")
            return
        end
        local statics = StaticFindObject("/Script/Engine.Default__GameplayStatics")
        local socket = FName("weapon_lSocket")
        active = {
            world = world, controller = controller, pawn = pawn, address = pawn:GetAddress(),
            statics = statics, started = statics:GetRealTimeSeconds(world), rows = {},
            samples = 0, events = 0, lastEvent = {},
            mathLibrary = StaticFindObject("/Script/Engine.Default__KismetMathLibrary"),
            crossbow = StaticFindObject(weaponPath),
            socket = socket, hasSocket = valid(pawn.Mesh) and pawn.Mesh:DoesSocketExist(socket),
        }
        print(("%sstart duration=%ds input=LR armSocket=%s hooks=%d/%d\n"):format(
            prefix, durationSeconds, flag(active.hasSocket), registerEvents(), #events))
        sample(active)
    end)
    if not ok then
        active = nil
        print(prefix .. "start failed: " .. tostring(failure) .. "\n")
    end
end

return Grip
