local api = require("herdr.api")
local config = require("herdr.config")
local state = require("herdr.state")

local M = {}

local drafts = {} ---@type table<string, integer> Core address -> compose buffer

local function text_of(buf)
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    return vim.trim(table.concat(lines, "\n"))
end

--- Close the compose window and go back to the terminal it belongs to.
local function close(buf, insert)
    local term_win = vim.b[buf].herdr_compose_from
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
        pcall(vim.api.nvim_win_close, win, true)
    end
    if term_win and vim.api.nvim_win_is_valid(term_win) then
        vim.api.nvim_set_current_win(term_win)
        if insert and vim.bo[vim.api.nvim_win_get_buf(term_win)].buftype == "terminal" then
            vim.cmd("startinsert")
        end
    end
end

local function sent(buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {})
    vim.bo[buf].modified = false
    close(buf, true)
end

function M.submit(buf)
    buf = buf or vim.api.nvim_get_current_buf()
    if vim.b[buf].herdr_sending then
        return
    end
    local address = vim.b[buf].herdr_address
    local text = text_of(buf)
    if not address or text == "" then
        return
    end
    local tick = vim.api.nvim_buf_get_changedtick(buf)
    vim.b[buf].herdr_sending = true
    api.request("terminal.send", { terminal = address, text = text }, function(err)
        if not vim.api.nvim_buf_is_valid(buf) then
            return
        end
        vim.b[buf].herdr_sending = nil
        if err then
            return vim.notify("Herdr send: " .. err, vim.log.levels.ERROR)
        end
        if vim.api.nvim_buf_get_changedtick(buf) == tick then
            if vim.api.nvim_get_current_buf() == buf then
                sent(buf)
            else
                vim.api.nvim_buf_set_lines(buf, 0, -1, false, {})
                vim.bo[buf].modified = false
            end
        end
    end)
end

local function draft_buf(pane)
    local buf = drafts[pane.address]
    if buf and vim.api.nvim_buf_is_valid(buf) then
        return buf
    end
    buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "hide"
    -- Markdown highlighting is a nicety: never fail over a missing parser.
    pcall(vim.api.nvim_set_option_value, "filetype", "markdown", { buf = buf })
    pcall(vim.api.nvim_buf_set_name, buf, "herdr-compose://" .. pane.address)
    vim.b[buf].herdr_address = pane.address
    drafts[pane.address] = buf
    require("herdr.keys").apply(buf, config.options.compose.keys, {
        send = {
            desc = "Send to agent",
            fn = function()
                vim.cmd("stopinsert")
                M.submit(buf)
            end,
        },
        close = {
            desc = "Close (keep draft)",
            fn = function()
                close(buf, false)
            end,
        },
    })
    return buf
end

function M.open(address)
    local terminal = require("herdr.terminal")
    local from_win = vim.api.nvim_get_current_win()
    address = address or vim.b.herdr_address or terminal.last_terminal[vim.api.nvim_get_current_tabpage()]
    local pane = state.terminal(address)
    if not pane then
        return state.when_snapshot(function(snapshot, err)
            if not snapshot then
                return vim.notify("Herdr: " .. err, vim.log.levels.ERROR)
            end
            if address then
                if state.terminal(address) then
                    return M.open(address)
                end
                return vim.notify("Herdr: terminal not available: " .. address, vim.log.levels.WARN)
            end
            vim.ui.select(snapshot.terminals, {
                prompt = "Herdr compose for",
                format_item = function(t)
                    return t.address .. "  " .. state.label(t)
                end,
            }, function(t)
                if t and state.terminal(t.address) then
                    M.open(t.address)
                end
            end)
        end)
    end
    -- Composing for a picked agent that is open somewhere: split under it.
    local shown = require("herdr.terminal").buffers[pane.address]
    local shown_win = shown and vim.fn.win_findbuf(shown)[1]
    if shown_win and vim.api.nvim_win_get_tabpage(shown_win) == vim.api.nvim_get_current_tabpage() then
        from_win = shown_win
        vim.api.nvim_set_current_win(shown_win)
    end
    local buf = draft_buf(pane)
    vim.b[buf].herdr_compose_from = from_win
    local existing = vim.fn.win_findbuf(buf)[1]
    if existing then
        vim.api.nvim_set_current_win(existing)
    else
        vim.cmd("belowright " .. (config.options.compose.height or 8) .. "split")
        vim.api.nvim_win_set_buf(0, buf)
        local wo = vim.wo[0][0]
        wo.winfixheight = true
        local by = require("herdr.keys").by_action(config.options.compose.keys)
        local hints = {}
        for _, h in ipairs({ { "send", "send" }, { "close", "close" } }) do
            if by[h[1]] then
                hints[#hints + 1] = table.concat(by[h[1]], "/") .. " " .. h[2]
            end
        end
        wo.winbar = "%#HerdrAgentIcon# ✎ %*%#HerdrFocused#"
            .. state.label(pane):gsub("%%", "%%%%")
            .. "%*%#HerdrMuted#   "
            .. table.concat(hints, " · "):gsub("%%", "%%%%")
            .. "%*"
    end
    vim.cmd("startinsert!")
end

return M
