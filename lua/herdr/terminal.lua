local state = require("herdr.state")
local core = require("herdr.core")
local M = { buffers = {}, last_terminal = {} }

local function is_live(buf)
    if not (buf and vim.api.nvim_buf_is_valid(buf)) then
        return false
    end
    local chan = vim.bo[buf].channel
    return chan and chan > 0 and vim.fn.jobwait({ chan }, 0)[1] == -1
end

--- Pick or create a Neovim window to show the terminal in.
---@param how "current"|"vsplit"|"split"|"tab"
local function target_window(how)
    if how == "tab" then
        vim.cmd("tabnew")
        return vim.api.nvim_get_current_win()
    end
    -- Never replace the sidebar itself: use the most recent normal window.
    local win = vim.api.nvim_get_current_win()
    if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "herdr" then
        local prev = vim.fn.win_getid(vim.fn.winnr("#"))
        if prev ~= 0 and prev ~= win and vim.bo[vim.api.nvim_win_get_buf(prev)].filetype ~= "herdr" then
            win = prev
        else
            for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
                if
                    vim.bo[vim.api.nvim_win_get_buf(w)].filetype ~= "herdr"
                    and vim.api.nvim_win_get_config(w).relative == ""
                then
                    win = w
                    break
                end
            end
            if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "herdr" then
                win = require("herdr.tree").open_editor(win)
                how = "current"
            end
        end
    end
    vim.api.nvim_set_current_win(win)
    if how == "vsplit" then
        vim.cmd("rightbelow vsplit")
    elseif how == "split" then
        vim.cmd("rightbelow split")
    end
    return vim.api.nvim_get_current_win()
end

local config = require("herdr.config")

--- Buffer-local terminal keys: double <Esc> leaves terminal mode (a single
--- <Esc> is still sent to the agent immediately), like snacks.nvim terminals.
local NAV = {
    left = { wincmd = "h", tmux = "TmuxNavigateLeft", smart = "move_cursor_left" },
    down = { wincmd = "j", tmux = "TmuxNavigateDown", smart = "move_cursor_down" },
    up = { wincmd = "k", tmux = "TmuxNavigateUp", smart = "move_cursor_up" },
    right = { wincmd = "l", tmux = "TmuxNavigateRight", smart = "move_cursor_right" },
}

--- Move to the neighboring window, through whatever navigator the user has:
--- vim-tmux-navigator, smart-splits.nvim, or plain window commands.
function M.navigate(dir)
    local n = NAV[dir]
    if vim.fn.exists(":" .. n.tmux) == 2 then
        return vim.cmd(n.tmux)
    end
    local ok, smart = pcall(require, "smart-splits")
    if ok and type(smart[n.smart]) == "function" then
        return smart[n.smart]()
    end
    vim.cmd("wincmd " .. n.wincmd)
end

local function trim_url_punctuation(url)
    while url:match("[.,;:!?]$") do
        url = url:sub(1, -2)
    end
    local closing = { [")"] = "(", ["]"] = "[", ["}"] = "{" }
    while true do
        local opener = closing[url:sub(-1)]
        if not opener then
            break
        end
        local opens, closes = 0, 0
        for i = 1, #url do
            local char = url:sub(i, i)
            if char == opener then
                opens = opens + 1
            elseif char == url:sub(-1) then
                closes = closes + 1
            end
        end
        if closes <= opens then
            break
        end
        url = url:sub(1, -2)
    end
    return url
end

--- Open the http(s) URL under the cursor in the system's default browser.
function M.open_link()
    local buf = vim.api.nvim_get_current_buf()
    local cursor = vim.api.nvim_win_get_cursor(0)
    local row, col = cursor[1], cursor[2]
    local line = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ""
    local url
    local offset = 1
    while true do
        local start, finish = line:find("https?://[^%s<>\"']+", offset)
        if not start then
            break
        end
        if col + 1 >= start and col + 1 <= finish then
            url = trim_url_punctuation(line:sub(start, finish))
            break
        end
        offset = finish + 1
    end
    if not url or not url:match("^https?://[^/%?#]+") then
        return vim.notify("herdr: no http(s) URL under cursor", vim.log.levels.WARN)
    end
    local ok, cmd, err = pcall(vim.ui.open, url)
    if not ok then
        return vim.notify("herdr: could not open URL: " .. tostring(cmd), vim.log.levels.WARN)
    end
    if not cmd and err then
        vim.notify("herdr: could not open URL: " .. tostring(err), vim.log.levels.WARN)
    end
