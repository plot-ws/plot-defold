-- Resolves dot-separated paths against two state trees, expanding a single
-- "*" wildcard over the union of child keys.
-- Ported from packages/client/src/interpolation/path.ts.
-- Returns a list of leaves: { path = <string>, value_a = <any>, value_b = <any> }.
local M = {}

local function split(pattern)
    local segs = {}
    for seg in string.gmatch(pattern .. ".", "(.-)%.") do
        segs[#segs + 1] = seg
    end
    return segs
end

-- Walk `state` down `segs` (a list of keys). Returns nil if any step is not a
-- table. Missing keys also yield nil, matching the TS `undefined` behavior.
local function walk(state, segs)
    local cur = state
    for i = 1, #segs do
        if type(cur) ~= "table" then
            return nil
        end
        cur = cur[segs[i]]
    end
    return cur
end

local function slice(list, from_idx, to_idx)
    local out = {}
    for i = from_idx, to_idx do
        out[#out + 1] = list[i]
    end
    return out
end

local function index_of_star(segs)
    for i = 1, #segs do
        if segs[i] == "*" then
            return i
        end
    end
    return nil
end

local function concat_path(head, key, tail)
    local parts = {}
    for i = 1, #head do
        parts[#parts + 1] = head[i]
    end
    parts[#parts + 1] = key
    for i = 1, #tail do
        parts[#parts + 1] = tail[i]
    end
    return table.concat(parts, ".")
end

function M.resolve(pattern, a, b)
    local segs = split(pattern)
    local wildcard_count = 0
    for i = 1, #segs do
        if segs[i] == "*" then
            wildcard_count = wildcard_count + 1
        end
    end
    if wildcard_count > 1 then
        error("resolve: multi-wildcard patterns are not supported: " .. pattern)
    end
    local star = index_of_star(segs)
    if star == nil then
        return { { path = pattern, value_a = walk(a, segs), value_b = walk(b, segs) } }
    end
    local head = slice(segs, 1, star - 1)
    local tail = slice(segs, star + 1, #segs)
    local a_parent = walk(a, head)
    local b_parent = walk(b, head)
    local keys = {}
    local seen = {}
    if type(a_parent) == "table" then
        for k in pairs(a_parent) do
            if not seen[k] then
                seen[k] = true
                keys[#keys + 1] = k
            end
        end
    end
    if type(b_parent) == "table" then
        for k in pairs(b_parent) do
            if not seen[k] then
                seen[k] = true
                keys[#keys + 1] = k
            end
        end
    end
    local out = {}
    for i = 1, #keys do
        local k = keys[i]
        local a_child = (type(a_parent) == "table") and a_parent[k] or nil
        local b_child = (type(b_parent) == "table") and b_parent[k] or nil
        out[#out + 1] = {
            path = concat_path(head, tostring(k), tail),
            value_a = walk(a_child, tail),
            value_b = walk(b_child, tail),
        }
    end
    table.sort(out, function(x, y) return x.path < y.path end)
    return out
end

return M
