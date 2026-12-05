local lua_path = assert(os.getenv("NVIM_CONFIG_LUA"), "NVIM_CONFIG_LUA is required")
package.path = lua_path .. "/?.lua;" .. lua_path .. "/?/init.lua;" .. package.path

-- Files changed on disk under their buffers (lua/external_changes.lua).
local external = require("external_changes")

-- What changed, in the lines of the new text.
local hunks, stats = external.hunks({ "one", "two", "three", "four" }, { "one", "TWO", "three", "four", "five", "six" })
assert(vim.deep_equal(hunks, { { first = 2, count = 1, kind = "change" }, { first = 5, count = 2, kind = "add" } }), vim.inspect(hunks))
assert(vim.deep_equal(stats, { added = 2, changed = 1, removed = 0 }) and external.summary(stats) == "+2 ~1", vim.inspect(stats))
hunks, stats = external.hunks({ "a", "b", "c" }, { "a", "c" })
assert(#hunks == 0 and external.summary(stats) == "-1", "a removed line has no place in the new text, it is only counted")
hunks, stats = external.hunks({ "a", "b", "c" }, { "a", "B1", "B2", "B3" })
assert(vim.deep_equal(hunks, { { first = 2, count = 3, kind = "change" } }) and external.summary(stats) == "+1 ~2",
    "two lines replaced by three: " .. vim.inspect(stats))
hunks, stats = external.hunks({ "a" }, { "a" })
assert(#hunks == 0 and external.summary(stats) == "", "the same text: nothing")

-- The notices, as they would be shown.
local notices = {}
local echo = vim.api.nvim_echo
vim.api.nvim_echo = function(chunks, history, opts)
    if type(opts) == "table" and type(opts.id) == "string" and opts.id:find("^external_changes%.") then
        table.insert(notices, { text = chunks[1][1], group = chunks[1][2], id = opts.id, history = history })
        return 0
    end
    return echo(chunks, history, opts)
end
local function last_notice()
    vim.wait(200, function()
        return false
    end)
    return notices[#notices]
end

-- The checks by hand first, without the timer and the watch of the folders
-- (it has its part at the end); the options carry over to the next setup.
external.setup({ interval_ms = 0, settle_ms = 0, flash_ms = 150 })
assert(#external.watched() == 0, "settle_ms = 0: no folder is watched")
assert(vim.o.autoread == false, "the reload is decided by the module, not by 'autoread'")
local namespace = vim.api.nvim_get_namespaces().external_changes
assert(namespace, "the namespace of the highlight")

local path = vim.fn.tempname() .. ".txt"
local clock = 0
-- Write the file and move its time forward: two writes within one second
-- must still look like a change.
local function write(lines)
    vim.fn.writefile(lines, path)
    clock = clock + 5
    local stat = assert(vim.uv.fs_stat(path))
    assert(vim.uv.fs_utime(path, stat.atime.sec, stat.mtime.sec + clock))
end
local function marks(buf)
    local found = {}
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, namespace, 0, -1, { details = true })) do
        table.insert(found, { mark[2] + 1, mark[4].line_hl_group })
    end
    return found
end

vim.fn.writefile({ "one", "two", "three", "four" }, path)
vim.cmd.edit(path)
local buf = vim.api.nvim_get_current_buf()
-- The name as the module shows it: the buffer resolves /var to /private/var.
local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":~:.")

-- A buffer without unsaved changes follows the file: reloaded, the changed
-- lines highlighted for a while, one notice with the counts.
write({ "one", "TWO", "three", "four", "five", "six" })
external.check()
assert(vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "one", "TWO", "three", "four", "five", "six" }), "reloaded")
assert(vim.bo[buf].modified == false and not vim.b[buf].disk_conflict, "still unmodified, no conflict")
assert(vim.deep_equal(marks(buf), { { 2, "ExternalChangeText" }, { 5, "ExternalChangeAdd" }, { 6, "ExternalChangeAdd" } }),
    vim.inspect(marks(buf)))
