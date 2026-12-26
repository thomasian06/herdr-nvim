local H = dofile("tests/helpers.lua")
local eq = MiniTest.expect.equality
local child = H.child()
local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

T["commands and default keymaps"] = function()
    child.lua([[require('herdr').setup({})]])
    eq(child.fn.exists(":Herdr"), 2)
    for _, lhs in ipairs({ "<leader>aa", "<leader>ap", "<leader>ac", "<leader>an", "<leader>ai" }) do
        eq(child.fn.maparg(lhs, "n") ~= "", true)
    end
end

T["tree keeps configurable keys and a native scroll margin"] = function()
    child.lua([[
        require('herdr').setup({ hc_bin = '/missing/hc', tree = { keys = { x = 'stop', d = false } } })
        vim.o.scrolloff = 999
    ]])
    child.cmd("Herdr tree")
    eq(child.wo.scrolloff, 4)
    eq(child.fn.maparg("d", "n"), "")
    eq(child.fn.maparg("x", "n") ~= "", true)
    eq(child.fn.maparg("<CR>", "n") ~= "", true)
end

T["missing hc is reported without attempting setup"] = function()
    child.lua([[require('herdr').setup({ hc_bin = '/missing/hc' })]])
    child.cmd("Herdr tree")
    H.wait_child(child, [[(require('herdr.state').error or ''):find('install Herdr Core', 1, true) ~= nil]])
end

return T
