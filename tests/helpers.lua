local H = {}

H.root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")

--- A child Neovim started with the test init.
function H.child()
    local child = MiniTest.new_child_neovim()
    child.setup = function()
        child.restart({ "-u", H.root .. "/tests/init.lua" })
        child.o.lines, child.o.columns = 40, 160
    end
    return child
end

--- Wait in the child until `expr` (Lua expression string) is truthy.
function H.wait_child(child, expr, timeout)
    local ok = vim.wait(timeout or 5000, function()
        return child.lua_get(expr) == true
    end, 50)
    if not ok then
        error("timed out waiting for: " .. expr, 2)
    end
end

function H.core()
    local bin = vim.env.HC_BIN or vim.fn.exepath("hc")
    assert(vim.fn.executable(bin) == 1, "Install hc or set HC_BIN")
    local function cli(...)
        local r = vim.system({ bin, ... }, { text = true, timeout = 15000 }):wait()
        assert(r.code == 0, (r.stderr or "") .. (r.stdout or ""))
        return vim.json.decode(r.stdout)
    end
    cli("server", "start", "--json")
    return { bin = bin, cli = cli }
end

return H
