local lua_path = assert(os.getenv("NVIM_CONFIG_LUA"), "NVIM_CONFIG_LUA is required")
package.path = lua_path .. "/?.lua;" .. lua_path .. "/?/init.lua;" .. package.path

-- The git letters of the file panel follow the repository (lua/panel_git.lua):
-- which changes count, and when neo-tree is asked for `git status`. Here
-- the asking is counted instead of reaching neo-tree.
local panel_git = require("panel_git")

-- A file anywhere in the work tree counts; what git writes inside its
-- folder is watched apart, and a nested repository's is not this status.
for name, want in pairs({
    ["a.txt"] = true,
    ["deep/inner/d.txt"] = true,
    [".gitignore"] = true,
    [".github/workflows/ci.yml"] = true,
    [".git"] = false,
    [".git/index"] = false,
    [".git/objects/5b/97a8"] = false,
    ["vendor/lib/.git/index"] = false,
    ["vendor/lib/.git"] = false,
}) do
    assert(panel_git.worktree_change(name) == want, string.format("worktree_change(%q) should be %s", name, want))
end
assert(panel_git.worktree_change(nil) == true, "an event without a name may be anything: it counts")
-- In the git folder: the index and HEAD, not the locks and messages.
for name, want in pairs({
    index = true,
    HEAD = true,
    ["packed-refs"] = true,
    ["index.lock"] = false,
    ["HEAD.lock"] = false,
    COMMIT_EDITMSG = false,
    ORIG_HEAD = false,
    FETCH_HEAD = false,
}) do
    assert(panel_git.git_change(name) == want, string.format("git_change(%q) should be %s", name, want))
end

-- The letter of a change in the index is drawn in the dim twin of its
-- group: the colour half way to black on a dark background, to white on a
-- light one, as gitsigns makes its staged signs; again after :colorscheme.
vim.o.background = "dark"
vim.api.nvim_set_hl(0, "PanelGitProbe", { fg = 0xa6e3a1, bold = true })
local dim = panel_git.staged_group("PanelGitProbe")
local got = vim.api.nvim_get_hl(0, { name = dim })
assert(dim == "PanelGitProbeStaged" and got.fg == 0x537150 and got.bold,
    string.format("dark background: want PanelGitProbeStaged #537150 bold, got %s #%06x", dim, got.fg or 0))
panel_git.setup({})
vim.o.background = "light"
vim.api.nvim_set_hl(0, "PanelGitProbe", { fg = 0x40a02b })
vim.api.nvim_exec_autocmds("ColorScheme", {})
got = vim.api.nvim_get_hl(0, { name = "PanelGitProbeStaged" })
assert(got.fg == 0x9fcf95, string.format("after :colorscheme on a light background: want #9fcf95, got #%06x", got.fg or 0))
vim.o.background = "dark"

-- A repository, and a linked worktree of it (dev -b).
local base = vim.fn.tempname()
local repo, linked = base .. "/repo", base .. "/repo@task"
vim.fn.mkdir(repo .. "/deep/inner", "p")
local function sh(dir, script)
    local result = vim.system({ "sh", "-c", script }, { cwd = dir, text = true }):wait()
    assert(result.code == 0, script .. ": " .. (result.stderr or ""))
end
sh(repo, "git init -q -b main && printf 'a\\n' > a.txt && printf 'd\\n' > deep/inner/d.txt"
    .. " && git add . && git -c user.name=t -c user.email=t@t commit -qm init"
    .. " && git worktree add -q -b task " .. vim.fn.shellescape(linked))

local asked = {}
-- neo-tree answers (git_status_changed) this long after the question, ms;
-- nil: it does not answer.
local answer_after = 50
panel_git.request = function()
    table.insert(asked, vim.uv.now())
    if answer_after then
        vim.defer_fn(panel_git.answered, answer_after)
    end
    return true
end
-- Wait for the asking to settle; how many times neo-tree was asked.
local function quiet(ms)
    vim.wait(ms or 400, function()
        return false
    end)
    local count = #asked
    asked = {}
    return count
end
local function watch(dir)
    local ready = false
    panel_git.watch(dir, function()
        ready = true
    end)
    assert(vim.wait(3000, function()
        return ready
    end, 10), "the watch of " .. dir .. " did not start")
    quiet(300)
end

