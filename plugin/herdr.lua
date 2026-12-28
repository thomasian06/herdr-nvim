if vim.g.loaded_herdr_nvim then
    return
end
vim.g.loaded_herdr_nvim = true

local commands = {
    init = "init",
    connect = "connect",
    reconnect = "reconnect",
    toggle = "toggle",
    tree = "open_tree",
    pick = "pick",
    refresh = "refresh",
    paths = "paths",
    explore = "explore",
    launch = "launch",
    attach = "open",
    open = "open",
    stop = "stop",
    detach = "detach",
    rename = "rename",
    ["rename-machine"] = "rename_machine",
    preview = "preview",
}

local function candidates(prefix)
    return vim.tbl_filter(function(s)
        return vim.startswith(s, prefix)
    end, vim.tbl_keys(commands))
end

vim.api.nvim_create_user_command("Herdr", function(opts)
    local sub, arg = opts.args:match("^(%S+)%s*(.*)$")
    sub = sub or "toggle"
    arg = arg ~= "" and arg or nil
    if sub == "compose" then
        return require("herdr.compose").open(arg)
    end
    local method = commands[sub]
    if not method then
        return vim.notify("Herdr: unknown command " .. sub, vim.log.levels.ERROR)
    end
    if (method == "open" or method == "preview") and not arg then
        return vim.notify("Usage: Herdr " .. sub .. " <address>", vim.log.levels.ERROR)
    end
    if method == "pick" then
        arg = nil
    end
    require("herdr")[method](arg)
end, {
    nargs = "*",
    complete = function(lead, line)
        local sub = line:match("^%s*Herdr%s+(%S+)%s+")
        if not sub then
            local out = candidates(lead)
            if vim.startswith("compose", lead) then
                out[#out + 1] = "compose"
            end
            table.sort(out)
            return out
        end
        local out = {}
        if sub == "connect" or sub == "init" then
            for _, p in ipairs(require("herdr.config").options.profiles) do
                out[#out + 1] = p.name
            end
            out[#out + 1] = "local"
        elseif sub == "paths" then
            out = { "short", "full" }
        elseif sub == "rename-machine" and not line:match("^%s*Herdr%s+rename%-machine%s+%S+%s") then
            local snap = require("herdr.state").snapshot
            for _, machine in ipairs(snap and snap.machines or {}) do
                if machine.name ~= "local" then
                    out[#out + 1] = machine.name
                end
            end
        elseif
            vim.tbl_contains({ "open", "attach", "preview", "stop", "detach", "compose", "rename" }, sub)
            and not line:match("^%s*Herdr%s+rename%s+%S+%s")
        then
            local snap = require("herdr.state").snapshot
            for _, t in ipairs(snap and snap.terminals or {}) do
                out[#out + 1] = t.address
            end
        end
        return vim.tbl_filter(function(s)
            return vim.startswith(s, lead)
        end, out)
    end,
})
