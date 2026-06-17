local M = {}
local websocket = require("websocket.client")

function M.open(ws_url, room_code, token, callbacks)
    local url = ws_url .. "?roomCode=" .. room_code .. "&token=" .. token
    local connection = websocket.new(url, {
        ["X-Plot-Protocol"] = "v1b.0",
    })
    connection:on_message(function(msg) callbacks.on_message(msg) end)
    connection:on_close(function() callbacks.on_close() end)
    connection:connect()
    return {
        send = function(json) connection:send(json) end,
        close = function() connection:close() end,
    }
end

return M
