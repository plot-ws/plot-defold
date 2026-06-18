-- Standalone pure-Lua tests for the Plot client-side rewind / point-sampling
-- helpers. Run from anywhere with: lua test_sample_at.lua
-- (Not part of defold-ci, which only runs luac -p + luacheck.)
-- Mirrors packages/client/test/interpolation/sampler.test.ts.

-- Resolve `require("plot.X")` against sdks/defold/plot regardless of CWD by
-- deriving the SDK root from this file's own location.
local here = arg and arg[0] or "test_sample_at.lua"
local dir = string.match(here, "^(.*[/\\])") or "./"
local sdk_root = dir .. "../"
package.path = sdk_root .. "?.lua;" .. package.path

local snapshot_buffer = require("plot.interpolation.snapshot_buffer")
local sampler = require("plot.interpolation.sampler")

local passed = 0
local failed = 0

local function approx(a, b, eps)
    eps = eps or 1e-9
    return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= eps
end

local function check(name, cond)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        print("FAIL: " .. name)
    end
end

local function vec2_buffer()
    local buf = snapshot_buffer.new(500)
    buf:push(100, { positions = { p1 = { x = 0, y = 0 }, p2 = { x = 100, y = 0 } } })
    buf:push(200, { positions = { p1 = { x = 10, y = 20 }, p2 = { x = 80, y = 40 } } })
    return buf
end

-- plain-path midpoint interpolation ----------------------------------------
do
    local buf = vec2_buffer()
    local v = sampler.sample_at(buf, "positions.p1", "vec2", 150)
    check("plain midpoint x", approx(v.x, 5))
    check("plain midpoint y", approx(v.y, 10))
end

-- number off-centre --------------------------------------------------------
do
    local buf = snapshot_buffer.new(500)
    buf:push(0, { score = 0 })
    buf:push(100, { score = 50 })
    check("number off-centre", approx(sampler.sample_at(buf, "score", "number", 25), 12.5))
end

-- wildcard expansion -------------------------------------------------------
do
    local buf = vec2_buffer()
    local m = sampler.sample_at(buf, "positions.*", "vec2", 150)
    check("wildcard p1 x", approx(m["positions.p1"].x, 5))
    check("wildcard p1 y", approx(m["positions.p1"].y, 10))
    check("wildcard p2 x", approx(m["positions.p2"].x, 90))
    check("wildcard p2 y", approx(m["positions.p2"].y, 20))
    -- exactly two leaves
    local n = 0
    for _ in pairs(m) do n = n + 1 end
    check("wildcard leaf count", n == 2)
end

-- out-of-horizon -> nil ----------------------------------------------------
do
    local buf = vec2_buffer()
    check("before horizon nil", sampler.sample_at(buf, "positions.p1", "vec2", 50) == nil)
    check("after horizon nil", sampler.sample_at(buf, "positions.p1", "vec2", 250) == nil)
    check("wildcard out-of-horizon nil", sampler.sample_at(buf, "positions.*", "vec2", 9999) == nil)
end

-- empty buffer -> nil ------------------------------------------------------
do
    local buf = snapshot_buffer.new(500)
    check("empty buffer nil", sampler.sample_at(buf, "positions.p1", "vec2", 150) == nil)
end

-- absent plain path -> nil -------------------------------------------------
do
    local buf = vec2_buffer()
    check("absent plain path nil", sampler.sample_at(buf, "positions.ghost", "vec2", 150) == nil)
end

-- endpoint exactness -------------------------------------------------------
do
    local buf = vec2_buffer()
    local newest = sampler.sample_at(buf, "positions.p1", "vec2", 200)
    check("endpoint newest x", approx(newest.x, 10) and approx(newest.y, 20))
    local oldest = sampler.sample_at(buf, "positions.p1", "vec2", 100)
    check("endpoint oldest x", approx(oldest.x, 0) and approx(oldest.y, 0))
end

-- wildcard present-side ----------------------------------------------------
do
    local buf = snapshot_buffer.new(500)
    buf:push(100, { positions = {} })
    buf:push(200, { positions = { p1 = { x = 5, y = 5 } } })
    local m = sampler.sample_at(buf, "positions.*", "vec2", 150)
    check("present side x", approx(m["positions.p1"].x, 5) and approx(m["positions.p1"].y, 5))
end

-- rewind handle: multiple paths at one timestamp ---------------------------
do
    local buf = vec2_buffer()
    local r = sampler.rewind(buf, 150)
    check("rewind at_server_ts", r.at_server_ts == 150)
    local p1 = r:sample("positions.p1", "vec2")
    local p2 = r:sample("positions.p2", "vec2")
    check("rewind p1 x", approx(p1.x, 5))
    check("rewind p2 x", approx(p2.x, 90))
    local m = r:sample("positions.*", "vec2")
    local n = 0
    for _ in pairs(m) do n = n + 1 end
    check("rewind wildcard count", n == 2)
end

-- rewind outside horizon ---------------------------------------------------
do
    local buf = vec2_buffer()
    local r = sampler.rewind(buf, 10)
    check("rewind plain out nil", r:sample("positions.p1", "vec2") == nil)
    check("rewind wildcard out nil", r:sample("positions.*", "vec2") == nil)
end

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
    os.exit(1)
end
