local M = {}
local transport_mod = require("plot.transport")
local room_mod = require("plot.room")

function M.client(opts)
    local self = {
        _app_key = opts.app_key,
        _player_id = opts.player_id,
        _api_url = opts.api_url or "https://api.plot.ws",
    }
    self.join = function(_, join_opts, callback)
        http.request(self._api_url .. "/v1/connect", "POST",
            function(_, _, response)
                if response.status ~= 200 then return callback("connect failed") end
                local payload = json.decode(response.response)
                local transport = transport_mod.open(payload.wsUrl, join_opts.room_code, payload.token, {
                    on_message = function() end,
                    on_close = function() end,
                })
                callback(nil, room_mod.new(self._player_id, transport))
            end,
            { ["Content-Type"] = "application/json" },
            json.encode({ appKey = self._app_key, playerId = self._player_id }))
    end
    return self
end

return M
