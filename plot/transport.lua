local M = {}
local websocket = require("websocket.client")

function M.open(ws_url, room_code, token, callbacks)
    local url = ws_url .. "?roomCode=" .. room_code .. "&token=" .. token
    local connection = websocket.new(url, {
        ["X-Plot-Protocol"] = "v1b.0",
    })
    -- `on_message`/`on_close` are mutable fields so the Room can install its
    -- dispatcher after open(); the initial `callbacks` act as defaults.
    local handle = {
        on_message = callbacks.on_message,
        on_close = callbacks.on_close,
        send = function(payload) connection:send(payload) end,
        close = function() connection:close() end,
    }
    connection:on_message(function(msg)
        if handle.on_message then handle.on_message(msg) end
    end)
    connection:on_close(function()
        if handle.on_close then handle.on_close() end
    end)
    connection:connect()
    return handle
end

return M
