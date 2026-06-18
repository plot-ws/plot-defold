-- Client-side prediction with server reconciliation.
-- Ported from packages/handler-client/src/predictor.ts.
--
-- Engine deviation from the TS reference: the TS Predictor runs the shared
-- handler module via runHandler(). Game engines cannot execute the TS handler,
-- so this port takes a caller-supplied predict_fn(state, input, player) -> state
-- that mirrors the handler's onMessage transition. predict_fn must return a new
-- (or mutated copy) state; it is always invoked on a deep copy of the current
-- state, so authoritative state is never mutated.
local M = {}
local input_queue = require("plot.prediction.input_queue")

local Predictor = {}
Predictor.__index = Predictor

-- Recursive deep copy of plain Lua tables (and scalars). Mirrors
-- structuredClone() for JSON-shaped state.
local function deep_copy(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for k, v in pairs(value) do
        out[k] = deep_copy(v)
    end
    return out
end
M.deep_copy = deep_copy

-- Structural diff magnitude between two JSON-shaped values. Numbers contribute
-- their absolute difference; any other mismatch contributes 1. Ported from
-- jsonDiffMagnitude in predictor.ts. nil is treated as the JSON null/absent.
local function json_diff_magnitude(a, b)
    if a == b then
        return 0
    end
    local ta, tb = type(a), type(b)
    if ta == "number" and tb == "number" then
        return math.abs(a - b)
    end
    if ta ~= tb then
        return 1
    end
    if a == nil or b == nil then
        return 1
    end
    if ta ~= "table" then
        return (a == b) and 0 or 1
    end
    local total = 0
    local seen = {}
    for k in pairs(a) do
        seen[k] = true
        total = total + json_diff_magnitude(a[k], b[k])
    end
    for k in pairs(b) do
        if not seen[k] then
            total = total + json_diff_magnitude(a[k], b[k])
        end
    end
    return total
end
M.json_diff_magnitude = json_diff_magnitude

-- predict_fn(state, input, player) -> state. player is an optional table
-- describing the local player ({ id =, joinedAt = }).
function M.new(predict_fn, player)
    return setmetatable({
        _predict_fn = predict_fn,
        _player = player,
        _authoritative = {},
        _predicted = {},
        _queue = input_queue.new(),
        _disabled = false,
        on_reconcile = nil,
    }, Predictor)
end

function Predictor:set_authoritative(state)
    self._authoritative = state
    self._predicted = deep_copy(state)
end

function Predictor:predicted_state()
    return self._predicted
end

function Predictor:queue()
    return self._queue
end

function Predictor:disabled()
    return self._disabled
end

-- Run an input through predict_fn, advancing the predicted state and queuing
-- the entry. On queue overflow, prediction is disabled and predicted state is
-- reset to the latest authoritative state.
function Predictor:apply(entry)
    if self._disabled then
        return
    end
    local ok, next_state = pcall(self._predict_fn, deep_copy(self._predicted), entry.input, self._player)
    if not ok then
        -- handler threw on apply; drop this input and keep prior state.
        return
    end
    self._predicted = next_state
    local overflowed = self._queue:push(entry)
    if overflowed and self._queue:size() >= 200 then
        self._disabled = true
        self._queue:clear()
        self._predicted = deep_copy(self._authoritative)
    end
end

-- Adopt server_state as authoritative, ack inputs up to last_acked_seq, then
-- replay still-pending inputs on a deep copy of the server state. Drift is the
-- json_diff_magnitude between the prior predicted state and the replay result.
function Predictor:reconcile(server_state, last_acked_seq)
    self._authoritative = server_state
    self._queue:ack_up_to(last_acked_seq)
    local replayed = deep_copy(server_state)
    local pending = self._queue:pending()
    local ok = true
    for i = 1, #pending do
        local result
        ok, result = pcall(self._predict_fn, deep_copy(replayed), pending[i].input, self._player)
        if not ok then
            break
        end
        replayed = result
    end
    if not ok then
        -- replay threw; clear queue and fall back to server state.
        self._queue:clear()
        replayed = deep_copy(server_state)
    end
    local drift = json_diff_magnitude(self._predicted, replayed)
    self._predicted = replayed
    if self.on_reconcile then
        self.on_reconcile({ drift = drift })
    end
end

function Predictor:disable()
    self._disabled = true
    self._queue:clear()
    self._predicted = deep_copy(self._authoritative)
end

return M
