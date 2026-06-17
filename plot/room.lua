local M = {}

local function dispatch(self, env)
    if env.type == "message" then
        for _, h in ipairs(self._handlers.message) do h(env.from, env.data) end
    elseif env.type == "join" then
        for _, h in ipairs(self._handlers.join) do h(env.playerId) end
    elseif env.type == "leave" then
        for _, h in ipairs(self._handlers.leave) do h(env.playerId) end
    end
end

function M.new(player_id, transport)
    local self = {
        _player_id = player_id,
        _transport = transport,
        _handlers = { message = {}, join = {}, leave = {} },
    }
    self.send = function(_, data, channel)
        local env = { type = "message", channel = channel or "event", data = data }
        transport.send(json.encode(env))
    end
    self.on = function(_, evt, handler)
        table.insert(self._handlers[evt], handler)
    end
    self.leave = function() transport.close() end
    transport.on_message = function(msg)
        local env = json.decode(msg)
        if env then dispatch(self, env) end
    end
    return self
end

return M
