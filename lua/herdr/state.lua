local core = require("herdr.core")
local M = {}
local listeners, waiters = {}, {}
local seen = {}
local started, busy, dirty = false, false, false
local generation = 0

local function changed()
    for cb in pairs(listeners) do
        cb(M.snapshot, M.error)
    end
    vim.cmd("redrawstatus")
end

local function publish(snapshot, err)
    local dirty_snapshot = not vim.deep_equal(snapshot, M.snapshot) or err ~= M.error
    M.snapshot, M.error = snapshot, err
    if dirty_snapshot then
        changed()
    end
    local ready = waiters
    waiters = {}
    for _, cb in ipairs(ready) do
        cb(snapshot, err)
    end
end

function M.on_change(cb)
    listeners[cb] = true
    return function()
        listeners[cb] = nil
    end
end

function M.refresh()
    if not started or not core.online() then
        return
    end
    if busy then
        dirty = true
        return
    end
    busy = true
    local current = generation
    core.request("terminal.list", nil, function(err, result)
        if current ~= generation then
            return
        end
        busy = false
        publish(result, err)
        if dirty then
            dirty = false
            M.refresh()
        end
    end)
end

function M.start()
    if started then
        return
    end
    started = true
    local current = generation
    local queued = false
    local function event(ev)
        if queued or ev.type == "size" or ev.type == "focus" then
            return
        end
        if ev.type == "foreground" then
            local t = M.terminal(ev.terminal)
            if t and type(ev.data) == "table" and ev.data.cwd == M.cwd(t) then
                return -- a new foreground process in the same directory
            end
        end
        queued = true
        vim.defer_fn(function()
            queued = false
            if current == generation then
                M.refresh()
            end
        end, 80)
    end
    local ok, err = core.start(event, function(reason)
        if current ~= generation then
            return
        end
        started, busy, dirty = false, false, false
        publish(nil, reason)
    end)
    if not ok then
        started = false
        return publish(nil, err)
    end
    M.refresh()
    -- Core's machine connection can change even without terminal events.
    local function tick()
        if not started or current ~= generation then
            return
        end
        M.refresh()
        vim.defer_fn(tick, 3000)
    end
    vim.defer_fn(tick, 3000)
end

function M.stop()
    generation = generation + 1
    started, busy, dirty = false, false, false
    core.close()
    publish(nil, "Disconnected")
end

function M.when_snapshot(cb)
    if M.snapshot then
        return cb(M.snapshot)
    end
    waiters[#waiters + 1] = cb
    M.start()
end

function M.terminal(address)
    for _, t in ipairs(M.snapshot and M.snapshot.terminals or {}) do
        if t.address == address then
            return t
        end
    end
end

function M.machine(address)
    return address:match("^([^/]+)/") or "local"
end

function M.text(value)
    return type(value) == "string" and value:gsub("%c", " ") or nil
end

M.display_name_label = "display_name"

function M.label(t)
    local display = type(t.labels) == "table" and M.text(t.labels[M.display_name_label])
    return (display ~= "" and display) or M.text(t.name) or (M.text(t.title) ~= "" and M.text(t.title)) or t.address
end

function M.cwd(t)
    local cwd = type(t.foreground) == "table" and t.foreground.cwd or nil
    if type(cwd) == "string" and cwd ~= "" then
        return cwd
    end
    return type(t.cwd) == "string" and t.cwd ~= "" and t.cwd or nil
end

function M.project(t)
    return M.text(M.cwd(t)) or "(no directory)"
end

function M.directory_leaf(path)
    return path:gsub("[/\\]+$", ""):match("[^/\\]+$") or path
end

function M.agent(t)
    return type(t.status) == "table" and M.text(t.status.app) or nil
end

local status = {
    idle = { icon = "○", hl = "HerdrIdle" },
    working = { icon = "●", hl = "HerdrWorking" },
    done = { icon = "●", hl = "HerdrDone" },
    blocked = { icon = "●", hl = "HerdrBlocked" },
    error = { icon = "●", hl = "HerdrError" },
    unknown = { icon = "·", hl = "HerdrUnknown" },
}
local function was_seen(t)
    local ack = t.address and seen[t.address]
    return ack and ack.created_ms == t.created_ms and ack.turn == t.turn and ack.status_ms == t.status_ms
end

function M.mark_seen(address)
    local t = M.terminal(address)
    if t and type(t.status) == "table" and t.status.state == "done" and not was_seen(t) then
        seen[address] = { created_ms = t.created_ms, turn = t.turn, status_ms = t.status_ms }
        changed()
    end
end

function M.status(t)
    local word = type(t.status) == "table" and M.text(t.status.state) or nil
    if word == "done" and was_seen(t) then
        word = "idle"
    end
    return status[word] or status.unknown, word
end

-- A live terminal waiting for input takes precedence over a reported error.
function M.attention(snapshot)
    snapshot = snapshot or M.snapshot
    local first, count, rank = nil, 0, math.huge
    for _, t in ipairs(snapshot and snapshot.terminals or {}) do
        local word = type(t.status) == "table" and t.status.state
        local next_rank = word == "blocked" and 1 or word == "error" and 2 or nil
        if t.state == "live" and next_rank then
            count = count + 1
            if next_rank < rank then
                first, rank = t, next_rank
            end
        end
    end
    return first, count
end

return M
