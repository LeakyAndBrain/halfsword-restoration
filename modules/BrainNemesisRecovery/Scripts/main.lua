local UE = require("UEHelpers")

local id = "ID_30_34ACE6474D440109A9E2A7A6273471AD"
local bodyField = "BodyPartConditions_53_B92150CC44DD32029917FB9E34A1ADF9"
local conditionField = "CharacterCondition_56_908E9ABB4FF9A55230FE04AE776220EA"
local healthField = "Health_13_677FD731463354B77D8A1F8E1628D1BB"
local bleedingField = "Bleeding_15_86AC1B5142E6087BFEFDF0893FF33FD6"
local paintField = "VertexPaint_28_65EE155044D544F6314626936A46F8A2"
local parts = {
    "HeadHealth_2_61859BB444171EF8952E0FA5DD8628EE",
    "NeckHealth_4_C658DC6A4BD1988C40F1A5B3C4F8F4EE",
    "ArmRHealth_9_A65DD4C14ACBF6030A2B3AAD90FD0CFD",
    "ArmLHealth_11_32345C31454A51B3CDE618918B9574F6",
    "LegRHealth_13_D50D4E174859A541DBEA66963D162E12",
    "LegLHealth_15_41C766B5460596C0804EA5B4B8F8EB36",
    "BodyUpperHealth_16_F71EA0C742135DC3B4F71EA3FEF07C46",
    "BodyLowerHealth_18_37C008FF4FA0C0E5F5E09C9F0C174FE3",
}

local function recover(actor)
    if not actor:IsValid() or actor:GetClass():GetFName():ToString() ~= "Willie_BP_C"
        or actor.Player ~= false or actor["Is Zombie?"] ~= false then return end

    local game = UE.GetGameInstance()
    if not game:IsValid() or game["Current Play Mode"] ~= 0
        or game["Current Game Mode enum"] ~= 1 or game["Current Combat Mode"] ~= 7 then return end

    -- The native Retribution spawner selects the last passport in this array.
    local roster = game["Nemesis Opponents"]
    local count = roster:GetArrayNum()
    if count == 0 then return end
    local passport = actor["Character Passport"]
    local nemesisId = roster[count][id]
    if type(nemesisId) ~= "number" or nemesisId == 666 or passport[id] ~= nemesisId then return end

    -- Repair the spawned copy before Willie initializes damage and applies saved paint.
    local body, condition = passport[bodyField], passport[conditionField]
    for _, field in ipairs(parts) do
        assert(type(body[field]) == "number", "Missing body condition field " .. field)
    end
    assert(type(condition[healthField]) == "number" and type(condition[bleedingField]) == "number",
        "Missing health or bleeding field")
    condition[paintField]:Empty()
    for _, field in ipairs(parts) do body[field] = 100 end
    condition[healthField] = 100
    condition[bleedingField] = 0
    print("[BrainNemesisRecovery] Restored the Retribution opponent's body before initialization.\n")
end

local loggedError = false
RegisterBeginPlayPreHook(function(context)
    local ok, reason = pcall(function() recover(context:get()) end)
    if not ok and not loggedError then
        loggedError = true
        print("[BrainNemesisRecovery] " .. tostring(reason) .. "\n")
    end
end)
