-- Lerp helpers for snapshot interpolation.
-- Vectors and quaternions are plain tables: {x=, y=[, z=][, w=]}.
-- Ported from packages/client/src/interpolation/lerp/*.ts.
local M = {}

local DOT_THRESHOLD = 0.9995

function M.lerp_number(a, b, t)
    return a + (b - a) * t
end

function M.lerp_vec2(a, b, t)
    return {
        x = a.x + (b.x - a.x) * t,
        y = a.y + (b.y - a.y) * t,
    }
end

function M.lerp_vec3(a, b, t)
    return {
        x = a.x + (b.x - a.x) * t,
        y = a.y + (b.y - a.y) * t,
        z = a.z + (b.z - a.z) * t,
    }
end

local function normalize_quat(q)
    local len = math.sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
    if len == 0 then
        error("cannot normalize a zero quaternion")
    end
    return { x = q.x / len, y = q.y / len, z = q.z / len, w = q.w / len }
end

-- Spherical linear interpolation, short-path. Mirrors lerpQuat in quat.ts:
-- endpoints are returned exactly, near-parallel quats fall back to a
-- normalized linear blend, otherwise the trigonometric slerp is used.
function M.lerp_quat(a, b, t)
    local dot = a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w
    local bx, by, bz, bw = b.x, b.y, b.z, b.w
    if dot < 0 then
        dot = -dot
        bx, by, bz, bw = -bx, -by, -bz, -bw
    end
    if t <= 0 then
        return { x = a.x, y = a.y, z = a.z, w = a.w }
    end
    if t >= 1 then
        return { x = bx, y = by, z = bz, w = bw }
    end
    if dot > DOT_THRESHOLD then
        return normalize_quat({
            x = a.x + (bx - a.x) * t,
            y = a.y + (by - a.y) * t,
            z = a.z + (bz - a.z) * t,
            w = a.w + (bw - a.w) * t,
        })
    end
    local theta0 = math.acos(dot)
    local sin_theta0 = math.sin(theta0)
    local theta = theta0 * t
    local sin_theta = math.sin(theta)
    local s0 = math.cos(theta) - (dot * sin_theta) / sin_theta0
    local s1 = sin_theta / sin_theta0
    return {
        x = s0 * a.x + s1 * bx,
        y = s0 * a.y + s1 * by,
        z = s0 * a.z + s1 * bz,
        w = s0 * a.w + s1 * bw,
    }
end

-- Dispatch a lerp by interpolation type name.
function M.lerp_by_type(interp_type, a, b, t)
    if interp_type == "number" then
        return M.lerp_number(a, b, t)
    elseif interp_type == "vec2" then
        return M.lerp_vec2(a, b, t)
    elseif interp_type == "vec3" then
        return M.lerp_vec3(a, b, t)
    elseif interp_type == "quat" then
        return M.lerp_quat(a, b, t)
    end
    error("lerp_by_type: unknown type " .. tostring(interp_type))
end

return M
