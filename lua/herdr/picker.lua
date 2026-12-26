local state = require("herdr.state")
local api = require("herdr.api")
local M = {}

-- Attention first, then active work, then idle agents and unreported shells.
local priority = { blocked = 1, error = 2, done = 3, working = 4, idle = 5 }

function M.items()
    local items = {}
    for i, t in ipairs(state.snapshot and state.snapshot.terminals or {}) do
        local name, project, machine = state.label(t), state.project(t), state.machine(t.address)
        local _, word = state.status(t)
        items[#items + 1] = {
            text = table.concat({ name, machine, project, t.address, state.agent(t) or "", word or "" }, " "),
            status_order = priority[word] or 6,
            inventory_order = i,
            terminal = t,
            name = name,
            project = project,
            machine = machine,
        }
    end
    table.sort(items, function(a, b)
        if a.status_order == b.status_order then
            return a.inventory_order < b.inventory_order
        end
        return a.status_order < b.status_order
    end)
    return items
end

function M.format(item)
    local st, word = state.status(item.terminal)
    return {
        { st.icon .. " ", st.hl },
        { item.name, "SnacksPickerFile" },
        { "  " .. item.machine .. " / " .. item.project, "SnacksPickerComment" },
        { word and ("  " .. word) or "", st.hl },
    }
end

function M.preview(ctx)
    ctx.preview:reset()
    ctx.preview:minimal()
    ctx.preview:set_title(ctx.item.name)
    ctx.preview:set_lines({ "Loading screen…" })
    api.read(ctx.item.terminal.address, 0, function(err, text)
        if ctx.picker.closed or ctx.preview.item ~= ctx.item or not vim.api.nvim_buf_is_valid(ctx.buf) then
            return
        end
        ctx.preview:set_lines(vim.split(err or text or "", "\n", { plain = true }))
    end)
end

local function open_snacks(opts)
    local function attach(picker, item, how)
        if not item then
            return
        end
        picker:close()
        vim.schedule(function()
            require("herdr.terminal").open(
                item.terminal.address,
                vim.tbl_extend("force", opts or {}, how and { how = how } or {})
            )
        end)
    end
    local keys, actions = {}, {}
    for lhs, spec in pairs(require("herdr.config").options.picker.keys) do
        local how = type(spec) == "table" and spec[1] or spec
        if how == "vsplit" or how == "split" or how == "tab" then
            local action = "herdr_" .. how
            actions[action] = function(p, item)
                attach(p, item, how)
            end
            keys[lhs] = { action, mode = type(spec) == "table" and spec.mode or { "n", "i" }, desc = "Open in " .. how }
        end
    end
    local off
    local picker = Snacks.picker.pick({
        source = "herdr",
        title = "Herdr Core",
        show_empty = true,
        matcher = { sort_empty = false },
        sort = { fields = { "score:desc", "idx" } },
        finder = M.items,
        format = M.format,
        confirm = function(p, item)
            local selected = p:selected()
            if #selected > 1 then
                local addresses = vim.tbl_map(function(entry)
                    return entry.terminal.address
                end, selected)
                p:close()
                return vim.schedule(function()
                    require("herdr.terminal").open_many(addresses)
                end)
            end
            attach(p, selected[1] or item)
        end,
        actions = actions,
        win = { input = { keys = keys } },
        preview = M.preview,
        on_close = function()
            if off then
                off()
            end
        end,
    })
    if not picker then
        return
    end -- Snacks closes the existing picker on a second invocation.
    off = state.on_change(function()
        vim.schedule(function()
            if not picker.closed then
                picker:find()
            end
        end)
    end)
end

function M.open(opts)
    require("herdr.style").define_highlights()
    state.when_snapshot(function(snapshot, err)
        if not snapshot then
            return vim.notify("Herdr: " .. err, vim.log.levels.ERROR)
        end
        if package.loaded.snacks and Snacks.picker and Snacks.picker.pick then
            return open_snacks(opts)
        end
        vim.ui.select(M.items(), {
            prompt = "Herdr Core terminals",
            format_item = function(item)
                return item.machine
                    .. " / "
                    .. item.project
                    .. " / "
                    .. item.name
                    .. " ("
                    .. item.terminal.address
                    .. ")"
            end,
        }, function(item)
            if item then
                require("herdr.terminal").open(item.terminal.address, opts)
            end
        end)
    end)
end

return M
