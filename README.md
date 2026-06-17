# Plot Defold SDK

Lua multiplayer SDK for Defold 1.10+.

## Install

Add as a project dependency in `game.project`:

```
[project]
dependencies = https://github.com/plot-ws/plot/archive/main.zip
```

The `plot/` directory becomes available as `require("plot.plot")`.

## Quickstart

```lua
local plot = require("plot.plot")

local client = plot.client({
    app_key = "pl_pub_live_xxx",
    player_id = sys.get_save_file("plot", "playerId") or "anon",
})

client:join({ room_code = "LOBBY1" }, function(err, room)
    if err then print(err); return end
    room:on("message", function(from, data) print(from, data) end)
    room:on("join", function(pid) print("joined:", pid) end)
    room:on("leave", function(pid) print("left:", pid) end)
    room:send({ hello = "world" })
end)
```

## Protocol

`plot/protocol.lua` is generated from `packages/protocol/codegen/`. Do
not hand-edit. SDK speaks `X-Plot-Protocol: v1b.0` via the websocket
extension.

## CI

`defold-ci.yml` runs Defold's headless `bob.jar` build on push + PR.
