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

-- the actual plugin lives in dist/; use my local clone (Lua and bridge) while
-- its fixes aren't upstream, as long as its bridge is built
local local_dist = vim.fs.normalize("~/projects/nvim/whatsapp.nvim/dist")
if vim.uv.fs_stat(local_dist .. "/bin/wa-bridge") then
    vim.opt.rtp:append(local_dist)
else
    vim.opt.rtp:append(vim.pack.get({ "whatsapp.nvim" })[1].path .. "/dist")
end

-- never show as online: turn every presence request into "offline"
-- (side effect: no typing indicators, WhatsApp only sends those to online devices)
local client = require("whatsapp.client")

-- refresh the unread count in dwmblocks (signal 12, see blocks.h)
local refresh_timer = assert(vim.uv.new_timer())
local function refresh_bar()
    refresh_timer:start(500, 0, function()
        vim.system({ "pkill", "-RTMIN+12", "dwmblocks" })
    end)
end

local request = client.request
client.request = function(method, params, cb)
    if method == "presence" then
        params = { available = false }
    elseif method == "chat.read" or method == "chat.unread" then
        local done = cb
        cb = function(...)
            refresh_bar()
            if done then
                return done(...)
            end
        end
    end
    return request(method, params, cb)
end

-- the plugin clears every listener when it opens, so add ours back each time
local bar_events = { ["chats.changed"] = true, message = true, ["sync.done"] = true, logged_out = true }
local clear_listeners = client.clear_listeners
client.clear_listeners = function()
    clear_listeners()
    client.on("*", function(event)
        if bar_events[event] then
            refresh_bar()
        end
    end)
end

require("whatsapp").setup()
