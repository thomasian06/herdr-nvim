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

T["tree preserves its manually resized width when reopening an editor split"] = function()
    local t = server.cli("run", "--json", "--bg", "--", "sh", "-c", "echo width-probe; exec sleep 60")
    child.cmd("Herdr tree")
    eq(child.lua_get([[vim.api.nvim_win_get_width(0)]]), 30)
    child.lua([[
        vim.g.sidebar = vim.api.nvim_get_current_win()
        vim.api.nvim_win_set_width(vim.g.sidebar, 27)
    ]])
    child.cmd("only")
    child.cmd("Herdr attach " .. t.address)
    wait_screen("width-probe")
    eq(child.lua_get([[vim.api.nvim_win_get_width(vim.g.sidebar)]]), 27)
    eq(child.wo.winfixwidth, false)
    child.cmd("close")
    eq(child.bo.filetype, "herdr")
    child.cmd("Herdr attach " .. t.address)
    wait_screen("width-probe")
    eq(child.lua_get([[vim.api.nvim_win_get_width(vim.g.sidebar)]]), 27)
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

T["tree nests subfolders under their project even without a terminal at the project root"] = function()
    local base = vim.uv.fs_realpath(vim.env.XDG_DATA_HOME)
    local project = base .. "/sample-project"
    local cwd = project .. "/src/tools"
    vim.fn.mkdir(cwd, "p")
    child.lua(
        [[local bin, root = ...; require('herdr').setup({ hc_bin = bin, projects_dir = root })]],
        { server.bin, base }
    )
    server.cli("run", "--json", "--bg", "--cwd", cwd, "--name", "nested-terminal", "--", "sleep", "60")
    child.cmd("Herdr tree")
    wait_screen("nested-terminal")
    child.lua([[assert(vim.fn.search(' sample-project$', 'w') > 0)]])
    eq(child.lua_get([[require('herdr.tree').context().cwd]]), project)
    child.type_keys("<CR>")
    eq(child.fn.search("nested-terminal", "nw"), 0)
    child.type_keys("<CR>")
    wait_screen("nested-terminal")
    child.lua([[assert(vim.fn.search(' tools$', 'w') > 0)]])
    eq(child.lua_get([[require('herdr.tree').context().cwd]]), cwd)
end

T["tree follows cd without changing Neovim's working directory"] = function()
    local base = vim.uv.fs_realpath(vim.env.XDG_DATA_HOME)
    local from, to = base .. "/cwd-before", base .. "/cwd-after"
    vim.fn.mkdir(from, "p")
    vim.fn.mkdir(to, "p")
    local editor_cwd = child.fn.getcwd()
    local t = server.cli(
        "run",
        "--json",
        "--bg",
        "--cwd",
        from,
        "--",
        "sh",
        "-c",
        [[echo cwd-ready; read -r go; cd "$1" || exit; while read -r keep; do :; done]],
        "cwd-test",
        to
    )
    child.cmd("Herdr tree")
    wait_screen("cwd-before")
    eq(
        vim.wait(5000, function()
            return server.cli("read", t.address, "--json").text:find("cwd-ready", 1, true) ~= nil
        end),
        true
    )
    server.cli("send", t.address, "go", "--json")
    wait_screen("cwd-after")
    eq(child.fn.search("cwd-before", "nw"), 0)
    child.lua([[assert(vim.fn.search(' cwd-after$', 'w') > 0, 'new directory group missing')]])
    eq(child.lua_get([[require('herdr.tree').context().cwd]]), to)
    eq(child.fn.getcwd(), editor_cwd)
end

