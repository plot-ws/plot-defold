-- Estimates the client/server clock offset and connection jitter from a
-- sliding window of (client_now - server_ts) samples.
-- Ported from packages/client/src/interpolation/server-clock.ts.
local M = {}
local Clock = {}
Clock.__index = Clock

local WINDOW = 8

function M.new()
    return setmetatable({ _samples = {} }, Clock)
end

function Clock:observe(client_now, server_ts)
    local samples = self._samples
    samples[#samples + 1] = client_now - server_ts
    if #samples > WINDOW then
        table.remove(samples, 1)
    end
end

-- Median of the offset window (0 with no samples).
function Clock:offset()
    local samples = self._samples
    local n = #samples
    if n == 0 then
        return 0
    end
    local sorted = {}
    for i = 1, n do
        sorted[i] = samples[i]
    end
    table.sort(sorted)
    -- mid mirrors the TS `length >> 1` (0-based); +1 for Lua 1-based indexing.
    local mid = (n // 2) + 1
    if n % 2 == 1 then
        return sorted[mid]
    end
    return (sorted[mid - 1] + sorted[mid]) / 2
end

-- Population standard deviation of the offset window (0 with < 2 samples),
-- used as a connection-jitter proxy.
function Clock:jitter()
    local samples = self._samples
    local n = #samples
    if n < 2 then
        return 0
    end
    local sum = 0
    for i = 1, n do
        sum = sum + samples[i]
    end
    local mean = sum / n
    local variance = 0
    for i = 1, n do
        local d = samples[i] - mean
        variance = variance + d * d
    end
    variance = variance / n
    return math.sqrt(variance)
end

return M
