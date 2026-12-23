-- A single Snacks picker for local files and Core terminals on every machine.
local state = require("herdr.state")
local processes = require("herdr.picker")
local M = {}
local windows = vim.fn.has("win32") == 1

local function normalize(path)
    path = vim.fs.normalize(path)
    return windows and (path:gsub("\\", "/")) or path
end

local function copy(item)
    return vim.tbl_extend("force", {}, item)
end

local function local_path(path)
    return normalize(vim.uv.fs_realpath(path) or path)
end

function M.live_roots(snapshot)
    local seen = {}
    for _, t in ipairs(snapshot and snapshot.terminals or {}) do
        if t.state == "live" and not t.address:find("/", 1, true) then
            local cwd = state.cwd(t)
            if cwd then
                seen[local_path(cwd)] = true
            end
        end
    end
    local roots = vim.tbl_keys(seen)
    table.sort(roots)
    return roots
end

function M.in_live_directory(path, roots)
    path = normalize(path)
    for _, root in ipairs(roots) do
        if path == root or vim.startswith(path, root:gsub("/$", "") .. "/") then
            return true
        end
    end
    return false
end

function M.open(opts)
    opts = opts or {}
    if not (package.loaded.snacks and Snacks.picker and Snacks.picker.pick) then
        return vim.notify("Herdr: the files and processes picker requires Snacks", vim.log.levels.WARN)
    end
    local source = require("snacks.picker.source.files")
    local mode, live = "both", false
    local modes = { both = "files", files = "processes", processes = "both" }
    local titles = { both = "Files + Processes", files = "Files", processes = "Processes" }
    local root = local_path(vim.fs.abspath(opts.cwd or vim.fn.getcwd()))
    local roots, process_items, process_signature, off = {}, {}, nil, nil
    local function sync()
        local new_roots = M.live_roots(state.snapshot)
        local items = processes.items()
        local signature = vim.tbl_map(function(item)
            local _, status = state.status(item.terminal)
            return { item.terminal.address, item.text, status or "" }
        end, items)
        local dirty = (mode ~= "files" and not vim.deep_equal(signature, process_signature))
            or (live and mode ~= "processes" and not vim.deep_equal(new_roots, roots))
        roots, process_items, process_signature = new_roots, items, signature
        return dirty
    end
    sync()

    local function title()
        return titles[mode] .. (live and mode ~= "processes" and " [files with live processes]" or "")
    end
    local function open_item(picker, item, cmd)
        if not item then
            return
        end
        local path = item.file and Snacks.picker.util.path(item)
        picker:close()
        vim.schedule(function()
            if item.terminal then
                local how = cmd == "edit" and "current" or cmd == "tabedit" and "tab" or cmd
                require("herdr.terminal").open(item.terminal.address, { how = how })
            elseif path then
                vim.api.nvim_cmd({ cmd = cmd, args = { path }, magic = { file = false, bar = false } }, {})
            end
        end)
    end
    local function update(p)
        p.title = title()
        p:find()
    end
    local keys = {
        ["<C-g>"] = { "herdr_mode", mode = { "i", "n" }, desc = "Cycle files / processes / both" },
        ["<C-l>"] = { "herdr_live", mode = { "i", "n" }, desc = "Toggle files in folders with live processes" },
        ["<C-v>"] = { "herdr_vsplit", mode = { "i", "n" }, desc = "Open in vertical split" },
        ["<C-s>"] = { "herdr_split", mode = { "i", "n" }, desc = "Open in horizontal split" },
        ["<C-t>"] = { "herdr_tab", mode = { "i", "n" }, desc = "Open in tab" },
    }
    local picker = Snacks.picker.pick({
        source = "herdr_explore",
        title = title(),
        cwd = root,
        show_empty = true,
        matcher = { sort_empty = false },
        sort = { fields = { "score:desc", "idx" } },
        finder = function(find_opts, ctx)
            local terminals = mode ~= "files" and process_items or {}
            if mode == "processes" or (live and #roots == 0) then
                return vim.tbl_map(copy, terminals)
            end
            local files = source.files(find_opts, ctx)
            local restrict_to = live and roots or nil
            return function(add)
                for _, item in ipairs(terminals) do
                    add(copy(item))
                end
                files(function(item)
                    if not restrict_to or M.in_live_directory(Snacks.picker.util.path(item), restrict_to) then
                        add(item)
                    end
                end)
            end
        end,
        format = function(item, p)
            return item.terminal and processes.format(item) or Snacks.picker.format.file(item, p)
        end,
        preview = function(ctx)
            if ctx.item.terminal then
                processes.preview(ctx)
            else
                Snacks.picker.preview.file(ctx)
            end
        end,
        confirm = function(p, item)
            open_item(p, item, "edit")
        end,
        actions = {
            herdr_mode = function(p)
                mode = modes[mode]
                update(p)
            end,
            herdr_live = function(p)
                live = not live
                update(p)
            end,
            herdr_vsplit = function(p, item)
                open_item(p, item, "vsplit")
            end,
            herdr_split = function(p, item)
                open_item(p, item, "split")
            end,
            herdr_tab = function(p, item)
                open_item(p, item, "tabedit")
            end,
        },
        win = { input = { keys = keys }, list = { keys = keys } },
        on_close = function()
            if off then
                off()
            end
        end,
    })
    if not picker then
        return
    end -- Snacks toggles an existing picker closed.
    off = state.on_change(function()
        if sync() then
            vim.schedule(function()
                if not picker.closed then
                    picker:find()
                end
            end)
        end
    end)
    state.start()
    return picker
end

return M
