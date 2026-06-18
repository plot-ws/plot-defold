-- Ring of recent server snapshots over a fixed time horizon (default 500ms).
-- Ported from packages/client/src/interpolation/snapshot-buffer.ts.
-- A snapshot is { ts = <number>, state = <any> }.
local M = {}
local Buffer = {}
Buffer.__index = Buffer

-- horizon_ms: how far back snapshots are retained for pair lookup.
function M.new(horizon_ms)
    return setmetatable({
        _snapshots = {},
        _horizon_ms = horizon_ms,
    }, Buffer)
end

-- Append a snapshot. Stale (out-of-order / duplicate) timestamps are ignored.
function Buffer:push(ts, state)
    if type(ts) ~= "number" or ts ~= ts then
        return
    end
    local snaps = self._snapshots
    local last = snaps[#snaps]
    if last and ts <= last.ts then
        return
    end
    snaps[#snaps + 1] = { ts = ts, state = state }
    local cutoff = ts - self._horizon_ms
    -- Keep snaps[1] as a left-side anchor while snaps[2] is still stale; drop
    -- the head only when the next snapshot is itself within the horizon, so
    -- pair lookup stays well-defined across the buffer's range.
    while #snaps > 1 and snaps[2].ts < cutoff do
        table.remove(snaps, 1)
    end
end

-- Return the bracketing pair { a = <snap>, b = <snap or nil> } for target_ts,
-- or nil if the buffer is empty. b is nil when the target clamps to one end.
function Buffer:lookup(target_ts)
    local snaps = self._snapshots
    local n = #snaps
    if n == 0 then
        return nil
    end
    if n == 1 then
        return { a = snaps[1], b = nil }
    end
    local first = snaps[1]
    local last = snaps[n]
    if target_ts <= first.ts then
        return { a = first, b = nil }
    end
    if target_ts >= last.ts then
        return { a = last, b = nil }
    end
    for i = 1, n - 1 do
        local a = snaps[i]
        local b = snaps[i + 1]
        if a.ts <= target_ts and target_ts < b.ts then
            return { a = a, b = b }
        end
    end
    -- Unreachable for any target in (first.ts, last.ts); defensive fallback.
    return { a = last, b = nil }
end

function Buffer:size()
    return #self._snapshots
end

function Buffer:oldest()
    return self._snapshots[1]
end

function Buffer:newest()
    return self._snapshots[#self._snapshots]
end

return M
