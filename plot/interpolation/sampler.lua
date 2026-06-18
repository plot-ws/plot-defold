-- Point sampling of interpolated state at an arbitrary past server timestamp —
-- the client-side analogue of the server's `ctx.rewindTo`.
-- Ported from packages/client/src/interpolation/sampler.ts.
--
-- Shares the same SnapshotBuffer + lerp + wildcard path resolver the live
-- frame loop uses, but is a pure read: it does not touch the frame loop or any
-- prediction/correction state.
local M = {}
local lerp = require("plot.interpolation.lerp")
local path_resolver = require("plot.interpolation.path_resolver")

-- sample_at(buffer, path, type, at_server_ts) returns:
--  - a single interpolated value for a plain path,
--  - a table keyed by resolved leaf path for a "*" wildcard,
--  - nil when the buffer is empty or at_server_ts is outside the retained
--    horizon [oldest.ts, newest.ts].
function M.sample_at(buffer, path, interp_type, at_server_ts)
    local oldest = buffer:oldest()
    local newest = buffer:newest()
    if oldest == nil or newest == nil then
        return nil
    end
    -- Outside the retained horizon — the live frame loop would clamp here, but
    -- a deliberate point sample must not report a clamped endpoint as if it
    -- were the value at the requested time.
    if at_server_ts < oldest.ts or at_server_ts > newest.ts then
        return nil
    end

    local is_wildcard = string.find(path, "*", 1, true) ~= nil
    local pair = buffer:lookup(at_server_ts)
    if pair == nil then
        return is_wildcard and {} or nil
    end
    local a, b = pair.a, pair.b
    local out = {}

    if b == nil then
        -- Single snapshot or exactly on an endpoint — emit resolved a values.
        local leaves = path_resolver.resolve(path, a.state, a.state)
        for i = 1, #leaves do
            local leaf = leaves[i]
            if leaf.value_a ~= nil then
                out[leaf.path] = leaf.value_a
            end
        end
        return M._collapse(out, path, is_wildcard)
    end

    local t = (at_server_ts - a.ts) / (b.ts - a.ts)
    local t_clamped = math.max(0, math.min(1, t))
    local leaves = path_resolver.resolve(path, a.state, b.state)
    for i = 1, #leaves do
        local leaf = leaves[i]
        local va, vb = leaf.value_a, leaf.value_b
        if va ~= nil or vb ~= nil then
            if va == nil then
                out[leaf.path] = vb
            elseif vb == nil then
                out[leaf.path] = va
            else
                out[leaf.path] = lerp.lerp_by_type(interp_type, va, vb, t_clamped)
            end
        end
    end
    return M._collapse(out, path, is_wildcard)
end

function M._collapse(out, path, is_wildcard)
    if is_wildcard then
        return out
    end
    return out[path]
end

-- A lightweight handle bound to a fixed past server timestamp. Lets callers
-- read several paths at one frozen time without repeating the timestamp. Thin
-- wrapper over M.sample_at.
local Rewind = {}
Rewind.__index = Rewind

function M.rewind(buffer, at_server_ts)
    return setmetatable({
        _buffer = buffer,
        at_server_ts = at_server_ts,
    }, Rewind)
end

function Rewind:sample(path, interp_type)
    return M.sample_at(self._buffer, path, interp_type, self.at_server_ts)
end

return M
