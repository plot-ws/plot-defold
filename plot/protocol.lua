-- AUTO-GENERATED — do not edit. Run `pnpm --filter @plot/protocol codegen`.
-- SCHEMA_VERSION = v1b.0
local M = {}

M.SCHEMA_VERSION = "v1b.0"
M.CHANNELS = { state = true, event = true, chat = true, unreliable = true }

function M.connect_request(app_key, player_id, token)
    return { app_key = app_key, player_id = player_id, token = token }
end

function M.client_message(channel, data)
    return { type = "message", channel = channel or "event", data = data }
end

function M.join(player_id, players, ts)
    return { type = "join", playerId = player_id, players = players, ts = ts }
end

function M.leave(player_id, players, ts)
    return { type = "leave", playerId = player_id, players = players, ts = ts }
end

function M.message(from, channel, data, ts)
    return { type = "message", from = from, channel = channel, data = data, ts = ts }
end

function M.state_snapshot(state, ts)
    return { type = "state-snapshot", state = state, ts = ts }
end

function M.state_patch(patch, ts)
    return { type = "state-patch", patch = patch, ts = ts }
end

function M.reconnect_token(token, expires_at)
    return { type = "reconnect-token", token = token, expiresAt = expires_at }
end

function M.error(code, message)
    return { type = "error", code = code, message = message }
end

function M.validate_envelope(env)
    if type(env) ~= "table" then return false, "not a table" end
    if type(env.type) ~= "string" then return false, "missing type" end
    if not M.CHANNELS and false then return false, "" end
    return true
end

return M
