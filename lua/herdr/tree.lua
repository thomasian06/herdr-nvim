local state = require("herdr.state")
local style_mod = require("herdr.style")
local terminal = require("herdr.terminal")

local M = {}

local ns = vim.api.nvim_create_namespace("herdr_tree")
local buf ---@type integer?
local style ---@type table
local line_nodes = {} ---@type table<integer, table> 1-based line -> node
local node_lines = {} ---@type table<string, integer> node key -> line
local collapsed = {} ---@type table<string, boolean> node key -> collapsed
local nvim_focused = true
local path_style ---@type string?

local function paths()
    return path_style or require("herdr.config").options.tree.path_style
end

local function trim_path(path)
    return path and path:gsub("(.)/+$", "%1") or nil
end

local function parent(path)
    if not path or path == "" or path == "/" then
        return nil
    end
    local dir = path:match("^(.+)/[^/]+$")
    return dir or (path:sub(1, 1) == "/" and "/" or nil)
end

local function directory(host, cwd)
    local path = cwd or ""
    local entry = host.projects[path]
    if not entry then
        entry = {
            key = "project:" .. host.machine .. "/" .. path,
            name = state.text(cwd) or "(no directory)",
            machine = host.machine,
            kind = "project",
            cwd = cwd,
            children = {},
        }
        host.projects[path] = entry
    end
    return entry
end

local function directory_roots()
    local config = require("herdr.config").options
    local roots = { ["local"] = vim.fn.expand(config.projects_dir or vim.fn.getcwd()) }
    for _, profile in ipairs(config.profiles) do
        -- A remote path must not be expanded against the editor's home.
        if profile.name and type(profile.projects_dir) == "string" and profile.projects_dir:sub(1, 1) == "/" then
            roots[profile.name] = profile.projects_dir
        end
    end
    for name, path in pairs(roots) do
        roots[name] = trim_path(path)
    end
    return roots
end

