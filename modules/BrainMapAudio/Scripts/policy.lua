-- Pure decisions; Unreal objects stay in the runtime adapter.
local P = {}
function P.package(full_name)
    if type(full_name) ~= "string" then return nil end
    local path = full_name:match("(/Game/[^%s]+)")
    if not path then return nil end
    path = path:gsub("UEDPIE_%d+_", "")
    return path:match("^([^%.:]+)")
end
function P.is_music(path)
    return type(path) == "string" and path:find("/Game/Sounds/Music/", 1, true) ~= nil
end
function P.action(kind, desired, rows, owned_id)
    local same, other_music = nil, {}
    for _, row in ipairs(rows) do
        if row.id ~= owned_id and row.playing then
            if row.asset == desired.asset then same = same or row end
            if kind == "music" and P.is_music(row.asset) and row.asset ~= desired.asset then
                other_music[#other_music + 1] = row
            end
        end
    end
    return same, other_music
end
function P.validate(config)
    assert(type(config) == "table" and type(config.maps) == "table", "configuration needs maps")
    assert(type(config.enabled) == "boolean", "enabled must be boolean")
    assert(config.poll_ms >= 1000 and config.poll_ms <= 10000, "poll_ms outside safe bounds")
    assert(config.settle_ticks >= 1 and config.settle_ticks <= 10, "settle_ticks outside safe bounds")
    assert(config.scan_passes >= 1 and config.scan_passes <= 10, "scan_passes outside safe bounds")
    assert(config.attempts >= 1 and config.attempts <= 5, "attempts outside safe bounds")
    assert(config.fade_seconds >= 0 and config.fade_seconds <= 5, "fade_seconds outside safe bounds")
    for path, map in pairs(config.maps) do
        assert(P.package(path) == path and path:sub(1, 6) == "/Game/", "invalid map path")
        assert(type(map.name) == "string", "map needs name")
        for _, kind in ipairs({ "music", "ambience" }) do
            local spec = map[kind]
            if spec then
                assert(type(spec.asset) == "string" and spec.asset:match("^/Game/.+%.[^/%.]+$"), "invalid sound path")
                assert(type(spec.volume) == "number" and spec.volume > 0 and spec.volume <= 1, "volume outside (0,1]")
            end
        end
    end
    return config
end
return P