end

--- Actions available to `terminal.keys`.
function M.actions()
    local function nav(dir)
        return {
            mode = "t",
            desc = "Navigate " .. dir,
            fn = function()
                M.navigate(dir)
            end,
        }
    end
    return {
        normal_mode = {
            mode = "t",
            desc = "Normal mode",
            fn = function()
                vim.cmd("stopinsert")
            end,
        },
        nav_left = nav("left"),
        nav_down = nav("down"),
        nav_up = nav("up"),
        nav_right = nav("right"),
        history_wheel = { desc = "Scroll up", fn = "<ScrollWheelUp>" },
        history_half_page = { desc = "Scroll half a page up", fn = "<C-u>" },
        history_page = { desc = "Scroll a page up", fn = "<C-b>" },
        history_line = { desc = "Scroll one line up", fn = "<C-y>" },
        history_up = { desc = "Move up", fn = "k" },
        history_top = { desc = "Go to scrollback start", fn = "gg" },
        history_search = { desc = "Search terminal", fn = "/" },
        history_search_back = { desc = "Search terminal backwards", fn = "?" },
        compose = {
            desc = "Compose agent input",
            fn = function()
                require("herdr.compose").open()
            end,
        },
        open_link = {
            desc = "Open URL under cursor",
            fn = M.open_link,
        },
    }
end

local function setup_keys(buf)
    require("herdr.keys").apply(buf, config.options.terminal.keys, M.actions())
end

function M.attached()
    local out = {}
    for address, buf in pairs(M.buffers) do
        if is_live(buf) then
            out[address] = buf
        end
    end
    return out
end

function M.winbar()
    local win = vim.g.statusline_winid or vim.api.nvim_get_current_win()
    local buf = vim.api.nvim_win_get_buf(win)
    local address = vim.b[buf].herdr_address
    local t = state.terminal(address)
    local st, word = state.status(t or {})
    local function esc(s)
        return s:gsub("%%", "%%%%")
    end
    return "%#"
        .. st.hl
        .. "# "
        .. st.icon
        .. " %*"
        .. esc(t and state.label(t) or address or "Herdr")
        .. (word and ("  " .. esc(word)) or "")
        .. (t and ("%=%#HerdrMuted#" .. esc(state.machine(address) .. " / " .. state.project(t)) .. " %*") or "")
end

--- Per-window decorations for a herdr terminal window.
function M.decorate(win)
    if not vim.api.nvim_win_is_valid(win) then
        return
    end
    local wo = vim.wo[win][0]
    -- Neovim's terminal window defaults (its TermOpen sets them, but only in
    -- the window current at the time: a terminal started while hidden, e.g.
    -- re-attached after a dropped connection, would inherit a code window's
    -- 'list', which shows trailing spaces as "-", numbers and sign column).
    wo.list, wo.number, wo.relativenumber = false, false, false
    -- Neovim hides the actual cursor in unfocused terminals. Do not leave
    -- inherited line/column highlights behind as a competing focus indicator.
    wo.cursorline, wo.cursorcolumn = false, false
    wo.signcolumn, wo.foldcolumn = "no", "0"
    -- Terminal lines are never wider than the window, so 'wrap' wraps nothing;
    -- it just stops horizontal scrolling (zl, trackpads, and the jump
    -- 'sidescrolloff' makes when normal mode puts the cursor near the edge).
    wo.wrap, wo.sidescrolloff = true, 0
    if config.options.terminal.winbar then
        require("herdr.style").define_highlights()
        wo.winbar = "%{%v:lua.require'herdr.terminal'.winbar()%}"
    end
end