panel_git.setup({})
watch(repo)
assert(panel_git.watched() == repo, "watching " .. tostring(panel_git.watched()))

-- A file in a folder the panel shows closed: asked once.
sh(repo, "printf 'more\\n' >> deep/inner/d.txt")
local count = quiet()
assert(count == 1, "a change deep in the tree should ask for git status once, asked " .. count)

-- git add outside: only the index changes, and it asks.
sh(repo, "git add deep/inner/d.txt")
count = quiet()
assert(count == 1, "git add outside should ask once, asked " .. count)

-- Twenty files at once (a checkout, a generator): one question.
sh(repo, "for i in $(seq 1 20); do printf 'x\\n' > gen-$i.txt; done")
count = quiet()
assert(count == 1, "twenty files written at once should ask once, asked " .. count)

-- Git writing only its objects (a fetch, git hash-object) changes no status.
sh(repo, "printf 'blob\\n' | git hash-object -w --stdin >/dev/null")
count = quiet()
assert(count == 0, "objects written by git should not ask, asked " .. count)

-- Changes that go on: asked while they go on, at least once a second.
local writer = vim.system({ "sh", "-c", "for i in $(seq 1 40); do printf 'x\\n' >> a.txt; sleep 0.05; done" }, { cwd = repo })
local started = vim.uv.now()
assert(vim.wait(5000, function()
    return #asked > 0
end, 10), "a stream of changes never asked")
local first_ask = asked[1] - started
local still_writing = writer:is_closing() == false
writer:wait()
assert(still_writing and first_ask < 1500, string.format(
    "while changes go on, git status should be asked within max_wait_ms (1000); first after %d ms, writer %s",
    first_ask, still_writing and "still writing" or "already done"))
quiet()

-- No new question before neo-tree has answered the last one: in a large
-- repository `git status` takes longer than neo-tree's own limit of once a
-- second, and the runs would pile up. What changed meanwhile is asked
-- about once, at the answer.
answer_after = nil
sh(repo, "printf '1\\n' >> a.txt")
assert(quiet() == 1, "a change asks")
sh(repo, "printf '2\\n' >> a.txt")
sh(repo, "printf '3\\n' >> deep/inner/d.txt")
count = quiet(1500)
assert(count == 0, "while the last question is not answered, changes should wait; asked " .. count)
answer_after = 50
panel_git.answered()
count = quiet()
assert(count == 1, "the answer should ask once about what changed meanwhile, asked " .. count)
panel_git.answered()
assert(quiet() == 0, "an answer with nothing changed meanwhile asks nothing")
-- A question never answered (git failed) holds the next one back only
-- for answer_ms.
local answer_ms = panel_git.opts.answer_ms
panel_git.opts.answer_ms = 300
answer_after = nil
sh(repo, "printf '4\\n' >> a.txt")
assert(quiet() == 1, "a change asks")
vim.wait(400)
sh(repo, "printf '5\\n' >> a.txt")
count = quiet()
assert(count == 1, "past answer_ms without an answer a change should ask again, asked " .. count)
panel_git.opts.answer_ms = answer_ms
answer_after = 50
panel_git.answered()
quiet()

-- A linked worktree: its index lives in the main repository's
-- .git/worktrees, and git add there still asks.
watch(linked)
sh(linked, "printf 'more\\n' >> a.txt")
count = quiet()
assert(count == 1, "a change in a linked worktree should ask once, asked " .. count)
sh(linked, "git add a.txt")
count = quiet()
assert(count == 1, "git add in a linked worktree should ask once, asked " .. count)

-- Outside git nothing is watched; a change of the working directory moves
-- the watch.
local plain = base .. "/plain"
vim.fn.mkdir(plain, "p")
vim.cmd.cd(plain)
quiet(500)
assert(panel_git.watched() == nil, "outside git nothing is watched: " .. tostring(panel_git.watched()))
sh(plain, "printf 'x\\n' > f.txt")
assert(quiet() == 0, "a change outside git should not ask")
vim.cmd.cd(repo)
assert(vim.wait(3000, function()
    return panel_git.watched() == vim.fn.getcwd()
end, 10), ":cd into the repository watches it: " .. tostring(panel_git.watched()))

panel_git.unwatch()
vim.fn.delete(base, "rf")
print("PANEL_GIT_OK")
