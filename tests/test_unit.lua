local eq = MiniTest.expect.equality
local T = MiniTest.new_set()

T["terminal.open_link follows the http(s) URL under the cursor"] = function()
    local buf = vim.api.nvim_create_buf(false, true)
    local win = vim.api.nvim_get_current_win()
    local previous = vim.api.nvim_win_get_buf(win)
    local original_open, original_notify = vim.ui.open, vim.notify
    local opened = {}
    local ok, err = pcall(function()
        vim.ui.open = function(url)
            opened[#opened + 1] = url
            return {}
        end
        vim.notify = function() end
        local line = "See (https://example.com/path(foo))."
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, { line })
        vim.api.nvim_win_set_buf(win, buf)
        local start = assert(line:find("https://", 1, true))
        vim.api.nvim_win_set_cursor(win, { 1, start + 4 })
        require("herdr.terminal").open_link()
        eq(opened, { "https://example.com/path(foo)" })
        vim.api.nvim_win_set_cursor(win, { 1, 0 })
        require("herdr.terminal").open_link()
        eq(opened, { "https://example.com/path(foo)" })
    end)
    vim.api.nvim_win_set_buf(win, previous)
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.ui.open, vim.notify = original_open, original_notify
    assert(ok, err)
end

T["Core terminals group by directory, not label, and preserve native status"] = function()
    local state = require("herdr.state")
    local t = {
        address = "work/t7",
        title = "title",
        name = vim.NIL,
        cwd = "/dev/foo",
        labels = { project = "project label" },
        status = { state = "blocked", app = "pi" },
    }
    eq(state.machine(t.address), "work")
    eq(state.machine("t7"), "local")
    eq(state.label(t), "title")
    eq(state.project(t), "/dev/foo")
    eq(state.agent(t), "pi")
    eq(state.status(t).hl, "HerdrBlocked")
    t.status, t.title, t.labels = vim.NIL, "", {}
    eq(state.status(t).hl, "HerdrUnknown")
    eq(state.label(t), "work/t7")
    eq(state.project(t), "/dev/foo")
end

T["live directory filtering uses only local live terminals and full path boundaries"] = function()
    local explore = require("herdr.explore")
    local roots = explore.live_roots({
        terminals = {
            { address = "t1", state = "live", cwd = "/test/old", foreground = { cwd = "/test/current" } },
            { address = "work/t2", state = "live", cwd = "/test/remote" },
            { address = "t3", state = "finished", cwd = "/test/finished" },
        },
    })
    eq(roots, { "/test/current" })
    eq(explore.in_live_directory("/test/current/nested/file.lua", roots), true)
    for _, dir in ipairs({ "current-sibling", "remote", "finished", "old" }) do
        eq(explore.in_live_directory("/test/" .. dir .. "/file.lua", roots), false)
    end
end

T["attention counts only live blocked or error terminals and prioritizes blocked"] = function()
    local state = require("herdr.state")
    local terminals = {
        { address = "t1", state = "live", status = { state = "error" } },
        { address = "work/t2", state = "live", status = { state = "blocked" } },
        { address = "t3", state = "finished", status = { state = "blocked" } },
        { address = "t4", state = "live", status = { state = "done" } },
        { address = "t5", state = "live", status = { state = "working" } },
        { address = "t6", state = "live", status = vim.NIL },
    }
    local first, count = state.attention({ terminals = terminals })
    eq(first.address, "work/t2")
    eq(count, 2)
    first, count = state.attention({ terminals = { terminals[3], terminals[4], terminals[5], terminals[6] } })
    eq(first, nil)
    eq(count, 0)
end

return T
