vim.pack.add({
    { src = "https://github.com/olimorris/codecompanion.nvim" },
})

-- claude_code is an ACP adapter: it runs `claude-agent-acp` (npm package
-- @agentclientprotocol/claude-agent-acp, installed under ~/.npm-global), which
-- uses the Claude Code login, so it bills the subscription and not the API
require("codecompanion").setup({
    interactions = {
        inline = { adapter = "claude_code" },
        chat = { adapter = "claude_code" },
    },
})

-- inline prompt: opens a floating input at the cursor; on a selection it works on
-- those lines, otherwise on the buffer
vim.keymap.set("n", "<leader>i", "<cmd>CodeCompanion<cr>", { desc = "AI inline prompt" })
vim.keymap.set("v", "<leader>i", ":CodeCompanion<cr>", { desc = "AI inline prompt" })
vim.keymap.set({ "n", "v" }, "<leader>I", "<cmd>CodeCompanionChat Toggle<cr>", { desc = "AI chat" })

-- an inline prompt shows nothing while the agent works (~10s with Claude Code),
-- so put a spinner at the end of the first line it's editing
local ns = vim.api.nvim_create_namespace("codecompanion-inline-spinner")
local frames = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }
local spinners = {}

local function stop_spinner(id)
    local s = spinners[id]
    if not s then
        return
    end
    spinners[id] = nil
    s.timer:stop()
    s.timer:close()
    if vim.api.nvim_buf_is_valid(s.bufnr) then
        pcall(vim.api.nvim_buf_del_extmark, s.bufnr, ns, s.mark)
    end
end

vim.api.nvim_create_autocmd("User", {
    pattern = { "CodeCompanionInlineStarted", "CodeCompanionInlineFinished" },
    group = vim.api.nvim_create_augroup("codecompanion-inline-spinner", { clear = true }),
    callback = function(ev)
        local d = ev.data
        if ev.match == "CodeCompanionInlineFinished" then
            return stop_spinner(d.id)
        end

        local row = d.range.editable.first - 1
        local label = " " .. d.adapter.formatted_name .. " is working (q to stop)"
        local s = { bufnr = d.bufnr, timer = vim.uv.new_timer(), frame = 1 }
        local function draw()
            s.mark = vim.api.nvim_buf_set_extmark(s.bufnr, ns, row, 0, {
                id = s.mark,
                virt_text = { { frames[s.frame] .. label, "Comment" } },
                virt_text_pos = "eol",
            })
        end
        draw()
        spinners[d.id] = s
        s.timer:start(100, 100, vim.schedule_wrap(function()
            if not spinners[d.id] or not vim.api.nvim_buf_is_valid(s.bufnr) then
                return stop_spinner(d.id)
            end
            s.frame = s.frame % #frames + 1
            pcall(draw)
        end))
    end,
})
