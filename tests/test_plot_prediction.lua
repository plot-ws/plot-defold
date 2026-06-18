-- Standalone pure-Lua tests for the Plot interpolation + prediction modules.
-- Run from anywhere with: lua test_plot_prediction.lua
-- (Not part of defold-ci, which only runs luac -p + luacheck.)

-- Resolve `require("plot.X")` against sdks/defold/plot regardless of CWD by
-- deriving the SDK root from this file's own location.
local here = arg and arg[0] or "test_plot_prediction.lua"
local dir = string.match(here, "^(.*[/\\])") or "./"
local sdk_root = dir .. "../"
package.path = sdk_root .. "?.lua;" .. package.path

local lerp = require("plot.interpolation.lerp")
local snapshot_buffer = require("plot.interpolation.snapshot_buffer")
local server_clock = require("plot.interpolation.server_clock")
local path_resolver = require("plot.interpolation.path_resolver")
local interpolator_mod = require("plot.interpolation.interpolator")
local input_queue = require("plot.prediction.input_queue")
local predictor_mod = require("plot.prediction.predictor")
local correction_track = require("plot.prediction.correction_track")

local passed = 0
local failed = 0

local function approx(a, b, eps)
    eps = eps or 1e-9
    return math.abs(a - b) <= eps
end

local function check(name, cond)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        print("FAIL: " .. name)
    end
end

-- lerp ---------------------------------------------------------------------
check("lerp_number midpoint", approx(lerp.lerp_number(0, 10, 0.5), 5))
check("lerp_number endpoint", approx(lerp.lerp_number(2, 8, 1), 8))
do
    local v = lerp.lerp_vec2({ x = 0, y = 0 }, { x = 4, y = 8 }, 0.25)
    check("lerp_vec2", approx(v.x, 1) and approx(v.y, 2))
end
do
    local v = lerp.lerp_vec3({ x = 0, y = 0, z = 0 }, { x = 2, y = 4, z = 6 }, 0.5)
    check("lerp_vec3", approx(v.x, 1) and approx(v.y, 2) and approx(v.z, 3))
end
do
    -- slerp endpoints exact
    local a = { x = 0, y = 0, z = 0, w = 1 }
    local b = { x = 0, y = 0, z = 0, w = 1 }
    local q = lerp.lerp_quat(a, b, 0.5)
    check("lerp_quat identical", approx(q.w, 1))
    local q0 = lerp.lerp_quat(a, { x = 0, y = 1, z = 0, w = 0 }, 0)
    check("lerp_quat t=0 returns a", approx(q0.w, 1) and approx(q0.y, 0))
    -- 90deg rotation about Y, halfway should stay unit length
    local rot = { x = 0, y = math.sin(math.pi / 4), z = 0, w = math.cos(math.pi / 4) }
    local h = lerp.lerp_quat(a, rot, 0.5)
    local len = math.sqrt(h.x * h.x + h.y * h.y + h.z * h.z + h.w * h.w)
    check("lerp_quat stays unit", approx(len, 1, 1e-6))
end

-- snapshot buffer ----------------------------------------------------------
do
    local buf = snapshot_buffer.new(500)
    buf:push(1000, { p = 0 })
    buf:push(1100, { p = 10 })
    buf:push(1200, { p = 20 })
    check("buffer size", buf:size() == 3)
    check("buffer oldest", buf:oldest().ts == 1000)
    check("buffer newest", buf:newest().ts == 1200)
    -- out-of-order rejected
    buf:push(1150, { p = 99 })
    check("buffer rejects stale", buf:size() == 3)
    -- bracketing pair
    local pair = buf:lookup(1150)
    check("buffer bracket a", pair.a.ts == 1100)
    check("buffer bracket b", pair.b.ts == 1200)
    -- clamp left/right
    check("buffer clamp left", buf:lookup(500).b == nil and buf:lookup(500).a.ts == 1000)
    check("buffer clamp right", buf:lookup(9999).b == nil and buf:lookup(9999).a.ts == 1200)
    -- horizon eviction: anchor retained while next is stale
    local b2 = snapshot_buffer.new(100)
    b2:push(0, {})
    b2:push(50, {})
    b2:push(200, {})
    -- snaps[2].ts (50) < cutoff (200-100=100) -> head dropped
    check("buffer horizon evicts", b2:oldest().ts == 50)
end

-- server clock -------------------------------------------------------------
do
    local clk = server_clock.new()
    check("clock empty offset", clk:offset() == 0)
    check("clock empty jitter", clk:jitter() == 0)
    -- offsets of 100 each
    clk:observe(1100, 1000)
    clk:observe(1200, 1100)
    clk:observe(1300, 1200)
    check("clock steady offset", approx(clk:offset(), 100))
    check("clock steady jitter", approx(clk:jitter(), 0))
    -- odd window {10,50,30} -> sorted {10,30,50} -> median 30
    local clk2 = server_clock.new()
    clk2:observe(110, 100) -- 10
    clk2:observe(150, 100) -- 50
    clk2:observe(130, 100) -- 30
    check("clock median odd", approx(clk2:offset(), 30))
    check("clock jitter positive", clk2:jitter() > 0)
    -- even window {10,50,30,70} -> sorted {10,30,50,70} -> median (30+50)/2
    clk2:observe(170, 100) -- 70
    check("clock median even", approx(clk2:offset(), (30 + 50) / 2))
end