T["renaming a terminal from the tree and from its buffer preserves its Core address"] = function()
    local launched = server.cli("run", "--json", "--bg", "--name", "rename-probe", "--", "sleep", "60")
    local t = server.cli("get", launched.address, "--json")
    child.cmd("Herdr tree")
    wait_screen("rename-probe")
    child.lua([[
        vim.fn.search('rename-probe', 'w')
        vim.ui.input = function(opts, cb)
            assert(opts.default == 'rename-probe')
            cb('First display name')
        end
    ]])
    child.type_keys("r")
    wait_screen("First display name")
    child.type_keys("<CR>")
    H.wait_child(child, ([[vim.b.herdr_address == %q]]):format(t.address))
    child.cmd("Herdr rename " .. t.address .. " Second display name")
    H.wait_child(
        child,
        ([[require('herdr.state').label(require('herdr.state').terminal(%q)) == 'Second display name']]):format(
            t.address
        )
    )
    local after = server.cli("get", "rename-probe", "--json")
    eq(after.address, t.address)
    eq(after.pid, t.pid)
    child.lua([[vim.ui.input = function(_, cb) cb('') end]])
    child.cmd("Herdr rename")
    H.wait_child(
        child,
        ([[require('herdr.state').label(require('herdr.state').terminal(%q)) == 'rename-probe']]):format(t.address)
    )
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

T["attach buffer closes when the directly launched process exits with an error"] = function()
    local t = server.cli("run", "--json", "--bg", "--", "sh", "-c", "echo exit-ready; read -r go; exit 7")
    child.cmd("Herdr attach " .. t.address)
    wait_screen("exit-ready")
    local buf = child.fn.bufnr()
    server.cli("keys", t.address, "enter", "--json")
    H.wait_child(child, ([[not vim.api.nvim_buf_is_valid(%d) or not vim.bo[%d].buflisted]]):format(buf, buf))
    eq(server.cli("get", t.address, "--json").exit_code, 7)
end

T["child exit returns to the shell and detach leaves the shell running"] = function()
    local script = [[
        sh -c 'echo child-ready; read -r go; exit 7'
        echo back-to-shell
        read -r done
    ]]
    local t = server.cli("run", "--json", "--bg", "--", "sh", "-c", script)
    child.cmd("Herdr attach " .. t.address)
    wait_screen("child-ready")
    local buf = child.fn.bufnr()
    server.cli("keys", t.address, "enter", "--json")
    wait_screen("back-to-shell")
    eq(child.fn.bufnr(), buf)
    child.cmd("Herdr detach")
    H.wait_child(child, ([[not vim.api.nvim_buf_is_valid(%d) or not vim.bo[%d].buflisted]]):format(buf, buf))
    eq(server.cli("get", t.address, "--json").state, "live")
    child.cmd("Herdr attach " .. t.address)
    wait_screen("back-to-shell")
    buf = child.fn.bufnr()
    server.cli("keys", t.address, "enter", "--json")
    H.wait_child(child, ([[not vim.api.nvim_buf_is_valid(%d) or not vim.bo[%d].buflisted]]):format(buf, buf))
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

