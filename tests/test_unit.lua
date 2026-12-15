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

return T