-- Leave a little breathing room, without letting the last line reach the top.
local overscroll_rows = 8

--- Limit blank space below a Herdr terminal's final line.
function M.clamp_scroll(win)
    local buf = vim.api.nvim_win_get_buf(win)
    if not vim.b[buf].herdr_address then
        return
    end
    local info = vim.fn.getwininfo(win)[1] -- height: text rows, without the winbar
    local last_line = vim.api.nvim_buf_line_count(buf)
    local padding = math.min(overscroll_rows, info.height - 1)
    local last_top = math.max(1, last_line - info.height + 1 + padding)
    if info.topline > last_top then
        vim.api.nvim_win_call(win, function()
            vim.fn.winrestview({ topline = last_top })
        end)
    end
end

local function fire(pattern, buf, address)
    vim.api.nvim_exec_autocmds("User", { pattern = pattern, data = { buf = buf, address = address } })
end

local function close_attach(address, buf)
    if M.buffers[address] ~= buf or not vim.api.nvim_buf_is_valid(buf) then
        return
    end
    if vim.api.nvim_get_current_buf() == buf then
        vim.cmd.stopinsert()
    end
    vim.api.nvim_buf_delete(buf, { force = true })
end

function M.detach(address)
    local buf = address and M.buffers[address]
    if not buf then
        return vim.notify("Herdr: no attached buffer to detach", vim.log.levels.WARN)
    end
    close_attach(address, buf)
end

local function start(win, address, old)
    local buf = vim.api.nvim_create_buf(true, false)
    vim.bo[buf].bufhidden = "hide"
    if old and vim.api.nvim_buf_is_valid(old) then
        for _, shown in ipairs(vim.fn.win_findbuf(old)) do
            vim.api.nvim_win_set_buf(shown, buf)
        end
        vim.api.nvim_buf_delete(old, { force = true })
    end
    vim.api.nvim_win_set_buf(win, buf)
    local history = config.options.history
    local limit = math.min(100000, math.max(0, history.limit))
    local job = vim.api.nvim_win_call(win, function()
        vim.bo[buf].scrollback = math.max(1, limit)
        return vim.fn.jobstart(
            core.command("attach", "--history", tostring(history.enabled and limit or 0), "--", address),
            {
                term = true,
                on_exit = function(_, code)
                    vim.schedule(function()
                        fire("HerdrDetach", buf, address)
                        if M.buffers[address] ~= buf then
                            return
                        end
                        if code == 0 then
                            return close_attach(address, buf)
                        end
                        -- A nonzero exit can be the program's exit code or a lost
                        -- connection. Keep failed attaches available for reconnect
                        -- unless Core confirms that their program has finished.
                        require("herdr.api").request("terminal.get", { terminal = address }, function(err, t)
                            if not err and t.state == "finished" then
                                close_attach(address, buf)
                            end
                        end)
                    end)
                end,
            }
        )
    end)
    if job <= 0 then
        vim.api.nvim_buf_delete(buf, { force = true })
        return vim.notify("Herdr: could not run hc attach", vim.log.levels.ERROR)
    end
    M.buffers[address] = buf
    vim.b[buf].herdr_address = address
    pcall(vim.api.nvim_buf_set_name, buf, "herdr://terminal/" .. address)
    vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
        buffer = buf,
        once = true,
        callback = function()
            if M.buffers[address] == buf then
                M.buffers[address] = nil
            end
            -- Stopping this job terminates the attach client, never the Core
            -- terminal. No simulated input or remote kill on buffer deletion.
            if is_live(buf) then
                pcall(vim.fn.jobstop, job)
            end
        end,
    })
    setup_keys(buf)
    fire("HerdrAttach", buf, address)
    return buf
end

local nvim_focused = true

local function mark_visible_seen()
    if not nvim_focused then
        return
    end
    local buf = vim.api.nvim_get_current_buf()
    local address = vim.b[buf].herdr_address
    if address and M.buffers[address] == buf and is_live(buf) then
        state.mark_seen(address)
    end
end

