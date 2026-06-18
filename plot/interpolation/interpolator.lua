-- Interpolates a single registered path against a snapshot buffer.
-- Ported from packages/client/src/interpolation/interpolator.ts.
local M = {}
local lerp = require("plot.interpolation.lerp")
local path_resolver = require("plot.interpolation.path_resolver")

local Interpolator = {}
Interpolator.__index = Interpolator

-- path: dot path (optionally one "*" wildcard).
-- interp_type: "number" | "vec2" | "vec3" | "quat".
-- render_delay: ms (default 100). buffer: a SnapshotBuffer instance.
function M.new(path, interp_type, render_delay, buffer)
    return setmetatable({
        _path = path,
        _type = interp_type,
        _render_delay = render_delay or 100,
        _buffer = buffer,
    }, Interpolator)
end

function Interpolator:render_delay()
    return self._render_delay
end

function Interpolator:path()
    return self._path
end

-- Returns a table mapping resolved leaf paths to interpolated values for
-- target_ts. An empty table is returned when the buffer has no snapshots.
function Interpolator:tick(target_ts)
    local pair = self._buffer:lookup(target_ts)
    if pair == nil then
        return {}
    end
    local a, b = pair.a, pair.b
    local out = {}
    if b == nil then
        -- Single snapshot or clamped to one end — emit resolved a values.
        local leaves = path_resolver.resolve(self._path, a.state, a.state)
        for i = 1, #leaves do
            local leaf = leaves[i]
            if leaf.value_a ~= nil then
                out[leaf.path] = leaf.value_a
            end
        end
        return out
    end
    local t = (target_ts - a.ts) / (b.ts - a.ts)
    local t_clamped = math.max(0, math.min(1, t))
    local leaves = path_resolver.resolve(self._path, a.state, b.state)
    for i = 1, #leaves do
        local leaf = leaves[i]
        local va, vb = leaf.value_a, leaf.value_b
        if va ~= nil or vb ~= nil then
            if va == nil then
                out[leaf.path] = vb
            elseif vb == nil then
                out[leaf.path] = va
            else
                out[leaf.path] = lerp.lerp_by_type(self._type, va, vb, t_clamped)
            end
        end
    end
    return out
end

return M