T["hybrid picker toggles files and processes and filters files by live terminal directory"] = function()
    local base = vim.uv.fs_realpath(vim.env.XDG_DATA_HOME)
    base = base .. "/picker-files"
    local live, other = base .. "/live", base .. "/live-other"
    vim.fn.mkdir(live, "p")
    vim.fn.mkdir(other, "p")
    vim.fn.writefile({ "file preview marker" }, live .. "/live-file.txt")
    vim.fn.writefile({ "outside the live directory" }, other .. "/other-file.txt")
    local t = server.cli(
        "run",
        "--json",
        "--bg",
        "--cwd",
        live,
        "--name",
        "explore-probe",
        "--",
        "sh",
        "-c",
        "echo process-preview-marker; exec sleep 60"
    )
    child.lua([[require('snacks').setup({ picker = { enabled = true }, image = { enabled = false } })]])
    child.cmd("Herdr explore " .. base)
    child.lua([[
        _G.p = assert(Snacks.picker.get({source='herdr_explore',tab=false})[1], 'picker did not open')
        _G.files = function()
            local matches = {}
            for _, i in ipairs(_G.p.finder.items) do
                if i.file then matches[#matches+1] = vim.fs.normalize(i.file) end
            end
            table.sort(matches)
            return table.concat(matches, '|')
        end
        _G.process_count = function()
            return #vim.tbl_filter(function(i) return i.terminal ~= nil end, _G.p.finder.items)
        end
    ]])
    H.wait_child(child, [[_G.process_count() == 1 and _G.files() == 'live-other/other-file.txt|live/live-file.txt']])
    child.type_keys("<C-l>")
    H.wait_child(child, [[_G.process_count() == 1 and _G.files() == 'live/live-file.txt']])
    child.type_keys("<C-g>")
    H.wait_child(child, [[_G.process_count() == 0 and _G.files() == 'live/live-file.txt']])
    H.wait_child(
        child,
        [[vim.api.nvim_buf_is_valid(_G.p.preview.win.buf) and
        table.concat(vim.api.nvim_buf_get_lines(_G.p.preview.win.buf, 0, -1, false), '\n'):find('file preview marker', 1, true) ~= nil]]
    )
    child.type_keys("<CR>")
    H.wait_child(child, ([[vim.api.nvim_buf_get_name(0) == %q]]):format(live .. "/live-file.txt"))

    child.cmd("Herdr explore " .. base)
    child.lua([=[_G.p = Snacks.picker.get({source='herdr_explore',tab=false})[1]]=])
    H.wait_child(child, [[_G.p and _G.p.input.win:win_valid()]])
    child.type_keys("<C-g>", "<C-g>")
    H.wait_child(child, [[_G.process_count() == 1 and _G.files() == '']])
    H.wait_child(
        child,
        [[vim.api.nvim_buf_is_valid(_G.p.preview.win.buf) and
        table.concat(vim.api.nvim_buf_get_lines(_G.p.preview.win.buf, 0, -1, false), '\n'):find('process-preview-marker', 1, true) ~= nil]]
    )
    child.type_keys("<CR>")
    H.wait_child(child, ([[vim.b.herdr_address == %q]]):format(t.address))
end

T["both pickers put waiting processes before working and idle processes"] = function()
    for _, status in ipairs({ "idle", "working", "blocked" }) do
        local command = ([[printf '\033]7501;state=%s:app=probe\007'; exec sleep 60]]):format(status)
        local t = server.cli("run", "--json", "--bg", "--name", status .. "-probe", "--", "sh", "-c", command)
        eq(
            vim.wait(5000, function()
                local current = server.cli("get", t.address, "--json")
                return type(current.status) == "table" and current.status.state == status
            end),
            true
        )
    end
    child.lua([[
        require('snacks').setup({ picker = { enabled = true }, image = { enabled = false } })
        _G.process_order = function(source)
            local p = Snacks.picker.get({source=source, tab=false})[1]
            if not p then return '' end
            local names = {}
            for _, item in ipairs(p.finder.items) do
                if item.terminal then names[#names+1] = item.name end
            end
            return table.concat(names, '|')
        end
    ]])
    child.cmd("Herdr pick")
    H.wait_child(child, [[_G.process_order('herdr') == 'blocked-probe|working-probe|idle-probe']])
    child.lua([=[Snacks.picker.get({source='herdr', tab=false})[1]:close()]=])
    child.cmd("Herdr explore")
    H.wait_child(child, [[_G.process_order('herdr_explore') == 'blocked-probe|working-probe|idle-probe']])
end

T["visiting a done terminal clears its local status until the next completion"] = function()
    local script = [[
        printf '\033]7501;state=done:app=probe\007'
        read -r first
        printf '\033]7501;state=working:app=probe\007'
        read -r second
        printf '\033]7501;state=done:app=probe\007'
        exec sleep 60
    ]]
    local t = server.cli("run", "--json", "--bg", "--name", "seen-probe", "--", "sh", "-c", script)
    local function wait_status(word)
        H.wait_child(
            child,
            ([[ (function()
            local state = require('herdr.state')
            local t = state.terminal(%q)
            if not t then return false end
            local _, observed = state.status(t)
            return observed == %q
        end)() ]]):format(t.address, word)
        )
    end
    child.cmd("Herdr tree")
    wait_status("done")
    child.cmd("Herdr attach " .. t.address)
    wait_status("idle")
    eq(server.cli("get", t.address, "--json").status.state, "done")
    child.lua([[vim.g.test_terminal_win = vim.api.nvim_get_current_win()]])
    child.cmd("Herdr tree")
    server.cli("keys", t.address, "enter", "--json")
    wait_status("working")
    server.cli("keys", t.address, "enter", "--json")
    wait_status("done")
    child.lua([[vim.api.nvim_set_current_win(vim.g.test_terminal_win)]])
    wait_status("idle")
end

T["scrolling into Core history keeps the native terminal and its colors"] = function()
    local script = [[
        printf '\033[31mRED-HISTORY\033[0m\n'
        printf '\033[34mBLUE-HISTORY\033[0m\n'
        i=0; while [ "$i" -lt 80 ]; do echo "line $i"; i=$((i+1)); done
        echo live-marker
        exec sleep 60
    ]]
    local t = server.cli("run", "--bg", "--json", "--", "sh", "-c", script)
    child.cmd("Herdr attach " .. t.address)
    wait_screen("live-marker")
    child.lua([[vim.g.probe_buf=vim.api.nvim_get_current_buf(); vim.o.mouse='a']])
    child.type_keys("G", "z", "b")
    child.lua([[vim.g.probe_top = vim.fn.line('w0'); vim.api.nvim_input_mouse('wheel', 'up', '', 0, 5, 10)]])
    H.wait_child(child, [[vim.fn.line('w0') < vim.g.probe_top]])
    child.type_keys("gg")
    wait_screen("RED-HISTORY")
    eq(child.lua_get([[vim.api.nvim_get_current_buf() == vim.g.probe_buf]]), true)
    child.lua([[vim.cmd('redraw!')]])
    eq(
        child.lua_get([[ (function()
        for row=1,vim.o.lines-3 do
            if vim.fn.screenstring(row,1) == 'R' and vim.fn.screenstring(row+1,1) == 'B' then
                return vim.fn.screenattr(row,1) ~= vim.fn.screenattr(row+1,1)
            end
        end
        return false
    end)() ]]),
        true
    )
end

T["terminal scrolling allows eight blank rows past the end, but no more"] = function()
    local t = server.cli("run", "--bg", "--json", "--", "sh", "-c", "seq 80; echo bottom-probe; exec sleep 60")
    -- Create both splits before attaching so starting the mouse test does not
    -- race a PTY resize and repaint in the terminal being scrolled.
    child.cmd("vertical new")
    child.cmd("Herdr attach " .. t.address)
    wait_screen("bottom-probe")
    child.type_keys("G", "z", "b")
    child.lua([[
        _G.blank_rows = function(win)
            local info = vim.fn.getwininfo(win)[1]
            return info.topline + info.height - 1 - vim.api.nvim_buf_line_count(info.bufnr)
        end
    ]])
    child.type_keys("9", "9", "<C-e>")
    eq(child.lua_get([[_G.blank_rows(vim.api.nvim_get_current_win())]]), 8)
    child.type_keys("z", "b")
    child.lua([[
        vim.g.probe_win = vim.api.nvim_get_current_win()
        vim.o.mouse = 'a'
    ]])
    child.cmd("wincmd p")
    child.lua([[
        local pos = vim.api.nvim_win_get_position(vim.g.probe_win)
        _G.wheel_down = function()
            vim.api.nvim_input_mouse('wheel', 'down', '', 0, pos[1] + 5, pos[2] + 4)
        end
    ]])
    for _ = 1, 15 do
        child.lua([[_G.wheel_down()]])
        child.cmd("redraw")
    end
    eq(child.lua_get([[_G.blank_rows(vim.g.probe_win)]]), 8)
    eq(child.lua_get([[vim.api.nvim_get_current_win() ~= vim.g.probe_win]]), true)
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