-- path resolver ------------------------------------------------------------
do
    local a = { players = { p1 = { x = 1 }, p2 = { x = 2 } } }
    local b = { players = { p1 = { x = 10 }, p2 = { x = 20 } } }
    local leaves = path_resolver.resolve("players.*.x", a, b)
    check("resolve wildcard count", #leaves == 2)
    check("resolve sorted path0", leaves[1].path == "players.p1.x")
    check("resolve value_a", leaves[1].value_a == 1 and leaves[1].value_b == 10)
    -- plain path
    local plain = path_resolver.resolve("players.p2.x", a, b)
    check("resolve plain", #plain == 1 and plain[1].value_b == 20)
    -- missing path -> nil
    local missing = path_resolver.resolve("nope.here", a, b)
    check("resolve missing nil", missing[1].value_a == nil)
end

-- interpolator -------------------------------------------------------------
do
    local buf = snapshot_buffer.new(500)
    buf:push(1000, { pos = { x = 0, y = 0 } })
    buf:push(1100, { pos = { x = 100, y = 0 } })
    local interp = interpolator_mod.new("pos", "vec2", 100, buf)
    local out = interp:tick(1050)
    check("interp midpoint x", approx(out["pos"].x, 50))
    -- clamp to single
    local out2 = interp:tick(900)
    check("interp clamp x", approx(out2["pos"].x, 0))
end

-- input queue --------------------------------------------------------------
do
    local q = input_queue.new()
    check("queue empty", q:size() == 0)
    check("queue no overflow", q:push({ seq = 1, input = "a" }) == false)
    q:push({ seq = 2, input = "b" })
    check("queue size 2", q:size() == 2)
    -- monotonic enforcement
    local ok = pcall(function() q:push({ seq = 1, input = "x" }) end)
    check("queue rejects non-increasing", ok == false)
    q:ack_up_to(1)
    check("queue ack drops", q:size() == 1 and q:pending()[1].seq == 2)
    -- overflow at cap 200
    local q2 = input_queue.new()
    local of = false
    for i = 1, 201 do
        of = q2:push({ seq = i, input = i })
    end
    check("queue overflow flag", of == true and q2:overflowed() == true)
    check("queue capped", q2:size() == 200)
    q2:clear()
    check("queue clear resets overflow", q2:size() == 0 and q2:overflowed() == false)
end

-- correction track ---------------------------------------------------------
do
    local tr = correction_track.new("number", 100)
    check("track no record zero", tr:read(0) == 0)
    tr:record(10, 1000)
    check("track at start full", tr:read(1000) == 10)
    check("track half decay", approx(tr:read(1050), 5))
    check("track after duration zero", tr:read(1100) == 0)
    -- hard clear after 1000ms
    tr:record(8, 2000)
    check("track read mid", approx(tr:read(2050), 4))
    check("track hard clear", tr:read(3001) == 0)
    -- vec2 scaling
    local tv = correction_track.new("vec2", 200)
    tv:record({ x = 20, y = 40 }, 0)
    local r = tv:read(100) -- k = 0.5
    check("track vec2 decay", approx(r.x, 10) and approx(r.y, 20))
end

-- predictor reconcile drift ------------------------------------------------
do
    -- predict_fn: move x by input.dx
    local function predict_fn(state, input, _player)
        state.x = (state.x or 0) + input.dx
        return state
    end
    local p = predictor_mod.new(predict_fn)
    p:set_authoritative({ x = 0 })
    p:apply({ seq = 1, input = { dx = 5 } })
    p:apply({ seq = 2, input = { dx = 5 } })
    check("predictor predicted advances", p:predicted_state().x == 10)
    -- server acks seq 1 and reports x=5 (matches replay of seq2 -> 10)
    local drift_seen = nil
    p.on_reconcile = function(e) drift_seen = e.drift end
    p:reconcile({ x = 5 }, 1)
    check("predictor reconcile state", p:predicted_state().x == 10)
    check("predictor zero drift on match", approx(drift_seen, 0))
    -- mismatched server (x=100) acks all -> predicted becomes 100, drift = |10-100|
    p:reconcile({ x = 100 }, 2)
    check("predictor drift magnitude", approx(drift_seen, 90))
    check("predictor adopts server", p:predicted_state().x == 100)
    -- authoritative untouched by predict_fn mutation (deep-copy guarantee)
    local auth = { x = 0, nested = { v = 1 } }
    local p2 = predictor_mod.new(function(s, _i, _pl) s.nested.v = 999; return s end)
    p2:set_authoritative(auth)
    p2:apply({ seq = 1, input = {} })
    check("predictor no auth mutation", auth.nested.v == 1)
end

-- json_diff_magnitude ------------------------------------------------------
do
    check("jdm equal", predictor_mod.json_diff_magnitude(5, 5) == 0)
    check("jdm number diff", predictor_mod.json_diff_magnitude(3, 7) == 4)
    check("jdm type mismatch", predictor_mod.json_diff_magnitude(1, "x") == 1)
    check("jdm nested",
        predictor_mod.json_diff_magnitude({ a = 1, b = 2 }, { a = 1, b = 5 }) == 3)
end

-- deep_copy ----------------------------------------------------------------
do
    local src = { a = 1, b = { c = 2 } }
    local cp = predictor_mod.deep_copy(src)
    cp.b.c = 99
    check("deep_copy independent", src.b.c == 2)
end

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
    os.exit(1)
end
