local config = require("herdr.config")
local state = require("herdr.state")
local connection = require("herdr.connection")
local api = require("herdr.api")
local M = {}

local function report(err)
    vim.notify("Herdr: " .. err, vim.log.levels.ERROR)
end

function M.setup(opts)
    config.setup(opts)
    local keys = config.options.keymaps
    for action, cmd in pairs({
        toggle = "toggle",
        pick = "pick",
        connect = "connect",
        launch = "launch",
        compose = "compose",
    }) do
        if keys and keys[action] then
            vim.keymap.set(
                "n",
                keys[action],
                "<cmd>Herdr " .. cmd .. "<cr>",
                { desc = "Herdr " .. action, silent = true }
            )
        end
    end
    local group = vim.api.nvim_create_augroup("herdr_core", { clear = true })
    vim.api.nvim_create_autocmd("VimLeavePre", {
        group = group,
        callback = function()
            require("herdr.core").close()
        end,
    })
    local function autoconnect()
        if type(vim.g.herdr_connection) == "string" and vim.g.herdr_connection ~= "" then
            M.connect(vim.g.herdr_connection)
        end
    end
    if vim.v.vim_did_enter == 1 then
        vim.schedule(autoconnect)
    else
        vim.api.nvim_create_autocmd("VimEnter", { group = group, once = true, callback = autoconnect })
    end
end

M.connect = connection.connect
M.init = connection.init
M.reconnect = connection.reconnect

function M.toggle()
    require("herdr.tree").toggle()
end
function M.open_tree()
    require("herdr.tree").open()
end
function M.paths(mode)
    require("herdr.tree").paths(mode)
end
function M.pick(opts)
    require("herdr.picker").open(opts)
end
function M.refresh()
    state.start()
    state.refresh()
end

function M.open(address, opts)
    return state.when_snapshot(function(snapshot, err)
        if not snapshot then
            return report(err)
        end
        if state.terminal(address) then
            return require("herdr.terminal").open(address, opts)
        end
        -- An externally launched terminal may not have reached our inventory yet.
        api.request("terminal.get", { terminal = address }, function(get_err, t)
            if get_err or t.state ~= "live" then
                return report(get_err or ("Terminal is not live: " .. address))
            end
            state.refresh()
            require("herdr.terminal").open(t.address, opts)
        end)
    end)
end

function M.launch(line, opts)
    local context = vim.bo.filetype == "herdr" and require("herdr.tree").context() or {}
    opts = vim.tbl_extend("force", { machine = context.machine, cwd = context.cwd }, opts or {})
    state.when_snapshot(function(snapshot, err)
        if not snapshot then
            return report(err)
        end
        local active = connection.active or {}
        local machine = opts.machine or active.name or "local"
        local cwd = opts.cwd
        local function submit(command)
            if not opts.shell and (not command or vim.trim(command) == "") then
                return
            end
            api.request("terminal.run", {
                on = machine ~= "local" and machine or nil,
                cwd = cwd,
                line = command,
                no_parent = true,
                no_notify = true,
                wait = false,
            }, function(run_err, t)
                if run_err then
                    return report(run_err)
                end
                state.refresh()
                require("herdr.terminal").open(t.address)
            end)
        end
        if not cwd then
            if machine == "local" then
                cwd = config.options.projects_dir or vim.fn.getcwd()
            end
            for _, p in ipairs(config.options.profiles) do
                if p.name == machine then
                    cwd = p.projects_dir or cwd
                    break
                end
            end
        end
        if type(cwd) == "string" and (cwd == "~" or cwd:match("^~/")) then
            if machine == "local" then
                cwd = vim.fn.expand(cwd)
            else
                -- Core run expects a literal path, not a shell expansion.
                -- Resolve the remote home without interpolating user input.
                return api.request("machine.exec", { on = machine, line = 'printf %s "$HOME"' }, function(home_err, res)
                    if home_err or res.code ~= 0 then
                        return report(home_err or "Could not resolve remote home")
                    end
                    local home = vim.base64.decode(res.stdout)
                    if home == "" then
                        return report("Remote home is empty; configure an absolute projects_dir")
                    end
                    M.launch(line, vim.tbl_extend("force", opts, { machine = machine, cwd = home .. cwd:sub(2) }))
                end)
            end
        end
        if opts.shell or (line and line ~= "") then
            return submit(line)
        end
        require("herdr.ui").input(
            { prompt = "Launch on " .. machine .. " (" .. (cwd or "home") .. "): ", default = "pi" },
            submit
        )
    end)
end

function M.stop(address)
    address = address or vim.b.herdr_address
    if not address then
        return report("Specify a terminal address to stop")
    end
    vim.ui.select({ "Cancel", "Stop" }, { prompt = "Stop the process in " .. address .. "?" }, function(choice)
        if choice ~= "Stop" then
            return
        end
        api.request("terminal.kill", { terminal = address }, function(err)
            if err then
                report(err)
            end
            state.refresh()
        end)
    end)
end

function M.preview(address)
    api.read(address, 0, function(err, text)
        if err then
            return report(err)
        end
        vim.cmd("botright new")
        vim.bo.buftype, vim.bo.bufhidden, vim.bo.swapfile = "nofile", "wipe", false
        vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(text, "\n", { plain = true }))
        vim.bo.modifiable = false
        vim.keymap.set("n", "q", "<cmd>close<cr>", { buffer = true })
    end)
end

return M
