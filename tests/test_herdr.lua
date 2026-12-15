local H = dofile("tests/helpers.lua")
local eq = MiniTest.expect.equality
local child = H.child()
local server
local T = MiniTest.new_set({
    hooks = {
        pre_once = function()
            server = H.core()
        end,
        pre_case = function()
            child.setup()
            child.lua([[require('herdr').setup({hc_bin=...,terminal={auto_insert=false}})]], { server.bin })
        end,
        post_case = function()
            child.stop()
            for _, t in ipairs(server.cli("ls", "--all", "--json").terminals) do
                if t.state == "live" then
                    server.cli("kill", t.address, "--json")
                end
                server.cli("rm", t.address, "--json")
            end
        end,
        post_once = function()
            if server then
                server.cli("server", "stop", "--json")
            end
        end,
    },
})

local function wait_screen(marker)
    H.wait_child(
        child,
        ([[table.concat(vim.api.nvim_buf_get_lines(0,0,-1,false),'\n'):find(%q,1,true) ~= nil]]):format(marker)
    )
end

T["live tree groups Core terminals by machine and working directory"] = function()
    child.cmd("Herdr tree")
    server.cli(
        "run",
        "--json",
        "--bg",
        "--name",
        "build-shell",
        "--label",
        "project=sample-project",
        "--",
        "sh",
        "-c",
        "sleep 30"
    )
    wait_screen("build-shell")
    local cwd = vim.fn.getcwd()
    local leaf = vim.fn.fnamemodify(cwd, ":t")
    child.lua(
        [[local leaf = ...
        for i, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
            if vim.endswith(line, ' ' .. leaf) then vim.api.nvim_win_set_cursor(0, {i, 0}); return end
        end
        error('short directory row missing')]],
        { leaf }
    )
    eq(child.lua_get([[require('herdr.tree').context().cwd]]), cwd)
    child.type_keys("p")
    wait_screen(cwd)
    eq(child.lua_get([[require('herdr.tree').context().cwd]]), cwd)
    child.cmd("Herdr paths short")
    eq(child.lua_get([[vim.api.nvim_get_current_line():find('/', 1, true) ~= nil]]), false)
    eq(child.bo.filetype, "herdr")
end

T["short directory paths disambiguate identical leaf names on a machine"] = function()
    local base = vim.uv.fs_realpath(vim.env.XDG_DATA_HOME)
    for _, parent in ipairs({ "first", "second" }) do
        local cwd = base .. "/" .. parent .. "/same-name"
        vim.fn.mkdir(cwd, "p")
        server.cli("run", "--json", "--bg", "--cwd", cwd, "--", "sleep", "60")
    end
    child.cmd("Herdr tree")
    wait_screen(base .. "/first/same-name")
    wait_screen(base .. "/second/same-name")
end

T["launch, attach, detach, reopen the same process, and stop explicitly"] = function()
    child.cmd([[Herdr launch printf 'launch-marker\n'; exec sleep 60]])
    wait_screen("launch-marker")
    local address = child.lua_get("vim.b.herdr_address")
    local before = server.cli("get", address, "--json").pid
    child.cmd("bdelete!")
    eq(server.cli("get", address, "--json").pid, before)
    child.setup()
    child.lua([[require('herdr').setup({hc_bin=...,terminal={auto_insert=false}})]], { server.bin })
    child.cmd("Herdr attach " .. address)
    wait_screen("launch-marker")
    eq(server.cli("get", address, "--json").pid, before)
    child.lua([[vim.ui.select = function(_, _, cb) cb('Stop') end]])
    child.cmd("Herdr stop " .. address)
    eq(
        vim.wait(5000, function()
            return server.cli("get", address, "--json").state == "finished"
        end),
        true
    )
end

