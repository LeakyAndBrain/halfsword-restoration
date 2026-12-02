local response = {}
local active = {}
local cuePackage = "/Game/Sounds/Gore/Knee/sound_knee_crush_Cue"
local statics, cue

local function valid(value)
    return value and value:IsValid()
end

function response.init(gameplayStatics)
    statics = gameplayStatics
    cue = StaticFindObject(cuePackage..".sound_knee_crush_Cue")
end

function response.yield(target, joint)
    -- 6.x set the gameplay flag as well as playing an attached cue. 7.x's
    -- existing tonus calculation still consumes this flag on these joints.
    if joint.dislocated and target[joint.dislocated] == false then
        target[joint.dislocated] = true
        active[#active+1] = {target=target,joint=joint}
    end
    if not valid(cue) then
        LoadAsset(cuePackage)
        cue = StaticFindObject(cuePackage..".sound_knee_crush_Cue")
    end
    target["Noise Produced in Last Second"] = target["Noise Produced in Last Second"] + 2
    if valid(cue) and valid(statics) then
        statics:SpawnSoundAttached(cue,target.Mesh,FName(joint.bone),{X=0,Y=0,Z=0},
            {Pitch=0,Yaw=0,Roll=0},0,false,2,statics:GetGlobalTimeDilation(target),0,
            CreateInvalidObject(),CreateInvalidObject(),true)
    end
end

function response.recover()
    for i=#active,1,-1 do
        local item = active[i]
        local target, joint = item.target, item.joint
        if not valid(target) or target[joint.broken] == true or target[joint.dislocated] ~= true then
            table.remove(active,i)
        elseif target[joint.health] >= 80 and target[joint.name.." Dislocation State"] <= 0.08 then
            target[joint.dislocated] = false
            table.remove(active,i)
        end
    end
end

function response.reset()
    active = {}
end

return response
