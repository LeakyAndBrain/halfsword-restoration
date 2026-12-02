-- Brain Map Audio: main-branch Jmblocks subset of the accepted map mix.
local function sound(path, volume)
    return { asset = path .. "." .. path:match("([^/]+)$"), volume = volume }
end
local classic = sound("/Game/Sounds/Music/PlayTest/SPT_Music_Cue", 0.45)
local forest = sound("/Game/Sounds/Ambient/Forest/Forest_Day", 0.22)
return {
    enabled = true,
    poll_ms = 1500,
    settle_ticks = 2,
    scan_passes = 5,
    attempts = 3,
    fade_seconds = 1.5,
    maps = {
        ["/Game/CustomMaps/jmblocks"] = { name = "JM Blocks", music = classic, ambience = forest },
        ["/Game/CustomMaps/jmblocksalt"] = { name = "JM Blocks Alternate", music = classic, ambience = forest },
        ["/Game/CustomMaps/mud"] = { name = "JM Mud", music = classic, ambience = forest },
        ["/Game/CustomMaps/octagon"] = { name = "JM Octagon", music = classic, ambience = forest },
    },
}