T["local tree launches locally with a remote default and opens the terminal in a split and tab"] = function()
    child.lua([[
        require('herdr.connection').active = { name = 'work', remote = 'work.dev' }
        vim.ui.input = function() error('a must open a shell without a prompt') end
    ]])
    child.cmd("Herdr tree")
    H.wait_child(child, [[require('herdr.state').snapshot ~= nil]])
    child.lua([[assert(vim.fn.search(' local$', 'w') > 0)]])
    child.type_keys("a")
    H.wait_child(child, [[vim.b.herdr_address ~= nil and vim.bo.buftype == 'terminal']])
    local address = child.lua_get("vim.b.herdr_address")
    eq(address:find("/", 1, true), nil)
    local shell = server.cli("get", address, "--json")
    eq(shell.cwd, child.fn.getcwd())
    eq(shell.state, "live")
    local pid = assert(shell.pid, "Core did not report the shell PID")
    child.cmd("Herdr tree")
    H.wait_child(child, ([[require('herdr.state').terminal(%q) ~= nil]]):format(address))
    child.lua(
        [[
        local state = require('herdr.state')
        local label = state.label(assert(state.terminal(...)))
        for row, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
            if line:find(label, 1, true) then vim.api.nvim_win_set_cursor(0, {row, 0}); break end
        end
        vim.g.test_tree_win = vim.api.nvim_get_current_win()
    ]],
        { address }
    )
    local wins = child.fn.winnr("$")
    child.type_keys("s")
    eq(child.fn.winnr("$"), wins + 1)
    eq(child.lua_get("vim.b.herdr_address"), address)
    child.lua([[vim.api.nvim_set_current_win(vim.g.test_tree_win)]])
    local tabs = child.fn.tabpagenr("$")
    child.type_keys("t")
    eq(child.fn.tabpagenr("$"), tabs + 1)
    eq(child.lua_get("vim.b.herdr_address"), address)
    eq(server.cli("get", address, "--json").pid, pid)
end

T["A launches a program in the selected directory without creating a space"] = function()
    child.lua([[require('herdr.connection').active = { name = 'work', remote = 'work.dev' }]])
    local cwd = vim.uv.fs_realpath(vim.env.XDG_DATA_HOME)
    server.cli("run", "--json", "--bg", "--cwd", cwd, "--name", "directory-shell", "--", "sleep", "60")
    child.cmd("Herdr paths full")
    child.cmd("Herdr tree")
    wait_screen(cwd)
    child.lua(
        [[local cwd = ...
        local found = false
        for row, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
            if vim.endswith(line, cwd) then
                vim.api.nvim_win_set_cursor(0, {row, 0})
                found = true
                break
            end
        end
        assert(found, 'directory group missing')
        vim.ui.input = function(opts, cb)
            assert(opts.prompt == 'Launch on local (' .. cwd .. '): ', opts.prompt)
            cb('echo directory-marker; exec sleep 60')
        end
    ]],
        { cwd }
    )
    child.type_keys("A")
    wait_screen("directory-marker")
    local address = child.lua_get("vim.b.herdr_address")
    eq(address:find("/", 1, true), nil)
    eq(server.cli("get", address, "--json").cwd, cwd)
    child.cmd("Herdr tree")
    wait_screen("directory-shell")
    eq(
        child.lua_get(
            [[ (function(cwd)
        return #vim.tbl_filter(function(line) return vim.endswith(line, cwd) end,
            vim.api.nvim_buf_get_lines(0, 0, -1, false))
    end)(...) ]],
            { cwd }
        ),
        1
    )
end

T["compose uses Core send without an attached client, and preview reads the screen"] = function()
    local t =
        server.cli("run", "--json", "--bg", "--", "sh", "-c", [[read -r line; printf 'got:%s\n' "$line"; sleep 30]])
    child.cmd("Herdr compose " .. t.address)
    H.wait_child(child, [[vim.b.herdr_compose_from ~= nil]])
    child.lua([[
        vim.cmd('stopinsert')
        vim.api.nvim_buf_set_lines(0, 0, -1, false, {'probe-' .. (40 + 2)})
        require('herdr.compose').submit()
    ]])
    eq(
        vim.wait(5000, function()
            return server.cli("read", t.address, "--json").text:find("got:probe-42", 1, true) ~= nil
        end),
        true
    )
    child.cmd("Herdr preview " .. t.address)
    wait_screen("got:probe-42")
end

T["gx opens a URL rendered in an attached Core terminal"] = function()
    child.cmd([[Herdr launch printf '\033[34mhttps://example.com/pi-%s\033[0m\n' '42'; exec sleep 60]])
    wait_screen("https://example.com/pi-42")
    child.lua([[
        vim.ui.open = function(url) vim.g.herdr_test_opened = url end
        vim.fn.search('https://example.com/pi-42', 'w')
    ]])
    child.type_keys("gx")
    H.wait_child(child, [[vim.g.herdr_test_opened == 'https://example.com/pi-42']])
end

return T
