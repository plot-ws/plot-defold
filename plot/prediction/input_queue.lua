-- Monotonic queue of pending predicted inputs, capped at 200 entries.
-- Ported from packages/handler-client/src/input-queue.ts.
-- An entry is { seq = <number>, input = <any> }.
local M = {}
local Queue = {}
Queue.__index = Queue

local CAP = 200

function M.new()
    return setmetatable({
        _entries = {},
        _overflowed = false,
    }, Queue)
end

-- Append an entry. seq must be strictly greater than the last entry's seq
-- (rejected with an error otherwise). Returns true if the cap was exceeded
-- and the oldest entry was dropped; the overflow flag is also latched.
function Queue:push(entry)
    local entries = self._entries
    local last = entries[#entries]
    if last and entry.seq <= last.seq then
        error("InputQueue: seq must be monotonically increasing (got "
            .. tostring(entry.seq) .. " after " .. tostring(last.seq) .. ")")
    end
    entries[#entries + 1] = entry
    if #entries > CAP then
        table.remove(entries, 1)
        self._overflowed = true
        return true
    end
    return false
end

-- Drop all entries with seq <= the acked seq.
function Queue:ack_up_to(seq)
    local entries = self._entries
    while #entries > 0 and entries[1].seq <= seq do
        table.remove(entries, 1)
    end
end

-- The list of pending entries (in order). Callers must not mutate it.
function Queue:pending()
    return self._entries
end

function Queue:size()
    return #self._entries
end

-- Whether the cap has ever been exceeded since the last clear().
function Queue:overflowed()
    return self._overflowed
end

function Queue:clear()
    self._entries = {}
    self._overflowed = false
end

return M
