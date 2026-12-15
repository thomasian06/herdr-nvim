local state = require("herdr.state")
local api = require("herdr.api")
local M = {}

function M.items()
    local items = {}
    for _, t in ipairs(state.snapshot and state.snapshot.terminals or {}) do
        local name, project, machine = state.label(t), state.project(t), state.machine(t.address)
        items[#items + 1] = {
            text = table.concat({ name, machine, project, t.address, state.agent(t) or "" }, " "),
            terminal = t,
            name = name,
            project = project,
            machine = machine,
        }
    end
    return items
end

local function format(item)
    local st, word = state.status(item.terminal)
    return {
        { st.icon .. " ", st.hl },
        { item.name, "SnacksPickerFile" },
        { "  " .. item.machine .. " / " .. item.project, "SnacksPickerComment" },
        { word and ("  " .. word) or "", st.hl },
    }
end

local function open_snacks(opts)
    local generation = 0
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
        finder = M.items,
        format = format,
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
        preview = function(ctx)
            generation = generation + 1
            local current = generation
            ctx.preview:reset()
            ctx.preview:minimal()
            ctx.preview:set_title(ctx.item.name)
            ctx.preview:set_lines({ "Loading screen…" })
            api.read(ctx.item.terminal.address, 0, function(err, text)
                if current ~= generation or not vim.api.nvim_buf_is_valid(ctx.buf) then
                    return
                end
                ctx.preview:set_lines(vim.split(err or text or "", "\n", { plain = true }))
            end)
        end,
        on_close = function()
            generation = generation + 1
            if off then
                off()
            end
        end,
    })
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