function M.open(address, opts)
    opts = opts or {}
    local win = target_window(opts.how or "current")
    local old = M.buffers[address]
    if is_live(old) then
        vim.api.nvim_win_set_buf(win, old)
    elseif not start(win, address, old) then
        return
    end
    M.last_terminal[vim.api.nvim_get_current_tabpage()] = address
    M.decorate(win)
    vim.schedule(mark_visible_seen)
    if opts.enter ~= false and config.options.terminal.auto_insert then
        vim.cmd("startinsert")
    end
    return win
end

-- Multiple attaches are a Neovim-only layout and never change any Core state.
function M.open_many(addresses)
    if #addresses == 0 then
        return
    end
    vim.cmd("tabnew")
    local first = vim.api.nvim_get_current_win()
    local scratch = vim.api.nvim_get_current_buf()
    local height = math.ceil(math.sqrt(#addresses))
    local column = first
    for i, address in ipairs(addresses) do
        if i > 1 then
            if (i - 1) % height == 0 then
                vim.api.nvim_set_current_win(column)
                vim.cmd("rightbelow vsplit")
                column = vim.api.nvim_get_current_win()
            else
                vim.cmd("rightbelow split")
            end
        end
        M.open(address, { enter = false })
    end
    vim.cmd("wincmd =")
    vim.api.nvim_set_current_win(first)
    if vim.api.nvim_buf_is_valid(scratch) and #vim.fn.win_findbuf(scratch) == 0 then
        vim.api.nvim_buf_delete(scratch, {})
    end
    if config.options.terminal.auto_insert then
        vim.cmd("startinsert")
    end
end

function M.reattach_visible()
    -- An attach client can remain alive with a stale screen after an SSH drop.
    -- Explicit reconnect replaces visible clients once Core sees the terminal.
    local retry = {}
    for address, buf in pairs(M.buffers) do
        if #vim.fn.win_findbuf(buf) > 0 then
            retry[address] = buf
        end
    end
    if not next(retry) then
        return
    end
    local off
    local function resume()
        for address, buf in pairs(retry) do
            local win = vim.api.nvim_buf_is_valid(buf) and vim.fn.win_findbuf(buf)[1]
            if not win or M.buffers[address] ~= buf then
                retry[address] = nil
            elseif state.terminal(address) then
                retry[address] = nil
                if start(win, address, buf) then
                    M.decorate(win)
                end
            end
        end
        if not next(retry) then
            off()
        end
    end
    off = state.on_change(resume)
    vim.defer_fn(off, 30000)
    resume()
end

state.on_change(function()
    -- A turn can finish while its terminal is already focused.
    vim.schedule(mark_visible_seen)
end)

local group = vim.api.nvim_create_augroup("herdr_terminal", { clear = true })
vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter", "FocusGained", "FocusLost" }, {
    group = group,
    callback = function(ev)
        if ev.event == "FocusLost" then
            nvim_focused = false
            return
        end
        if ev.event == "FocusGained" then
            nvim_focused = true
        end
        vim.schedule(mark_visible_seen)
    end,
})
vim.api.nvim_create_autocmd({ "BufWinEnter", "WinEnter" }, {
    group = group,
    callback = function()
        local buf = vim.api.nvim_get_current_buf()
        local address = vim.b[buf].herdr_address
        if not address then
            return
        end
        M.decorate(vim.api.nvim_get_current_win())
        if is_live(buf) then
            M.last_terminal[vim.api.nvim_get_current_tabpage()] = address
            if config.options.terminal.auto_insert then
                vim.cmd("startinsert")
            end
        end
    end,
})
vim.api.nvim_create_autocmd("WinScrolled", {
    group = group,
    callback = function()
        local current = vim.api.nvim_get_current_win()
        local typing = vim.api.nvim_get_mode().mode == "t"
        -- WinScrolled can include windows under the mouse that aren't focused.
        for id in pairs(vim.v.event) do
            local win = tonumber(id)
            if win and (win ~= current or not typing) and vim.api.nvim_win_is_valid(win) then
                M.clamp_scroll(win)
            end
        end
    end,
})

return M
