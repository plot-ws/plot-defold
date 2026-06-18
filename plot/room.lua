-- Room: connect/join messaging plus v1f snapshot interpolation and
-- v1g client-side prediction.
--
-- Frame timing: Defold drives frames from a script's update(dt). The host
-- should call room:tick_frame(now) once per frame (now in wall-clock ms, the
-- same domain as the server's state-* timestamps). room:start_frame_loop is an
-- optional convenience timer for hosts that prefer it.
local M = {}

local snapshot_buffer = require("plot.interpolation.snapshot_buffer")
local server_clock = require("plot.interpolation.server_clock")
local interpolator_mod = require("plot.interpolation.interpolator")
local sampler = require("plot.interpolation.sampler")
local predictor_mod = require("plot.prediction.predictor")
local correction_track = require("plot.prediction.correction_track")

-- Wall-clock milliseconds. os.time has second resolution; sys-provided time is
-- preferred when available, but os.time keeps the module pure-Lua testable.
local function now_ms()
    return os.time() * 1000
end

-- Read a dot path out of a state tree, returning nil if any step is missing.
local function read_path(state, path)
    local cur = state
    for seg in string.gmatch(path .. ".", "(.-)%.") do
        if type(cur) ~= "table" then
            return nil
        end
        cur = cur[seg]
    end
    return cur
end

-- prev - next, per correction type. Returns nil if either operand is missing.
local function compute_drift(corr_type, prev, next_value)
    if prev == nil or next_value == nil then
        return nil
    end
    if corr_type == "number" then
        return prev - next_value
    elseif corr_type == "vec2" then
        return { x = prev.x - next_value.x, y = prev.y - next_value.y }
    elseif corr_type == "vec3" then
        return { x = prev.x - next_value.x, y = prev.y - next_value.y, z = prev.z - next_value.z }
    elseif corr_type == "quat" then
        return {
            x = prev.x - next_value.x,
            y = prev.y - next_value.y,
            z = prev.z - next_value.z,
            w = prev.w - next_value.w,
        }
    end
end

-- base + offset, per correction type. Returns nil if base is missing.
local function apply_offset(corr_type, base, offset)
    if base == nil then
        return nil
    end
    if corr_type == "number" then
        return base + offset
    elseif corr_type == "vec2" then
        return { x = base.x + offset.x, y = base.y + offset.y }
    elseif corr_type == "vec3" then
        return { x = base.x + offset.x, y = base.y + offset.y, z = base.z + offset.z }
    elseif corr_type == "quat" then
        return {
            x = base.x + offset.x,
            y = base.y + offset.y,
            z = base.z + offset.z,
            w = base.w + offset.w,
        }
    end
end

-- Minimal RFC6902 apply for the operations a Plot server emits on state-patch
-- (add / replace / remove). Paths are JSON Pointers ("/a/b/0"). Operates on a
-- deep copy so the prior state is never mutated.
local function unescape_token(token)
    token = string.gsub(token, "~1", "/")
    token = string.gsub(token, "~0", "~")
    return token
end

local function split_pointer(pointer)
    local tokens = {}
    if pointer == "" or pointer == "/" then
        return tokens
    end
    for token in string.gmatch(pointer, "/([^/]*)") do
        tokens[#tokens + 1] = unescape_token(token)
    end
    return tokens
end

-- Resolve a JSON-Pointer array index (1-based for Lua) or table key.
local function pointer_key(parent, token)
    if type(parent) == "table" then
        local as_index = tonumber(token)
        -- Treat all-digit tokens as array indices into a 1-based Lua array.
        if as_index ~= nil and string.match(token, "^%d+$") then
            return as_index + 1, true
        end
    end
    return token, false
end

local function apply_one_patch(doc, op)
    local tokens = split_pointer(op.path)
    if #tokens == 0 then
        if op.op == "replace" or op.op == "add" then
            return op.value
        end
        return doc
    end
    local parent = doc
    for i = 1, #tokens - 1 do
        local key = pointer_key(parent, tokens[i])
        if type(parent) ~= "table" then
            return doc
        end
        parent = parent[key]
    end
    if type(parent) ~= "table" then
        return doc
    end
    local last, is_index = pointer_key(parent, tokens[#tokens])
    if op.op == "remove" then
        if is_index then
            table.remove(parent, last)
        else
            parent[last] = nil
        end
    elseif op.op == "add" or op.op == "replace" then
        parent[last] = op.value
    end
    return doc
end

local function apply_patch(doc, patch)
    local out = predictor_mod.deep_copy(doc or {})
    for i = 1, #patch do
        out = apply_one_patch(out, patch[i])
    end
    return out
end

-- On every applied (ts, state): feed clock + buffer, and if prediction is
-- attached, reconcile and record per-path drift.
local function on_snapshot(self, ts, state)
    self._clock:observe(now_ms(), ts)
    self._buffer:push(ts, state)
    if self._predictor ~= nil then
        for i = 1, #self._predicted_tracks do
            local t = self._predicted_tracks[i]
            t.previous_value = read_path(self._predictor:predicted_state(), t.path)
        end
        self._predictor:reconcile(state, self._last_acked_seq)
        local now = now_ms()
        for i = 1, #self._predicted_tracks do
            local t = self._predicted_tracks[i]
            local new_value = read_path(self._predictor:predicted_state(), t.path)
            local drift = compute_drift(t.corr_type, t.previous_value, new_value)
            if drift ~= nil then
                t.track:record(drift, now)
            end
        end
        for _, h in ipairs(self._handlers.predicted) do
            h(self._predictor:predicted_state(), ts, self._last_drift)
        end
    end
end

local function dispatch(self, env)
    if env.type == "message" then
        for _, h in ipairs(self._handlers.message) do h(env.from, env.data) end
    elseif env.type == "join" then
        for _, h in ipairs(self._handlers.join) do h(env.playerId) end
    elseif env.type == "leave" then
        for _, h in ipairs(self._handlers.leave) do h(env.playerId) end
    elseif env.type == "state-snapshot" then
        if env.lastAckedSeq ~= nil then self._last_acked_seq = env.lastAckedSeq end
        self.current_state = env.state
        on_snapshot(self, env.ts, self.current_state)
    elseif env.type == "state-patch" then
        if env.lastAckedSeq ~= nil then self._last_acked_seq = env.lastAckedSeq end
        self.current_state = apply_patch(self.current_state, env.patch)
        on_snapshot(self, env.ts, self.current_state)
    end
end

function M.new(player_id, transport)
    local self = {
        _player_id = player_id,
        _transport = transport,
        _handlers = { message = {}, join = {}, leave = {}, frame = {}, predicted = {} },
        current_state = nil,
        _buffer = snapshot_buffer.new(500),
        _clock = server_clock.new(),
        _interpolators = {},
        _adaptive = { enabled = false, gain = 1.5, max_extra_ms = 200 },
        _predictor = nil,
        _next_seq = 0,
        _last_acked_seq = 0,
        _last_drift = 0,
        _predicted_tracks = {},
        corrected_state = {},
    }

    self.send = function(_, data, channel)
        local env = { type = "message", channel = channel or "event", data = data }
        transport.send(json.encode(env))
    end

    self.on = function(_, evt, handler)
        table.insert(self._handlers[evt], handler)
    end

    self.leave = function() transport.close() end

    -- Interpolation -------------------------------------------------------

    self.interpolate = function(_, path, interp_type, render_delay)
        for i = 1, #self._interpolators do
            if self._interpolators[i]:path() == path then
                error("Room.interpolate: path already registered: " .. path)
            end
        end
        table.insert(self._interpolators,
            interpolator_mod.new(path, interp_type, render_delay or 100, self._buffer))
    end

    -- Sample interpolated state at a single path at an arbitrary past server
    -- timestamp — the rendering-side analogue of the server's `ctx.rewindTo`.
    -- Reuses the same buffer + lerp + wildcard resolver as the live frame loop;
    -- pure read, never touches the frame loop or correction state.
    --
    -- `at_server_ts` is in the server time domain (same as snapshot ts); convert
    -- a client time with `client_now - room:server_clock_offset()`. Returns a
    -- single value for a plain path, a table keyed by resolved path for a "*"
    -- wildcard, or nil when `at_server_ts` is outside the buffer's horizon.
    self.sample_at = function(_, path, interp_type, at_server_ts)
        return sampler.sample_at(self._buffer, path, interp_type, at_server_ts)
    end

    -- Bind a rewind handle to a fixed past server timestamp so callers can read
    -- several paths at one frozen instant via handle:sample(path, type). Thin
    -- wrapper over the same buffer lookup + lerp as sample_at.
    self.rewind_to = function(_, at_server_ts)
        return sampler.rewind(self._buffer, at_server_ts)
    end

    -- Current median client->server clock offset (client_now - server_ts).
    self.server_clock_offset = function(_)
        return self._clock:offset()
    end

    self.set_adaptive_smoothing = function(_, opts)
        self._adaptive = {
            enabled = opts.enabled,
            gain = opts.gain or self._adaptive.gain,
            max_extra_ms = opts.max_extra_ms or self._adaptive.max_extra_ms,
        }
    end

    -- Extra render delay (ms) from live jitter: clamp(gain*jitter, 0, max).
    self.adaptive_extra_delay = function(_)
        if not self._adaptive.enabled then
            return 0
        end
        local raw = self._adaptive.gain * self._clock:jitter()
        return math.max(0, math.min(self._adaptive.max_extra_ms, raw))
    end

    -- Advance one render frame. `now` is wall-clock ms (defaults to now_ms()).
    self.tick_frame = function(_, now)
        now = now or now_ms()
        if #self._handlers.frame > 0 and #self._interpolators > 0 then
            local offset = self._clock:offset()
            local min_delay = math.huge
            for i = 1, #self._interpolators do
                min_delay = math.min(min_delay, self._interpolators[i]:render_delay())
            end
            local target = now - offset - min_delay - self:adaptive_extra_delay()
            local interpolated = {}
            for i = 1, #self._interpolators do
                local values = self._interpolators[i]:tick(target)
                for k, v in pairs(values) do
                    interpolated[k] = v
                end
            end
            for _, h in ipairs(self._handlers.frame) do
                h(interpolated, target)
            end
        end
        if self._predictor ~= nil then
            for i = 1, #self._predicted_tracks do
                local t = self._predicted_tracks[i]
                local base = read_path(self._predictor:predicted_state(), t.path)
                local off = t.track:read(now)
                self.corrected_state[t.path] = apply_offset(t.corr_type, base, off)
            end
        end
    end

    -- Optional convenience loop. Prefer calling tick_frame(now) from update(dt).
    -- Uses Defold's `timer` module (accessed via _G so luacheck need not know
    -- the Defold global). interval_ms defaults to 16 (~60fps).
    self.start_frame_loop = function(_, interval_ms)
        self:stop_frame_loop()
        local timer_api = _G.timer
        if timer_api == nil then
            error("Room.start_frame_loop: Defold `timer` module unavailable; "
                .. "call tick_frame(now) from your script's update(dt) instead")
        end
        local seconds = (interval_ms or 16) / 1000
        self._frame_timer = timer_api.delay(seconds, true, function()
            self:tick_frame()
        end)
    end

    self.stop_frame_loop = function(_)
        if self._frame_timer ~= nil then
            local timer_api = _G.timer
            if timer_api ~= nil then
                timer_api.cancel(self._frame_timer)
            end
            self._frame_timer = nil
        end
    end

    -- Prediction ----------------------------------------------------------

    -- predict_fn(state, input, player) -> state. Engine deviation from the TS
    -- attachHandler: engines cannot run the TS handler module, so the caller
    -- supplies the onMessage transition directly.
    self.attach_prediction = function(_, initial_state, predict_fn)
        if self._predictor ~= nil then
            error("Room.attach_prediction: prediction already attached")
        end
        local player = { id = self._player_id, joinedAt = now_ms() }
        local predictor = predictor_mod.new(predict_fn, player)
        predictor.on_reconcile = function(e) self._last_drift = e.drift end
        local seed = self.current_state
        if seed == nil then seed = initial_state end
        predictor:set_authoritative(seed)
        self._predictor = predictor
    end

    self.predicted_state = function(_)
        if self._predictor == nil then
            return nil
        end
        return self._predictor:predicted_state()
    end

    self.corrected_state_table = function(_)
        return self.corrected_state
    end

    -- Apply an input locally, send it with its _seq, and fire the predicted
    -- callback. channel defaults to "event".
    self.send_predicted = function(_, input, channel)
        local predictor = self._predictor
        if predictor == nil then
            error("Room.send_predicted: attach_prediction must be called first")
        end
        self._next_seq = self._next_seq + 1
        local seq = self._next_seq
        predictor:apply({ seq = seq, input = input })
        for i = 1, #self._predicted_tracks do
            local t = self._predicted_tracks[i]
            self.corrected_state[t.path] = read_path(predictor:predicted_state(), t.path)
        end
        local env = {
            type = "message",
            channel = channel or "event",
            data = input,
            _seq = seq,
            clientTs = now_ms(),
        }
        transport.send(json.encode(env))
        for _, h in ipairs(self._handlers.predicted) do
            h(predictor:predicted_state(), now_ms(), 0)
        end
    end

    -- Register a predicted path for smoothing. correction_ms defaults to 100.
    self.predict = function(_, path, corr_type, correction_ms)
        if self._predictor == nil then
            error("Room.predict: attach_prediction must be called first")
        end
        for i = 1, #self._predicted_tracks do
            if self._predicted_tracks[i].path == path then
                error("Room.predict: path already registered: " .. path)
            end
        end
        table.insert(self._predicted_tracks, {
            path = path,
            corr_type = corr_type,
            track = correction_track.new(corr_type, correction_ms or 100),
            previous_value = read_path(self._predictor:predicted_state(), path),
        })
        self.corrected_state[path] = read_path(self._predictor:predicted_state(), path)
    end

    -- Inbound wiring ------------------------------------------------------

    transport.on_message = function(msg)
        local env = json.decode(msg)
        if env then dispatch(self, env) end
    end

    return self
end

return M
