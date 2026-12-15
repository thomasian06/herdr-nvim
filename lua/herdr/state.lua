local core = require("herdr.core")
local M = {}
local listeners, waiters = {}, {}
local started, busy, dirty = false, false, false
local generation = 0

local function publish(snapshot, err)
    local changed = not vim.deep_equal(snapshot, M.snapshot) or err ~= M.error
    M.snapshot, M.error = snapshot, err
    if changed then
        for cb in pairs(listeners) do
            cb(snapshot, err)
        end
        vim.cmd("redrawstatus")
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
        -- Size, focus and foreground updates can be very frequent; they don't
        -- change the tree (projects intentionally use the launch directory).
        if queued or ev.type == "size" or ev.type == "foreground" or ev.type == "focus" then
            return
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

function M.label(t)
    return M.text(t.name) or (M.text(t.title) ~= "" and M.text(t.title)) or t.address
end

function M.project(t)
    return M.text(t.cwd) or "(no directory)"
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
function M.status(t)
    local word = type(t.status) == "table" and M.text(t.status.state) or nil
    return status[word] or status.unknown, word
end

return M