local notice = last_notice()
assert(#notices == 1 and notice.text == name .. " changed on disk: +2 ~1", vim.inspect(notices))
assert(notice.id == "external_changes." .. buf and notice.history == true, "one notice per buffer, kept in :messages")
assert(vim.wait(1000, function()
    return #marks(buf) == 0
end), "the highlight goes away by itself")
assert(vim.fn.hlexists("ExternalChangeAdd") == 1 and vim.fn.hlexists("ExternalChangeText") == 1, "highlight groups")

-- The same file again: the same notice id, so it replaces the previous one.
write({ "one", "TWO", "four", "five", "six" })
external.check()
notice = last_notice()
assert(#notices == 2 and notice.text == name .. " changed on disk: -1" and notice.id == notices[1].id, vim.inspect(notices))

-- Nothing changed: nothing is said.
external.check()
last_notice()
assert(#notices == 2, "no notice without a change")

-- Unsaved changes are never overwritten and never asked about: the buffer
-- stays, a warning and a mark for the status line.
vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "ONE (mine)" })
write({ "theirs" })
external.check()
assert(vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, 2, false), { "ONE (mine)", "TWO" }), "the unsaved buffer is kept")
assert(vim.bo[buf].modified and vim.b[buf].disk_conflict == true, "marked as a conflict")
notice = last_notice()
assert(#notices == 3 and notice.group == "WarningMsg" and notice.text:find(name .. " changed on disk and has unsaved changes", 1, true),
    vim.inspect(notice))
assert(#marks(buf) == 0, "nothing is highlighted in a buffer that was not reloaded")
external.check()
external.check()
last_notice()
assert(#notices == 3, "the conflict is said once, not at every check: " .. #notices)

-- Reading the file again settles it.
vim.cmd("silent edit!")
assert(vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "theirs" }) and vim.b[buf].disk_conflict == nil,
    ":e! takes the file and clears the mark")

-- So does writing the buffer over the file.
vim.api.nvim_buf_set_lines(buf, 0, 1, false, { "mine again" })
write({ "theirs again" })
external.check()
assert(vim.b[buf].disk_conflict == true, "a conflict again")
vim.cmd("silent write!")
assert(vim.b[buf].disk_conflict == nil and vim.fn.readfile(path)[1] == "mine again", ":w! keeps the buffer and clears the mark")

