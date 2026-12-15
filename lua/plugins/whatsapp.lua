-- the Go bridge has to be compiled on install/update (needs go + a C compiler)
local function build(path)
    vim.notify("whatsapp.nvim: building bridge...", vim.log.levels.INFO)
    local res = vim.system({ "make", "build" }, { cwd = path }):wait()
    if res.code ~= 0 then
        vim.notify("whatsapp.nvim: build failed\n" .. (res.stderr or ""), vim.log.levels.ERROR)
    end
end

vim.api.nvim_create_autocmd("PackChanged", {
    desc = "Build whatsapp.nvim bridge",
    group = vim.api.nvim_create_augroup("whatsapp-pack-changed", { clear = true }),
    callback = function(event)
        local kind = event.data.kind
        if event.data.spec.name == "whatsapp.nvim" and (kind == "install" or kind == "update") then
            build(event.data.path)
        end
    end,
})

vim.pack.add({
    { src = "https://github.com/dwmkerr/whatsapp.nvim" },
})

-- the actual plugin lives in dist/
local path = vim.pack.get({ "whatsapp.nvim" })[1].path
vim.opt.rtp:append(path .. "/dist")

-- never show as online: turn every presence request into "offline"
-- (side effect: no typing indicators, WhatsApp only sends those to online devices)
local client = require("whatsapp.client")
local request = client.request
client.request = function(method, params, cb)
    if method == "presence" then
        params = { available = false }
    end
    return request(method, params, cb)
end

require("whatsapp").setup()
