-- The git letters of the file panel (neo-tree, Space e) follow the
-- repository.
--
-- neo-tree runs `git status` when a folder shown open in the panel changes
-- and when its watch of the git folder fires. Two holes, each until a
-- restart:
--
--   - a file changed in a closed folder fires nothing: the open folders are
--     watched one by one, not the tree under them, and the agent works all
--     over the project;
--   - the watch of the git folder counts its users, and following the
--     current file takes one away without giving it back: after a few
--     buffer switches with the panel open it stops, and git add, commit or
--     reset outside the editor are no longer seen.
--
-- Here the project folder is watched as a whole (one FSEvents stream on
-- macOS; inotify on Linux sees only its top level) and the git folder of
-- the work tree by itself (its index and HEAD; for a linked worktree it is
-- in the main repository's .git/worktrees). When the changes settle, and
-- at least once a second while they go on, neo-tree is asked for
-- `git status`, if the panel is open in the tab. Git's objects, logs and
-- locks are no change. A build writing into an ignored folder asks at most
-- once a second, as an open folder of the panel already does, and never
-- before neo-tree has answered the last question: neo-tree's own limit of
-- once a second does not wait for `git status` to end, and in a large
-- repository one takes longer than that.
--
-- The letter of a change already in the index is dim and that of a change
-- in the work tree bright, as gitsigns draws its staged signs: after
-- git add the M of a file dims, and a file changed again after it shows a
-- dim and a bright M. neo-tree draws both in the one group of their kind
-- (M, A, D, R), so they looked alike.
--
--     require("panel_git").setup()
--     neo-tree: filesystem.components.git_status = require("panel_git").git_status

local M = {}

M.opts = {
    -- `git status` is asked for this long after the last change, ms...
    settle_ms = 100,
    -- ...and at least this often while changes go on, ms.
    max_wait_ms = 1000,
    -- A question neo-tree has not answered in this long (git failed) no
    -- longer holds the next one back, ms.
    answer_ms = 10000,
}

local handles = {}
local timer
-- uv.now() of the first change not yet asked about.
local first
-- The folder being watched and the generation of its watch: a git answer
-- for an older folder is dropped.
local root
local generation = 0
-- uv.now() of the question neo-tree has not answered yet, and whether a
-- change came while waiting for it.
local waiting
local missed = false

-- Whether a change of this path in the project folder can change
-- `git status`: any file of the work tree, not what is inside a git folder
-- (its own watch below; a nested repository's is not this status).
function M.worktree_change(name)
    if not name or name == "" then
        return true
    end
    return not (name == ".git" or name:find("^%.git/") or name:find("/%.git/") or name:find("/%.git$"))
end

-- Whether a change of this file of the git folder can: the index (add,
-- commit, reset, checkout, stash) and HEAD (switch). Not the locks and
-- messages written along the way.
local git_files = { index = true, HEAD = true, ["packed-refs"] = true }
function M.git_change(name)
    return name ~= nil and git_files[name] == true
end

local function panel_open()
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "neo-tree" then
            return true
        end
    end
    return false
end

-- Ask neo-tree for `git status` of the watched folder; it redraws the
-- panel when the answer comes. True when asked.
function M.request()
    if not root or not panel_open() then
        return false
    end
    local ok, neo_tree = pcall(require, "neo-tree")
    if not ok then
        return false
    end
    require("neo-tree.git").status_async(root, nil, neo_tree.ensure_config().git_status_async_options)
    return true
end

local function ask()
    first = nil
    if waiting and vim.uv.now() - waiting < M.opts.answer_ms then
        missed = true
        return
    end
    missed = false
    waiting = M.request() and vim.uv.now() or nil
end
local fire = vim.schedule_wrap(ask)

-- neo-tree has a new `git status` (its git_status_changed event): what
-- changed while waiting for it is asked about now.
function M.answered()
    waiting = nil
    if missed then
        ask()
    end
end

-- A change that counts. In the fast callback of the watch: only the timer.
local function changed()
    local now = vim.uv.now()
    first = first or now
    timer:stop()
    timer:start(math.min(M.opts.settle_ms, math.max(0, first + M.opts.max_wait_ms - now)), 0, fire)
end

local function watch(path, recursive, counts)
    local handle = vim.uv.new_fs_event()
    if not handle then
        return
    end
    local ok = handle:start(path, { recursive = recursive }, function(err, name)
        if not err and counts(name) then
            changed()
        end
    end)
    if ok then
        table.insert(handles, handle)
    else
        handle:close()
    end
end

function M.unwatch()
    for _, handle in ipairs(handles) do
        if not handle:is_closing() then
            handle:stop()
            handle:close()
        end
    end
    handles = {}
    root = nil
    generation = generation + 1
    first = nil
    waiting, missed = nil, false
    if timer then
        timer:stop()
    end
end

-- Watch the project folder dir and the git folder of its work tree;
-- nothing outside git. on_ready (for the checks) runs once the watches
-- stand.
function M.watch(dir, on_ready)
    M.unwatch()
    local mine = generation
    -- pcall: a folder that is gone is no error, only nothing to watch.
    pcall(vim.system, { "git", "rev-parse", "--absolute-git-dir" }, { cwd = dir, text = true }, function(result)
        vim.schedule(function()
            if mine ~= generation or result.code ~= 0 then
                return
            end
            root = dir
            watch(dir, true, M.worktree_change)
            watch(vim.trim(result.stdout), false, M.git_change)
            if on_ready then
                on_ready()
            end
        end)
    end)
end

-- The project folder being watched; nil outside git.
function M.watched()
    return root
end

-- The dim twin of a highlight group, <group>Staged: its colour mixed half
-- way to black on a dark background (to white on a light one), as
-- gitsigns makes its staged signs. Made once, again after :colorscheme.
local staged = {}
local function derive(group)
    local hl = vim.api.nvim_get_hl(0, { name = group, link = false })
    local fg = hl.fg
    if fg then
        local target = vim.o.background == "light" and 255 or 0
        local function mix(shift)
            local channel = math.floor(fg / 2 ^ shift) % 256
            return math.floor(channel + (target - channel) * 0.5)
        end
        fg = mix(16) * 65536 + mix(8) * 256 + mix(0)
    end
    vim.api.nvim_set_hl(0, group .. "Staged", { fg = fg, bg = hl.bg, bold = hl.bold, italic = hl.italic })
    staged[group] = group .. "Staged"
end

function M.staged_group(group)
    if not staged[group] then
        derive(group)
    end
    return staged[group]
end

-- neo-tree's git_status component with the letter of the index dimmed. A
-- status is two letters, the index then the work tree ("M." staged, ".M"
-- not, "MM" both), and neo-tree draws the index's first; untracked,
-- ignored and conflicts stay as they are.
function M.git_status(config, node, state)
    local parts = require("neo-tree.sources.common.components").git_status(config, node, state)
    if not parts[1] then
        return parts
    end
    local status = require("neo-tree.git").find_existing_status_code(node.path, state.git_base_by_worktree)
    if type(status) == "table" then
        status = status[1]
    end
    local x, y = (status or ""):sub(1, 1), (status or ""):sub(2, 2)
    local conflict = x == "U" or y == "U" or (x == y and (x == "A" or x == "D"))
    if x ~= "" and x ~= "." and not conflict and parts[1].highlight then
        parts[1].highlight = M.staged_group(parts[1].highlight)
    end
    return parts
end

function M.setup(opts)
    M.opts = vim.tbl_extend("force", M.opts, opts or {})
    timer = timer or vim.uv.new_timer()
    local group = vim.api.nvim_create_augroup("panel_git", { clear = true })
    -- The panel follows the working directory (. in the panel sets it).
    vim.api.nvim_create_autocmd("DirChanged", {
        group = group,
        callback = function()
            local dir = vim.fn.getcwd()
            if dir ~= root then
                M.watch(dir)
            end
        end,
    })
    vim.api.nvim_create_autocmd("VimLeavePre", { group = group, callback = M.unwatch })
    vim.api.nvim_create_autocmd("ColorScheme", {
        group = group,
        callback = function()
            for name in pairs(staged) do
                derive(name)
            end
        end,
    })
    local ok, events = pcall(require, "neo-tree.events")
    if ok then
        local answer = { event = events.GIT_STATUS_CHANGED, id = "panel_git", handler = function()
            M.answered()
        end }
        events.unsubscribe(answer)
        events.subscribe(answer)
    end
    M.watch(vim.fn.getcwd())
end

return M
