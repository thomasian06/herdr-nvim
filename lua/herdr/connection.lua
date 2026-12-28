local config = require("herdr.config")
local core = require("herdr.core")
local state = require("herdr.state")
local M = {}

local function profile(name)
    for _, p in ipairs(config.options.profiles) do
        if p.name == name then
            return p
        end
    end
    if name == "local" then
        return { name = "local" }
    end
end

local function report(err)
    vim.notify("Herdr: " .. err, vim.log.levels.ERROR)
end

function M.select(name, cb)
    if name and name ~= "" then
        local p = profile(name)
        if p then
            return cb(p)
        end
        return report("Unknown profile: " .. name)
    end
    local choices = { profile("local") }
    vim.list_extend(choices, config.options.profiles)
    vim.ui.select(choices, {
        prompt = "Herdr profile",
        format_item = function(p)
            return p.name
        end,
    }, function(p)
        if p then
            cb(p)
        end
    end)
end

local function matches(p, machine)
    return not machine.via
        and machine.target == p.remote
        and (machine.session ~= vim.NIL and machine.session or nil) == p.core_session
end

local function mismatch(p)
    report("Core machine " .. p.name .. " does not match the profile")
end

local function use(p)
    state.when_snapshot(function(snapshot, err)
        if not snapshot then
            return report(err)
        end
        if not p.remote then
            M.active = p
            return
        end
        for _, machine in ipairs(snapshot.machines or {}) do
            if machine.name == p.name then
                if not matches(p, machine) then
                    return mismatch(p)
                end
                M.active = p
                return
            end
        end
        report("Machine not registered. Run :Herdr init " .. p.name)
    end)
end

function M.connect(name)
    M.select(name, use)
end

local function register(p)
    local args = core.command("machine", "add", "--json", "--name", p.name)
    if p.core_session then
        vim.list_extend(args, { "--session", p.core_session })
    end
    vim.list_extend(args, { "--", p.remote })
    -- Never pass --install: 0.1.23's cross-platform install path is not a
    -- prerequisite for registering an already provisioned Linux Core.
    local ok, err = pcall(vim.system, args, { text = true, timeout = 30000 }, function(result)
        vim.schedule(function()
            if result.code ~= 0 then
                local message = vim.trim((result.stderr or "") .. "\n" .. (result.stdout or ""))
                return report("hc machine add failed: " .. message)
            end
            -- Wait for a fresh inventory rather than validating against a
            -- snapshot taken before registration.
            M.active = p
            state.refresh()
            state.start()
        end)
    end)
    if not ok then
        report(tostring(err))
    end
end

function M.init(name)
    M.select(name, function(p)
        if not p.remote then
            return use(p)
        end
        require("herdr.api").request("machine.list", nil, function(err, list)
            if err then
                return report(err)
            end
            for _, machine in ipairs(list.machines or {}) do
                if machine.name == p.name then
                    if not matches(p, machine) then
                        return mismatch(p)
                    end
                    M.active = p
                    state.refresh()
                    return
                end
            end
            register(p)
        end)
    end)
end

function M.reconnect()
    state.stop()
    state.start()
    state.when_snapshot(function(snapshot)
        if not snapshot then
            return
        end
        require("herdr.terminal").reattach_visible()
    end)
end

return M
