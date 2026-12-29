-- Mail through notmuch: mbsync keeps ~/.local/share/mail in sync with Gmail
-- (the mail-sync script and timer in dotfiles), msmtp sends.
vim.pack.add({
    { src = "https://github.com/yousefakbar/notmuch.nvim" },
})

local function debounce(ms, fn)
    local timer = assert(vim.uv.new_timer())
    return function()
        timer:start(ms, 0, fn)
    end
end

-- unread mail older than this is left out by u and the unread search, same as
-- the count in dwmblocks (scripts/mail.sh there)
local unread_max_age = "7days"
local recent_unread = "tag:unread and date:" .. unread_max_age .. ".."

-- refresh the unread count in dwmblocks (signal 13, see blocks.h)
local refresh_bar = debounce(500, function()
    vim.system({ "pkill", "-RTMIN+13", "dwmblocks" })
end)

-- push read/archive changes to Gmail soon, rather than on the next timer run
local push = debounce(10000, function()
    vim.system({ "mail-sync", "-q" })
end)

local function changed()
    refresh_bar()
    push()
end

-- setup asks notmuch for its config, so only do it the first time mail is opened
local loaded = false
local function load()
    if loaded then
        return true
    end
    local nm = require("notmuch")
    nm.setup({
        maildir_sync_cmd = "mail-sync",
        sync = { sync_mode = "background" },
        render_html_body = true,
        -- the default saved searches of the Emacs client (minus drafts, which
        -- aren't synced), but unread is only recent inbox mail, as in the bar
        queries = {
            { name = "inbox", query = "tag:inbox" },
            { name = "unread", query = "tag:inbox and " .. recent_unread },
            { name = "flagged", query = "tag:flagged" },
            { name = "sent", query = "tag:sent" },
            { name = "all mail", query = "*" },
        },
        -- the default columns, with narrower tags to leave room for the subject
        search = {
            columns = {
                { field = "date", width = 12 },
                { field = "count", width = 7, align = "right" },
                { field = "authors", width = 24 },
                { field = "subject", width = "fill", min_width = 20 },
                { field = "tags", width = 16 },
            },
        },
    })
    -- setup leaves the options unset when notmuch isn't configured
    if not require("notmuch.config").options then
        return false
    end

    -- the plugin draws read and unread threads alike: make unread ones bold and
    -- grey out the rest. The unread and inbox tags are left out of the list, K
    -- still shows them
    local render = require("notmuch.search.render")
    local render_rows = render.render
    render.render = function(records, ...)
        local shown = vim.tbl_map(function(record)
            return vim.tbl_extend("force", record, {
                tags = vim.tbl_filter(function(tag)
                    return tag ~= "unread" and tag ~= "inbox"
                end, record.tags or {}),
            })
        end, records)
        local result = render_rows(shown, ...)
        for _, span in ipairs(result.highlights) do
            local record = records[result.rows[span.row + 1]]
            if record then
                local tags = record.tags or {}
                if vim.tbl_contains(tags, "unread") then
                    span.group = { span.group, "MailUnread" }
                elseif not vim.tbl_contains(tags, "flagged") then
                    span.group = "MailRead"
                end
            end
        end
        return result
    end
    vim.api.nvim_set_hl(0, "MailUnread", { default = true, bold = true })
    vim.api.nvim_set_hl(0, "MailRead", { default = true, link = "Comment" })

    -- tag changes go to the maildir flags, so mbsync carries them to Gmail
    local tag = require("notmuch.tag")
    for _, name in ipairs({
        "thread_add_tag", "thread_rm_tag", "thread_toggle_tag", "delete_threads",
        "msg_add_tag", "msg_rm_tag", "msg_toggle_tag",
    }) do
        local fn = tag[name]
        tag[name] = function(...)
            local res = fn(...)
            changed()
            return res
        end
    end

    -- opening a thread from a search marks it read, and q goes back to the
    -- search (the plugin's q wipes the buffer, closing the mail tab with it)
    local show_thread = nm.show_thread
    nm.show_thread = function(s)
        local from = vim.api.nvim_get_current_buf()
        if s == nil and vim.bo.filetype == "notmuch-threads" then
            local record = require("notmuch.search").get_record(0)
            if record and vim.tbl_contains(record.tags or {}, "unread") then
                tag.thread_rm_tag("unread")
            end
        end
        local res = show_thread(s)
        local buf = vim.api.nvim_get_current_buf()
        if buf ~= from then
            vim.keymap.set("n", "q", function()
                if vim.api.nvim_buf_is_valid(from) then
                    vim.api.nvim_win_set_buf(0, from)
                end
                vim.api.nvim_buf_delete(buf, { force = true })
            end, { buffer = buf, desc = "Back to the thread list" })
        end
        return res
    end

    loaded = true
    return true
end

-- :Mail goes to the mail tab, opening the inbox in a new one the first time
vim.api.nvim_create_user_command("Mail", function()
    if not load() then
        return
    end
    for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
        if vim.t[tab].mail then
            vim.api.nvim_set_current_tabpage(tab)
            return
        end
    end
    -- reuse the empty tab nvim starts with
    local empty = #vim.api.nvim_tabpage_list_wins(0) == 1
        and vim.api.nvim_buf_get_name(0) == ""
        and not vim.bo.modified
        and vim.api.nvim_buf_line_count(0) == 1
        and vim.api.nvim_buf_get_lines(0, 0, 1, false)[1] == ""
    if not empty then
        vim.cmd("tabnew")
    end
    vim.t.mail = true
    vim.cmd("Inbox")
end, { desc = "Open the mail inbox" })

local function narrow(buf, extra)
    local query = vim.b[buf].notmuch_search_query or ""
    if query:find(" or ") then
        query = "(" .. query .. ")"
    end
    return query ~= "" and query .. " and " .. extra or extra
end

-- keys in a thread list, the same as in Emacs notmuch: s new search, l narrows
-- the current one, t narrows it to a tag, and q goes back to the list or
-- dashboard it came from instead of closing the tab. u (recent unread mail) is
-- ours, in Emacs that is j u
vim.api.nvim_create_autocmd("FileType", {
    desc = "Narrow a notmuch search",
    group = vim.api.nvim_create_augroup("notmuch-narrow", { clear = true }),
    pattern = "notmuch-threads",
    callback = function(event)
        local from = vim.fn.bufnr("#")
        vim.schedule(function()
            if not vim.api.nvim_buf_is_valid(event.buf) then
                return
            end
            vim.keymap.set("n", "q", function()
                local back = vim.api.nvim_buf_is_valid(from)
                    and vim.tbl_contains({ "notmuch-threads", "notmuch-hello" }, vim.bo[from].filetype)
                if not back then
                    return vim.cmd("bwipeout")
                end
                vim.api.nvim_win_set_buf(0, from)
                vim.api.nvim_buf_delete(event.buf, { force = true })
            end, { buffer = event.buf, desc = "Back to the previous list" })
        end)
        vim.keymap.set("n", "s", ":NmSearch ", { buffer = event.buf, desc = "New search" })
        vim.keymap.set("n", "l", function()
            return ":NmSearch " .. narrow(event.buf, "")
        end, { buffer = event.buf, expr = true, desc = "Narrow the search" })
        vim.keymap.set("n", "t", function()
            return ":NmSearch " .. narrow(event.buf, "tag:")
        end, { buffer = event.buf, expr = true, desc = "Narrow the search to a tag" })
        vim.keymap.set("n", "u", function()
            vim.cmd("NmSearch " .. narrow(event.buf, recent_unread))
        end, { buffer = event.buf, desc = "Show only recent unread mail" })
    end,
})
