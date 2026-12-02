local UE = require("UEHelpers")

local tickPath = "/Game/Character/Blueprints/AI_BP.AI_BP_C:ReceiveTick"
local arenaMode = 1
local surrenderSeconds = 2
local disabledArmHealth = 10
local severeHealth = 35
local threatRange = 300 -- Unreal units (centimeters).
local minimumConsciousness = 10

local timers = {}
local hookedFunction
local faulted = false

local function valid(object)
    return object and object:IsValid()
end

local function canFight(pawn)
    return valid(pawn) and pawn.DED == false and pawn["Give Up"] == false
        and pawn.Health > 0 and pawn.Consciousness > minimumConsciousness
end

local function reasonToYield(ai, pawn)
    if ai["My Fallen"] == true and pawn.Health <= severeHealth then
        return "wounded and down"
    end

    local armDisabled = ai["My Arm L Health"] <= disabledArmHealth
        or ai["My Arm R Health"] <= disabledArmHealth
    if armDisabled and ai.Unarmed == true and ai["Target Unarmed"] == false
        and (ai["No Hands"] == true or not valid(ai["Weapon To Pick Up"])) then
        return "disabled arm with no weapon"
    end
end

local function update(ai, seconds)
    local key = ai:GetAddress()
    local previous = timers[key]
    timers[key] = nil

    if type(seconds) ~= "number" or seconds <= 0 or seconds > 0.35 then return end
    if ai["Is Zombie?"] ~= false or ai.Fearless ~= false or ai["My Give Up"] ~= false then return end

    local pawn, opponent = ai["My Pawn"], ai.Target
    if not canFight(pawn) or pawn.Player ~= false or pawn["AI In Combat"] ~= true then return end
    local injury = reasonToYield(ai, pawn)
    if not injury or not canFight(opponent) or opponent.Player ~= true or opponent.Fallen ~= false then return end

    local game = UE.GetGameInstance()
    local match = pawn["HS Game Mode"]
    if not valid(game) or game["Current Game Mode enum"] ~= arenaMode
        or not valid(match) or match["Match Won"] ~= false
        or pawn:GetDistanceTo(opponent) > threatRange then return end

    local pawnAddress, opponentAddress = pawn:GetAddress(), opponent:GetAddress()
    local elapsed = 0
    if previous and previous.pawn == pawnAddress and previous.opponent == opponentAddress
        and previous.reason == injury then
        elapsed = previous.elapsed + seconds
    end
    if elapsed < surrenderSeconds then
        timers[key] = {elapsed = elapsed, pawn = pawnAddress, opponent = opponentAddress, reason = injury}
        return
    end

    -- Same transition as the native AI fear timer. Match resolution stays in Willie_BP.
    pawn["Give Up"] = true
    ai["My Give Up"] = true
    pawn["Event Lose Match"](pawn)
    print("[BrainWillieSurrender] Willie surrendered while " .. injury .. ".\n")
end

local function bootstrap()
    if faulted then return end
    local fn = StaticFindObject(tickPath)
    if not valid(fn) or hookedFunction == fn:GetAddress() then return end
    local ok, pre, post = pcall(RegisterHook, "Function " .. tickPath, function(context, delta)
        if faulted then return end
        local ai = context:get()
        if not valid(ai) then return end
        local updated, err = pcall(update, ai, delta:get())
        if not updated then
            faulted = true
            timers = {}
            print("[BrainWillieSurrender] Disabled: " .. tostring(err) .. "\n")
        end
    end)
    if not ok or type(pre) ~= "number" or type(post) ~= "number" then
        faulted = true
        print("[BrainWillieSurrender] Hook failed: " .. tostring(pre) .. "\n")
        return
    end
    hookedFunction = fn:GetAddress()
    print("[BrainWillieSurrender] Arena injury surrender ready.\n")
end

RegisterInitGameStatePostHook(function()
    timers = {}
    ExecuteInGameThread(bootstrap)
end)
NotifyOnNewObject("/Game/Character/Blueprints/AI_BP.AI_BP_C", function()
    if not hookedFunction then ExecuteInGameThread(bootstrap) end
end)
ExecuteInGameThread(bootstrap)