-- A deleted file: the buffer stays, one warning however often it is checked.
os.remove(path)
last_notice()
local before = #notices
external.check()
external.check()
external.check()
notice = last_notice()
assert(notice.group == "WarningMsg" and notice.text == name .. " was deleted on disk; the buffer is kept", vim.inspect(notice))
assert(#notices == before + 1, "said once: " .. vim.inspect(vim.list_slice(notices, before + 1)))
assert(vim.api.nvim_buf_is_loaded(buf) and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "mine again", "the text is kept")
-- The file comes back with another text: read again; deleted once more:
-- said once more.
write({ "back again" })
external.check()
notice = last_notice()
assert(vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "back again" and notice.text == name .. " changed on disk: ~1",
    "a file that reappears is read: " .. vim.inspect(notice))
os.remove(path)
before = #notices
external.check()
external.check()
last_notice()
assert(#notices == before + 1 and notices[#notices].text:find("was deleted on disk", 1, true), "deleted again, said again once")

-- A long file is reloaded without the comparison.
external.setup({ interval_ms = 0, max_lines = 3 })
vim.fn.writefile({ "1", "2", "3", "4", "5" }, path)
vim.cmd("silent edit!")
before = #notices
write({ "1", "2", "3", "4", "five" })
external.check()
last_notice()
assert(vim.api.nvim_buf_get_lines(buf, 4, 5, false)[1] == "five" and #notices == before and #marks(buf) == 0,
    "over max_lines: reloaded, no notice, no highlight")

-- Many files at once (a git checkout): one line for all of them, each
-- buffer still reloaded and highlighted; a warning is never folded in.
external.setup({ interval_ms = 0, flash_ms = 150, max_lines = 20000 })
local paths, buffers = {}, {}
for index = 1, 5 do
    paths[index] = vim.fn.tempname() .. "-" .. index .. ".txt"
    vim.fn.writefile({ "old " .. index }, paths[index])
    vim.cmd.edit(paths[index])
    buffers[index] = vim.api.nvim_get_current_buf()
end
vim.api.nvim_buf_set_lines(buffers[5], 0, 1, false, { "unsaved" })
before = #notices
for index = 1, 5 do
    vim.fn.writefile({ "new " .. index }, paths[index])
    local stat = assert(vim.uv.fs_stat(paths[index]))
    assert(vim.uv.fs_utime(paths[index], stat.atime.sec, stat.mtime.sec + 100))
end
external.check()
for index = 1, 4 do
    -- Four of them are in no window: a plain :checktime would skip those.
    assert(vim.api.nvim_buf_get_lines(buffers[index], 0, 1, false)[1] == "new " .. index, "every buffer is reloaded")
    assert(#marks(buffers[index]) == 1, "and its change highlighted")
end
last_notice()
assert(vim.api.nvim_buf_get_lines(buffers[5], 0, 1, false)[1] == "unsaved" and vim.b[buffers[5]].disk_conflict, "the unsaved one is kept")
assert(#notices == before + 2, "one warning and one line for the rest: " .. vim.inspect(vim.list_slice(notices, before + 1)))
local folded, warned = false, false
for _, shown in ipairs(vim.list_slice(notices, before + 1)) do
    folded = folded or shown.text == "4 files changed on disk"
    warned = warned or (shown.group == "WarningMsg" and shown.text:find("has unsaved changes", 1, true) ~= nil)
end
assert(folded and warned, vim.inspect(vim.list_slice(notices, before + 1)))
-- Up to max_notices files keep a notice each.
before = #notices
for index = 1, 3 do
    vim.fn.writefile({ "newer " .. index }, paths[index])
    local stat = assert(vim.uv.fs_stat(paths[index]))
    assert(vim.uv.fs_utime(paths[index], stat.atime.sec, stat.mtime.sec + 200))
end
external.check()
last_notice()
assert(#notices == before + 3 and notices[#notices].text:find("changed on disk: ~1", 1, true), "three files, three notices")
vim.cmd("silent! bwipeout! " .. table.concat(buffers, " "))
for _, file in ipairs(paths) do
    os.remove(file)
end
vim.cmd.buffer(buf)

-- The periodic check: a timer runs it without anyone asking.
external.setup({ interval_ms = 50, flash_ms = 150, max_lines = 20000 })
write({ "by the timer" })
assert(vim.wait(2000, function()
    return vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "by the timer"
end, 20), "the timer notices the change")
external.setup({ interval_ms = 0 })
os.remove(path)

-- The watch of the folders. The periodic check is off, so whatever reads
-- a buffer again here is the watch.
external.setup({ interval_ms = 0, settle_ms = 75, flash_ms = 150, max_lines = 20000 })
local folder = vim.fn.tempname()
vim.fn.mkdir(folder, "p")
-- Another program writes, as the agent or git would.
local function sh(script)
    local result = vim.system({ "sh", "-c", script }, { cwd = folder, text = true }):wait()
    assert(result.code == 0, script .. ": " .. (result.stderr or ""))
end
local function text_of(buffer)
    return vim.api.nvim_buf_get_lines(buffer, 0, -1, false)
end
-- Wait for the buffer to show the file; how long it took, ms.
local function reached(buffer, want, what)
    local started = vim.uv.hrtime()
    local ok = vim.wait(2000, function()
        return vim.deep_equal(text_of(buffer), want)
    end, 5)
    assert(ok, string.format("%s: the buffer was not read again by the watch in 2 s; want %s, have %s; watched: %s",
        what, vim.inspect(want), vim.inspect(text_of(buffer)), vim.inspect(external.watched())))
    return (vim.uv.hrtime() - started) / 1e6
end
local function folder_of(buffer)
    return vim.fs.dirname(vim.api.nvim_buf_get_name(buffer))
end
local function watching(dir)
    return vim.tbl_contains(external.watched(), dir)
end
-- Lets the scheduled work of the autocommands run.
local function settle_down()
    vim.wait(150, function()
        return false
    end)
end

vim.fn.writefile({ "first" }, folder .. "/watched.txt")
vim.cmd.edit(folder .. "/watched.txt")
local watched_buf = vim.api.nvim_get_current_buf()
settle_down()
assert(watching(folder_of(watched_buf)), "the folder of a loaded file is watched: " .. vim.inspect(external.watched()))

-- Written by another program: read again in a fraction of a second.
sh("printf 'second\\n' > watched.txt")
local took = reached(watched_buf, { "second" }, "a write")
assert(took < 1000, string.format("a write reached the buffer in %.0f ms; the watch should take about 0.1 s", took))

-- Deleted and made again at once (git checkout), or a new file renamed
-- over it (an atomic write): a change, never "deleted on disk".
local seen = #notices
sh("rm watched.txt && printf 'third\\n' > watched.txt")
reached(watched_buf, { "third" }, "deleted and made again")
sh("printf 'fourth\\n' > .watched.txt.tmp && mv .watched.txt.tmp watched.txt")
reached(watched_buf, { "fourth" }, "renamed over")
last_notice()
for _, shown in ipairs(vim.list_slice(notices, seen + 1)) do
    assert(not shown.text:find("deleted", 1, true), "a file replaced at once is not a deleted one: " .. shown.text)
end

-- A file beside that is no buffer's checks nothing; the buffer's own file
-- checks only its buffer.
local checks = {}
local real_check = external.check
external.check = function(bufs)
    table.insert(checks, bufs or "all")
    return real_check(bufs)
end
sh("printf 'log\\n' >> beside.log")
settle_down()
assert(#checks == 0, "a write to a file of no buffer checked " .. vim.inspect(checks))
sh("printf 'fifth\\n' > watched.txt")
reached(watched_buf, { "fifth" }, "a write after one beside")
assert(#checks == 1 and vim.deep_equal(checks[1], { watched_buf }), "one check of that buffer: " .. vim.inspect(checks))

-- Five files of the folder written at once (a git checkout): one check for
-- all of them, so one notice, as with the periodic check.
local many = {}
for index = 1, 5 do
    vim.fn.writefile({ "old " .. index }, folder .. "/many-" .. index .. ".txt")
    vim.cmd.edit(folder .. "/many-" .. index .. ".txt")
    many[index] = vim.api.nvim_get_current_buf()
end
settle_down()
checks = {}
seen = #notices
sh("for i in 1 2 3 4 5; do printf 'new %s\\n' $i > many-$i.txt; done")
for index = 1, 5 do
    reached(many[index], { "new " .. index }, "file " .. index .. " of five")
end
last_notice()
external.check = real_check
assert(#checks == 1 and #checks[1] == 5, "the five buffers in one check: " .. vim.inspect(checks))
assert(#notices == seen + 1 and notices[#notices].text == "5 files changed on disk",
    "one notice for the five: " .. vim.inspect(vim.list_slice(notices, seen + 1)))

-- The watched folders follow the loaded files: none left, no watch.
local first_folder = folder_of(watched_buf)
vim.cmd("silent! bwipeout! " .. table.concat(many, " ") .. " " .. watched_buf)
settle_down()
assert(not watching(first_folder), "a folder without loaded files is not watched: " .. vim.inspect(external.watched()))

-- A new file in a folder that is not there yet: watched once :w ++p makes
-- the folder.
vim.cmd.edit(folder .. "/later/new.txt")
local later_buf = vim.api.nvim_get_current_buf()
settle_down()
assert(#vim.tbl_filter(function(dir)
    return dir:find("/later$") ~= nil
end, external.watched()) == 0, "no folder, no watch yet: " .. vim.inspect(external.watched()))
vim.api.nvim_buf_set_lines(later_buf, 0, -1, false, { "mine" })
vim.cmd("silent write ++p")
settle_down()
local later = folder_of(later_buf)
assert(watching(later), "the folder made by :w ++p is watched: " .. vim.inspect(external.watched()))
sh("printf 'theirs\\n' > later/new.txt")
reached(later_buf, { "theirs" }, "a file in the folder made later")

-- A folder removed and made again is watched anew: inotify would keep
-- watching the removed one. The periodic pass sees it; here by hand.
sh("rm -rf later")
external.watch()
assert(not watching(later), "a removed folder is not watched: " .. vim.inspect(external.watched()))
sh("mkdir later && printf 'back\\n' > later/new.txt")
external.watch()
assert(watching(later), "made again: watched again: " .. vim.inspect(external.watched()))
sh("printf 'back again\\n' > later/new.txt")
reached(later_buf, { "back again" }, "a file in the folder made again")

-- The periodic pass starts the watch of a folder that appeared by itself.
external.setup({ interval_ms = 50 })
sh("rm -rf later")
external.watch()
assert(not watching(later), "removed again: " .. vim.inspect(external.watched()))
sh("mkdir later && printf 'by itself\\n' > later/new.txt")
assert(vim.wait(2000, function()
    return watching(later)
end, 20), "the periodic pass watches the folder again: " .. vim.inspect(external.watched()))

external.setup({ interval_ms = 0, settle_ms = 0 })
assert(#external.watched() == 0, "settle_ms = 0 again: every watch is closed")
vim.cmd("silent! bwipeout! " .. later_buf)
vim.fn.delete(folder, "rf")
print("EXTERNAL_CHANGES_OK")
