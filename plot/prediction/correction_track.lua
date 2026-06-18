-- Smooths a per-path reconciliation drift to zero over a fixed duration.
-- Ported from packages/handler-client/src/correction-track.ts.
-- Values are number | vec2 | vec3 | quat (plain tables).
local M = {}
local Track = {}
Track.__index = Track

local function zero(corr_type)
    if corr_type == "number" then
        return 0
    elseif corr_type == "vec2" then
        return { x = 0, y = 0 }
    elseif corr_type == "vec3" then
        return { x = 0, y = 0, z = 0 }
    elseif corr_type == "quat" then
        return { x = 0, y = 0, z = 0, w = 0 }
    end
    error("correction_track: unknown type " .. tostring(corr_type))
end

local function scale(corr_type, v, k)
    if corr_type == "number" then
        return v * k
    elseif corr_type == "vec2" then
        return { x = v.x * k, y = v.y * k }
    elseif corr_type == "vec3" then
        return { x = v.x * k, y = v.y * k, z = v.z * k }
    elseif corr_type == "quat" then
        return { x = v.x * k, y = v.y * k, z = v.z * k, w = v.w * k }
    end
    error("correction_track: unknown type " .. tostring(corr_type))
end

-- corr_type: "number"|"vec2"|"vec3"|"quat". duration_ms: decay window length.
function M.new(corr_type, duration_ms)
    return setmetatable({
        _type = corr_type,
        _duration_ms = duration_ms,
        _value = zero(corr_type),
        _started_at = 0,
        _has_record = false,
    }, Track)
end

-- Record a fresh drift to decay from, anchored at `now`.
function Track:record(drift, now)
    self._value = drift
    self._started_at = now
    self._has_record = true
end

-- Current correction offset at `now`: the recorded drift scaled by
-- 1 - elapsed/duration, zero once the duration elapses, and hard-cleared
-- after 1000ms so a stale record never lingers.
function Track:read(now)
    if not self._has_record then
        return zero(self._type)
    end
    local elapsed = now - self._started_at
    if elapsed >= 1000 then
        self._has_record = false
        return zero(self._type)
    end
    if elapsed >= self._duration_ms then
        return zero(self._type)
    end
    if elapsed <= 0 then
        return self._value
    end
    local k = 1 - elapsed / self._duration_ms
    return scale(self._type, self._value, k)
end

return M