local function build()
    local root = { key = "root", children = {} }
    local machines = {}
    local function machine(name)
        if not machines[name] then
            machines[name] = {
                key = "machine:" .. name,
                name = name,
                machine = name,
                kind = "machine",
                children = {},
                projects = {},
            }
            root.children[#root.children + 1] = machines[name]
        end
        return machines[name]
    end
    local snapshot = state.snapshot or {}
    machine("local")
    for _, m in ipairs(snapshot.machines or {}) do
        local node = machine(m.name)
        if m.state ~= "connected" then
            node.detail = state.text(m.state)
        end
    end
    for _, t in ipairs(snapshot.terminals or {}) do
        local host = machine(state.machine(t.address))
        local cwd = trim_path(state.cwd(t))
        local group = directory(host, cwd)
        local launch_dir = type(t.cwd) == "string" and t.cwd ~= "" and trim_path(t.cwd) or nil
        local prefix = launch_dir == "/" and "/" or (launch_dir and launch_dir .. "/")
        if cwd and prefix and cwd ~= launch_dir and vim.startswith(cwd, prefix) then
            directory(host, launch_dir)
        end
        group.children[#group.children + 1] = {
            key = "terminal:" .. t.address,
            id = t.address,
            name = state.label(t),
            kind = "terminal",
            machine = host.machine,
            cwd = cwd,
            terminal = t,
            detail = state.agent(t),
        }
    end
    table.sort(root.children, function(a, b)
        return a.name < b.name
    end)
    local short = paths() == "short"
    local function sort_children(node)
        local counts = {}
        for _, child in ipairs(node.children) do
            if child.kind == "project" then
                local leaf = state.directory_leaf(child.name)
                counts[leaf] = (counts[leaf] or 0) + 1
            end
        end
        for _, child in ipairs(node.children) do
            if child.kind == "project" then
                local leaf = state.directory_leaf(child.name)
                if short and counts[leaf] == 1 then
                    child.name = leaf
                end
                sort_children(child)
            end
        end
        table.sort(node.children, function(a, b)
            if a.kind ~= b.kind then
                return a.kind == "project"
            end
            return a.name == b.name and a.key < b.key or a.name < b.name
        end)
    end
    local roots = directory_roots()
    for _, host in ipairs(root.children) do
        -- Fill intermediate directories only below a known root or a directory
        -- already represented by a terminal. Don't invent the rest of the filesystem.
        for _, path in ipairs(vim.tbl_keys(host.projects)) do
            local missing = {}
            local ancestor = parent(path)
            while ancestor and ancestor ~= roots[host.machine] and not host.projects[ancestor] do
                missing[#missing + 1] = ancestor
                ancestor = parent(ancestor)
            end
            if ancestor then
                for _, dir in ipairs(missing) do
                    directory(host, dir)
                end
            end
        end
        for path, entry in pairs(host.projects) do
            local container = host.projects[parent(path)] or host
            container.children[#container.children + 1] = entry
        end
        sort_children(host)
    end
    return root
end

local function win()
    if not (buf and vim.api.nvim_buf_is_valid(buf)) then
        return nil
    end
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.api.nvim_win_get_buf(w) == buf then
            return w
        end
    end
end

-- A sole tiled window has to fill the screen. Save the tree's width while
-- it shares the tab, so opening an editor again doesn't split it in half.
local function remember_width()
    local w = win()
    if not w then
        return
    end
    for _, other in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if other ~= w and vim.api.nvim_win_get_config(other).relative == "" then
            vim.w[w].herdr_width = vim.api.nvim_win_get_width(w)
            return
        end
    end
end

function M.open_editor(sidebar)
    local width = vim.w[sidebar].herdr_width or style_mod.get().width
    local position = vim.w[sidebar].herdr_position or style_mod.get().position
    vim.cmd(position == "right" and "aboveleft vsplit" or "belowright vsplit")
    local editor = vim.api.nvim_get_current_win()
    vim.wo[editor].winfixwidth = false
    vim.api.nvim_win_call(sidebar, function()
        vim.cmd("vertical resize " .. width)
    end)
    return editor
end

local function current_node()
    local w = win()
    return w and line_nodes[vim.api.nvim_win_get_cursor(w)[1]] or nil
end

function M.context()
    if win() == vim.api.nvim_get_current_win() then
        return current_node() or {}
    end
    return {}
end

local function render()
    if not (buf and vim.api.nvim_buf_is_valid(buf)) then
        return
    end
    local w = win()
    local cursor_key
    if not cursor_key and w then
        local n = line_nodes[vim.api.nvim_win_get_cursor(w)[1]]
        cursor_key = n and n.key
    end

    local lines, marks, virt = {}, {}, {}
    line_nodes, node_lines = {}, {}
    local attached = terminal.attached()

    local function add(text, node, hls, right)
        lines[#lines + 1] = text
        if node then
            line_nodes[#lines] = node
            node_lines[node.key] = #lines
        end
        for _, h in pairs(hls or {}) do
            if h[2] > h[1] then
                marks[#marks + 1] = { #lines - 1, h[1], h[2], h[3] }
            end
        end
        if right and #right > 0 then
            virt[#virt + 1] = { #lines - 1, right }
        end
    end

    local root = build()
    local root_text = style.icons.root .. "Herdr Core"
    add(root_text, root, { { 0, #root_text, "HerdrRoot" } })

    if state.error then
        for _, l in ipairs(vim.split(state.error, "\n")) do
            add("  " .. l, nil, { { 0, #l + 2, "HerdrError" } })
        end
    end
    if not state.snapshot and not state.error then
        local hint = "  connecting to Core…"
        add("", nil)
        add(hint, nil, { { 0, #hint, "HerdrMuted" } })
    end

    local function walk(node, guides)
        for i, child in ipairs(node.children or {}) do
            local last = i == #node.children
            local prefix = guides .. (last and style.indent.last or style.indent.middle)
            local open = child.children and not collapsed[child.key]
            local icon, icon_hl, name_hl
            if child.kind == "project" then
                icon = open and style.icons.space_open or style.icons.space_closed
                icon_hl, name_hl = style.hl.space, style.hl.space
            elseif child.kind == "machine" then
                icon = style.icons.root
                icon_hl, name_hl = "HerdrRoot", "HerdrRoot"
            else
                icon = child.detail and style.icons.agent or style.icons.shell
                icon_hl, name_hl = child.detail and "HerdrAgentIcon" or "HerdrShellIcon", "HerdrName"
            end
            if attached[child.id] then
                name_hl = "HerdrAttached"
            end
            local detail = child.detail and ("  " .. child.detail) or ""
            local text = prefix .. icon .. child.name .. detail
            local c1, c2 = #prefix, #prefix + #icon
            local c3 = c2 + #child.name
            local right = {}
            if attached[child.id] then
                right[#right + 1] = { style.icons.attached .. " ", "HerdrAttached" }
            end
            local st = child.terminal and state.status(child.terminal)
            if st then
                right[#right + 1] = { st.icon .. " ", st.hl }
            end
            add(text, child, {
                { 0, c1, style.hl.indent },
                { c1, c2, icon_hl },
                { c2, c3, name_hl },
                { c3, #text, "HerdrMuted" },
            }, right)
            if open then
                walk(child, guides .. (last and style.indent.blank or style.indent.vertical))
            end
        end
    end
    walk(root, "")

    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    for _, m in ipairs(marks) do
        -- HerdrFocused (bold) layers on top of the name's own color.
        local priority = m[4] == "HerdrFocused" and 200 or 100
        vim.api.nvim_buf_set_extmark(buf, ns, m[1], m[2], { end_col = m[3], hl_group = m[4], priority = priority })
    end
    for _, v in ipairs(virt) do
        vim.api.nvim_buf_set_extmark(buf, ns, v[1], 0, { virt_text = v[2], virt_text_pos = "right_align" })
    end

    if w and cursor_key and node_lines[cursor_key] then
        vim.api.nvim_win_set_cursor(w, { node_lines[cursor_key], 0 })
    end
end

function M.paths(mode)
    if not mode or mode == "" then
        mode = paths() == "short" and "full" or "short"
    end
    if mode ~= "short" and mode ~= "full" then
        return vim.notify("Usage: Herdr paths [short|full]", vim.log.levels.WARN)
    end
    path_style = mode
    render()
end

local function open(how)
    local n = current_node()
    if not n then
        return
    end
    if n.id then
        terminal.open(n.id, { how = how })
    elseif n.children then
        collapsed[n.key] = not collapsed[n.key]
        render()
    end
end

local function open_all()
    local addresses = {}
    local function collect(n)
        if n.id then
            addresses[#addresses + 1] = n.id
        end
        for _, child in ipairs(n.children or {}) do
            collect(child)
        end
    end
    local n = current_node()
    if n then
        collect(n)
        terminal.open_many(addresses)
    end
end

local function fold(close)
    local n = current_node()
    if n and n.children then
        collapsed[n.key] = close
        render()
    end
end

local function scroll(key)
    local w = win()
    if w then
        vim.api.nvim_win_call(w, function()
            vim.cmd.normal({ vim.keycode(key), bang = true })
        end)
    end
end

local ACTIONS = {
    { "open", "Open terminal / toggle group", open },
    {
        "rename",
        "Rename terminal or machine",
        function()
            local n = current_node()
            if n and n.id then
                require("herdr").rename(n.id)
            elseif n and n.kind == "machine" and n.machine ~= "local" then
                require("herdr").rename_machine(n.machine)
            end
        end,
    },
    {
        "paths",
        "Toggle short and full directory paths",
        function()
            M.paths()
        end,
    },
    { "open_all", "Open group in a Neovim tab", open_all },
    {
        "expand",
        "Expand group",
        function()
            fold(false)
        end,
    },
    {
        "collapse",
        "Collapse group",
        function()
            fold(true)
        end,
    },
    {
        "vsplit",
        "Open in vertical split",
        function()
            open("vsplit")
        end,
    },
    {
        "split",
        "Open in horizontal split",
        function()
            open("split")
        end,
    },
    {
        "tab",
        "Open in Neovim tab",
        function()
            open("tab")
        end,
    },
    {
        "shell",
        "Open a new shell terminal",
        function()
            require("herdr").launch(nil, { shell = true })
        end,
    },
    {
        "stop",
        "Stop terminal (confirm)",
        function()
            local n = current_node()
            if n and n.id then
                require("herdr").stop(n.id)
            end
        end,
    },
    {
        "collapse_all",
        "Collapse all groups",
        function()
            for _, m in ipairs(build().children) do
                collapsed[m.key] = true
                for _, project in ipairs(m.children) do
                    collapsed[project.key] = true
                end
            end
            render()
        end,
    },
    {
        "launch",
        "Choose a program to launch",
        function()
            require("herdr").launch()
        end,
    },
    {
        "connect",
        "Select profile",
        function()
            require("herdr").connect()
        end,
    },
    {
        "refresh",
        "Refresh",
        function()
            state.start()
            state.refresh()
        end,
    },
    {
        "scroll_down",
        "Scroll down",
        function()
            scroll("<C-d>")
        end,
    },
    {
        "scroll_up",
        "Scroll up",
        function()
            scroll("<C-u>")
        end,
    },
    {
        "close",
        "Close tree",
        function()
            M.close()
        end,
    },
    {
        "help",
        "Show help",
        function()
            M.help()
        end,
    },
}

function M.help()
    local by = require("herdr.keys").by_action(require("herdr.config").options.tree.keys)
    local lines = { " herdr tree", "" }
    for _, a in ipairs(ACTIONS) do
        if by[a[1]] and a[1] ~= "help" then
            lines[#lines + 1] = string.format("  %-14s %s", table.concat(by[a[1]], " "), a[2])
        end
    end
    local hbuf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(hbuf, 0, -1, false, lines)
    vim.bo[hbuf].modifiable = false
    local width = 0
    for _, l in ipairs(lines) do
        width = math.max(width, vim.fn.strdisplaywidth(l) + 2)
    end
    local hwin = vim.api.nvim_open_win(hbuf, true, {
        relative = "editor",
        width = width,
        height = #lines,
        row = math.floor((vim.o.lines - #lines) / 2),
        col = math.floor((vim.o.columns - width) / 2),
        style = "minimal",
        border = "rounded",
        title = " help ",
        title_pos = "center",
    })
    vim.api.nvim_buf_set_extmark(hbuf, ns, 0, 0, { end_col = #lines[1], hl_group = "Title" })
    local close_keys = { "q", "<Esc>" }
    vim.list_extend(close_keys, by.help or {})
    for _, key in ipairs(close_keys) do
        vim.keymap.set("n", key, function()
            pcall(vim.api.nvim_win_close, hwin, true)
        end, { buffer = hbuf, nowait = true })
    end
end

-- Window ----------------------------------------------------------------------

local function setup_buffer()
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(buf, "herdr://tree")
    vim.bo[buf].filetype = "herdr"
    vim.bo[buf].bufhidden = "hide"
    vim.bo[buf].modifiable = false
    local tree_actions = {}
    for _, a in ipairs(ACTIONS) do
        tree_actions[a[1]] = { desc = "herdr: " .. a[2], fn = a[3] }
    end
    require("herdr.keys").apply(buf, require("herdr.config").options.tree.keys, tree_actions)
end

function M.open()
    style_mod.define_highlights()
    style = style_mod.get()
    if not (buf and vim.api.nvim_buf_is_valid(buf)) then
        setup_buffer()
    end
    local w = win()
    if not w then
        vim.cmd((style.position == "right" and "botright" or "topleft") .. " vertical " .. style.width .. "split")
        w = vim.api.nvim_get_current_win()
        assert(buf, "herdr: tree buffer missing")
        vim.api.nvim_win_set_buf(w, buf)
        local wo = vim.wo[w]
        wo.number, wo.relativenumber, wo.signcolumn = false, false, "no"
        wo.foldcolumn, wo.spell, wo.list, wo.wrap = "0", false, false, false
        wo.winfixwidth, wo.cursorline = true, true
        vim.w[w].herdr_width = vim.api.nvim_win_get_width(w)
        vim.w[w].herdr_position = style.position
        wo.cursorlineopt = "line"
        wo.cursorcolumn = false
        local highlights = vim.split(wo.winhighlight, ",", { trimempty = true })
        highlights = vim.tbl_filter(function(hl)
            return not hl:match("^CursorLine:")
        end, highlights)
        highlights[#highlights + 1] = "CursorLine:HerdrTreeCursorLine"
        wo.winhighlight = table.concat(highlights, ",")
        wo.scrolloff = require("herdr.config").options.tree.scrolloff
        wo.statuscolumn = ""
    end
    vim.api.nvim_set_current_win(w)
    vim.wo[w].cursorline = nvim_focused
    state.start()
    render()
end

function M.close()
    local w = win()
    if w and #vim.api.nvim_tabpage_list_wins(0) > 1 then
        vim.api.nvim_win_close(w, true)
    end
end

function M.toggle()
    if win() then
        M.close()
    else
        M.open()
    end
end

M.render = render

state.on_change(function()
    vim.schedule(render)
end)

local group = vim.api.nvim_create_augroup("herdr_tree", { clear = true })
vim.api.nvim_create_autocmd("ColorScheme", { group = group, callback = style_mod.define_highlights })
vim.api.nvim_create_autocmd({ "WinResized", "WinClosed" }, { group = group, callback = remember_width })
vim.api.nvim_create_autocmd({ "WinEnter", "WinLeave", "BufEnter", "BufLeave", "FocusGained", "FocusLost" }, {
    group = group,
    callback = function(ev)
        if ev.event == "FocusGained" then
            nvim_focused = true
        elseif ev.event == "FocusLost" then
            nvim_focused = false
        end
        local w = win()
        if w then
            local leaving = ev.event == "WinLeave" or ev.event == "BufLeave"
            vim.wo[w].cursorline = nvim_focused and w == vim.api.nvim_get_current_win() and not leaving
        end
    end,
})
vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = { "HerdrAttach", "HerdrDetach" },
    callback = function()
        vim.schedule(render)
    end,
})
vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    pattern = "herdr://*",
    callback = function()
        vim.schedule(render)
    end,
})

return M
