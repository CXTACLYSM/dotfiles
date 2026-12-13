-- The whole init.lua after startup: gopls settings, commands, mappings,
-- diagnostics, Tree-sitter parsers, portable symbol icons, full-screen
-- pickers and graph views, and the change tree defaults.
local cfg = vim.lsp.config.gopls
assert(cfg.cmd_env.GOTOOLCHAIN == nil, "gopls must inherit the shell GOTOOLCHAIN policy")
assert(cfg.cmd_env.GOPROXY == nil, "gopls must inherit the shell GOPROXY")
assert(vim.deep_equal(cfg.cmd, { "gopls" }), "fixtures run an in-process gopls")
local gopls = cfg.settings.gopls
assert(gopls.symbolScope == "workspace", "symbolScope")
assert(vim.tbl_contains(gopls.directoryFilters, "-**/vendor"), "directoryFilters")
assert(gopls.analyses.nilness == true, "nilness analysis")
assert(gopls.hints.parameterNames == true, "inlay hints configured")
assert(gopls.semanticTokens == true, "semantic tokens")

for _, name in ipairs({
    "GoBuild", "GoTest", "GoReturns", "GoCallers", "GoCallees",
    "GoDebugTest", "GoDebug", "DapContinue", "DapToggleBreakpoint", "Gitsigns",
    "ChangeTree", "ChangeTreeAuto", "ChangeTreeCancel",
    "ChangeTreeText", "ChangeTreeLedger", "ChangeTreeTrace", "ChangeTreeIndex",
    "Neotree", "FormatOnSave", "GoImpl", "BufferLineCycleNext", "MdRender",
}) do
    assert(vim.fn.exists(":" .. name) == 2, "missing command :" .. name)
end

local function has_map(mode, lhs)
    return next(vim.fn.maparg(lhs, mode, false, true)) ~= nil
end

for _, lhs in ipairs({
    "<leader>tb", "<leader>tc", "<leader>tn", "<leader>ti", "<leader>to",
    "<leader>tt", "<leader>tr", "<leader>ts", "<leader>th",
    "<leader>q", "<leader>sd", "<leader>sq", "<leader>ih", "]q", "[q",
    "]f", "[f", "]a", "[a", "]s", "[s",
    "]m", "[m", "]e", "[e", "]R", "[R", "]g", "[g", "]G", "[G", "]l", "[l",
    "]w", "[w", "]k", "[k", "]i", "[i", "]v", "[v", "]T", "[T",
    "<M-j>", "<M-k>", "<M-h>", "<M-l>", "[S", "]S",
    "gre", "grc", "gro", "<leader>ct", "<leader>cT",
    "gp", "gP", "gI", "<leader>ga", "<leader>*", "<leader>.", "<leader>,",
    "<leader>st", "]t", "[t", "<leader>sQ",
    "<leader>f", "<leader>F", "<leader>/", "<leader>sS", "grp", "grq", "<leader>p", "<leader>P", "<M-1>",
    "<leader>e", "<leader>?", "<leader>j", "<leader>cp", "<leader>ce", "grP",
    "]b", "[b", "<leader>x", "<leader>X", "]u", "[u", "]r", "[r",
}) do
    assert(has_map("n", lhs), "missing normal mapping " .. lhs)
end
assert(vim.fn.maparg("]u", "n", false, true).callback == vim.fn.maparg("]r", "n", false, true).callback,
    "]r is ]u under its old name")

for _, lhs in ipairs({ "af", "if", "aa", "ia", "ac", "ic", "ab", "ib" }) do
    assert(has_map("x", lhs) and has_map("o", lhs), "missing text object " .. lhs)
end

assert(vim.fn.maparg("<leader>cr", "n") == "", "<leader>cr stays free")
assert((vim.fn.maparg("grr", "n", false, true).desc or ""):find("implementations", 1, true), "grr merges implementations")
assert(has_map("i", "(") and has_map("i", "<BS>"), "insert-mode pairs")
assert(has_map("x", "<leader>*"), "grep selection")
assert(#vim.api.nvim_get_autocmds({ group = "breadcrumbs" }) > 0, "breadcrumbs attach to windows")

-- Jumps between the Go keywords land on the statements (after/queries/go/moves.scm).
do
    local file = vim.fn.tempname() .. ".go"
    vim.fn.writefile({
        "package main",                                       -- 1
        "",
        "const limit = 3",                                    -- 3
        "",
        "type Store interface{ Get(id int) (string, error) }", -- 5
        "",
        "type Repo struct{ s Store }",                        -- 7
        "",
        "func (r *Repo) Get(id int) (string, error) {",       -- 9
        "\tdefer func() {}()",                                -- 10
        "\tgo func() {}()",                                   -- 11
        "\tfor i := 0; i < limit; i++ {",                     -- 12
        "\t\tswitch i {",                                     -- 13
        "\t\tcase 1:",                                        -- 14
        "\t\t\treturn \"\", nil",                             -- 15
        "\t\t}",
        "\t}",
        "\tv, err := r.s.Get(id)",                            -- 18
        "\tif err != nil {",                                  -- 19
        "\t\treturn \"\", err",                                -- 20
        "\t}",
        "\treturn v, nil",                                    -- 22
        "}",
        "",
        "func TestRepo(t *testing.T) {}",                     -- 25
    }, file)
    vim.cmd.edit(file)
    local function lines_of(key)
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
        local reached = {}
        for _ = 1, 5 do
            local before = vim.fn.line(".")
            vim.cmd("normal " .. key)
            if vim.fn.line(".") == before then
                break
            end
            table.insert(reached, vim.fn.line("."))
        end
        return table.concat(reached, ",")
    end
    for key, expected in pairs({
        ["]s"] = "5,7", ["]i"] = "5", ["]v"] = "12,18", ["]m"] = "9", ["]f"] = "9,10,11,25",
        ["]G"] = "10", ["]g"] = "11", ["]l"] = "12", ["]w"] = "13", ["]k"] = "14",
        ["]R"] = "15,20,22", ["]e"] = "19", ["]T"] = "25",
    }) do
        assert(lines_of(key) == expected, key .. " reaches " .. lines_of(key) .. ", not " .. expected)
    end
    vim.api.nvim_win_set_cursor(0, { 23, 0 })
    vim.cmd("normal [e")
    assert(vim.fn.line(".") == 19, "[e goes back to the error check")
    vim.cmd("normal 2[R")
    assert(vim.fn.line(".") == 15, "a count: 2[R")

    -- Over the tree: siblings are the statements of the block, the parent
    -- the block then the method, the child the first statement.
    local function at(line, col)
        vim.api.nvim_win_set_cursor(0, { line, col or 0 })
    end
    local function pos()
        local cursor = vim.api.nvim_win_get_cursor(0)
        return cursor[1] .. ":" .. cursor[2]
    end
    -- <M-j> is one key code, not Esc then j.
    local function alt(letter, count)
        vim.cmd("normal " .. (count or "") .. vim.api.nvim_replace_termcodes("<M-" .. letter .. ">", true, false, true))
    end
    at(18, 4)
    alt("j")
    assert(pos() == "19:1", "Alt-j: the next statement, not the next word: " .. pos())
    alt("j")
    assert(pos() == "22:1", "Alt-j: over the if to the return: " .. pos())
    alt("k", 2)
    assert(pos() == "18:1", "2 Alt-k back: " .. pos())
    at(19, 12)
    alt("h")
    assert(pos() == "19:11", "Alt-h from inside nil: nil: " .. pos())
    alt("h")
    assert(pos() == "19:4", "Alt-h: the condition: " .. pos())
    alt("h")
    assert(pos() == "19:1", "Alt-h: the if: " .. pos())
    alt("h")
    assert(pos() == "9:43", "Alt-h: the block of the method: " .. pos())
    alt("h")
    assert(pos() == "9:0", "Alt-h: the method: " .. pos())
    at(19, 12)
    alt("h", 5)
    assert(pos() == "9:0", "5 Alt-h: the same in one go: " .. pos())
    alt("l")
    assert(pos() == "9:5", "Alt-l: into the receiver: " .. pos())
    at(9, 43)
    alt("l")
    assert(pos() == "10:1", "Alt-l from the block: the first statement: " .. pos())
    at(20, 10)
    vim.cmd("normal [S")
    assert(pos() == "9:0", "[S: the start of the method around: " .. pos())
    at(20, 10)
    vim.cmd("normal ]S")
    assert(pos() == "23:0", "]S: its end: " .. pos())
    at(14, 2)
    alt("j")
    assert(pos() == "14:2", "Alt-j on the only case stays: " .. pos())
    alt("l")
    assert(pos() == "14:7", "Alt-l into the case: its value: " .. pos())
    at(10, 1)
    alt("l")
    assert(pos() == "10:7", "Alt-l from the first statement goes into it, not over the list: " .. pos())

    vim.cmd("bwipeout!")
    vim.fn.delete(file)
end

-- ]v lands on the name of each variable where it is declared: var of the
-- file and of a function, :=, range, type switch, select case; not a
-- const, a parameter, `_` or an assignment with =.
do
    local file = vim.fn.tempname() .. ".go"
    vim.fn.writefile({
        "package main",                     -- 1
        "",
        "const limit = 3",                  -- 3
        "",
        "var (",                            -- 5
        "\ttotal, _ = 1, 2",                -- 6
        ")",
        "",
        "func run(ch chan int, x any) {",   -- 9
        "\tcount := 0",                     -- 10
        "\tvar seen bool",                  -- 11
        "\tfor _, item := range []int{} {", -- 12
        "\t\tcount = item",
        "\t}",
        "\tfor count = range ch {",
        "\t}",
        "\tswitch v := x.(type) {",         -- 17
        "\tcase int:",
        "\t\t_ = v",
        "\t}",
        "\tselect {",
        "\tcase got, ok := <-ch:",          -- 22
        "\t\t_, _ = got, ok",
        "\tcase count = <-ch:",
        "\t}",
        "\t_ = seen",
        "}",
    }, file)
    vim.cmd.edit(file)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    local stops = {}
    for _ = 1, 12 do
        local before = vim.api.nvim_win_get_cursor(0)
        vim.cmd("normal ]v")
        local after = vim.api.nvim_win_get_cursor(0)
        if vim.deep_equal(before, after) then
            break
        end
        table.insert(stops, vim.fn.expand("<cword>") .. "@" .. after[1])
    end
    local reached = table.concat(stops, " ")
    assert(reached == "total@6 count@10 seen@11 item@12 v@17 got@22 ok@22", "]v stops: " .. reached)
    vim.cmd("normal [v")
    assert(vim.fn.expand("<cword>") == "got", "[v goes back")
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    vim.cmd("normal 3]v")
    assert(vim.fn.expand("<cword>") == "seen", "a count: 3]v")
    vim.cmd("bwipeout!")
    vim.fn.delete(file)
end

-- In a .proto, by its syntax tree: ]p rpc, ]M message, ]s message or enum.
do
    local file = vim.fn.tempname() .. ".proto"
    vim.fn.writefile({
        "syntax = \"proto3\";",
        "",
        "enum Status {",
        "  OK = 0;",
        "}",
        "",
        "message Order {",
        "  int64 id = 1;",
        "}",
        "",
        "message Empty {}",
        "",
        "service Orders {",
        "  rpc Get(Order) returns (Order);",
        "  rpc List(Empty) returns (Order);",
        "}",
    }, file)
    vim.cmd.edit(file)
    assert(vim.bo.filetype == "proto", "proto filetype: " .. vim.bo.filetype)
    assert(vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()], "Tree-sitter runs in .proto")
    local function lines_of(key)
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
        local reached = {}
        for _ = 1, 5 do
            local before = vim.fn.line(".")
            vim.cmd("normal " .. key)
            if vim.fn.line(".") == before then
                break
            end
            table.insert(reached, vim.fn.line("."))
        end
        return table.concat(reached, ",")
    end
    assert(lines_of("]p") == "14,15", "]p: the rpcs: " .. lines_of("]p"))
    assert(lines_of("]M") == "7,11", "]M: the messages: " .. lines_of("]M"))
    assert(lines_of("]s") == "3,7,11", "]s: enums and messages: " .. lines_of("]s"))
    vim.api.nvim_win_set_cursor(0, { 16, 0 })
    vim.cmd("normal 2[p")
    assert(vim.fn.line(".") == 14, "2[p back")
    vim.cmd("bwipeout!")
    vim.fn.delete(file)
end

-- The empty start buffer leaves the tabs once no window shows it.
do
    local empty = vim.api.nvim_get_current_buf()
    assert(vim.api.nvim_buf_get_name(empty) == "", "starts in an empty buffer")
    local file = vim.fn.tempname() .. ".txt"
    vim.fn.writefile({ "x" }, file)
    vim.cmd("vsplit " .. vim.fn.fnameescape(file))
    vim.wait(50)
    assert(vim.api.nvim_buf_is_valid(empty) and vim.bo[empty].buflisted, "a shown empty buffer stays")
    vim.cmd.only()
    vim.wait(200, function() return not vim.api.nvim_buf_is_valid(empty) end)
    assert(not vim.api.nvim_buf_is_valid(empty), "[No Name] tab is dropped")
    local listed = vim.tbl_filter(function(b) return vim.bo[b].buflisted end, vim.api.nvim_list_bufs())
    assert(#listed == 1, "one tab: the file")
    vim.fn.delete(file)
end

-- A file written beside the editor (the agent, git) reaches its buffer and
-- the git signs in a fraction of a second: the watch of its folder reads it
-- again (the check once a second is off here, so nothing else could), and
-- gitsigns diffs it against the index. A git add outside clears the signs
-- by gitsigns' own watch of the git folder. The same in a linked worktree
-- (dev -b), whose index lives in the main repository's .git/worktrees.
do
    local external = require("external_changes")
    local opts = vim.deepcopy(external.opts)
    external.setup({ interval_ms = 0 })
    local root = vim.fn.tempname()
    local function run(dir, command)
        local result = vim.system(command, { cwd = dir, text = true }):wait()
        assert(result.code == 0, table.concat(command, " ") .. ": " .. (result.stderr or ""))
    end
    local function git(...)
        run(root, { "git", "-c", "user.name=t", "-c", "user.email=t@t", ... })
    end
    vim.fn.mkdir(root, "p")
    git("init", "-q", "-b", "main")
    vim.fn.writefile({ "one", "two" }, root .. "/a.txt")
    git("add", "a.txt")
    git("commit", "-q", "-m", "init")
    git("worktree", "add", "-q", "-b", "task", root .. "-task")

    local function follow(dir, what)
        vim.cmd.edit(dir .. "/a.txt")
        local buf = vim.api.nvim_get_current_buf()
        local function added()
            local status = vim.b[buf].gitsigns_status_dict
            return status and status.added
        end
        assert(vim.wait(5000, function() return added() ~= nil end, 10), what .. ": gitsigns did not attach")
        local function state()
            return string.format("lines %d, signs of added lines %s, watched folders %s",
                vim.api.nvim_buf_line_count(buf), tostring(added()), vim.inspect(external.watched()))
        end

        local started = vim.uv.hrtime()
        run(dir, { "sh", "-c", "printf 'three\\n' >> a.txt" })
        local ok = vim.wait(3000, function()
            return vim.api.nvim_buf_line_count(buf) == 3 and added() == 1
        end, 5)
        local took = (vim.uv.hrtime() - started) / 1e6
        assert(ok, what .. ": a line appended outside did not reach the buffer and its signs in 3 s: " .. state())
        assert(took < 1000, string.format("%s: the appended line reached the signs in %.0f ms; expected about 0.2 s"
            .. " (the folder watch 75 ms, gitsigns update_debounce 100 ms)", what, took))

        started = vim.uv.hrtime()
        run(dir, { "git", "add", "a.txt" })
        ok = vim.wait(3000, function() return added() == 0 end, 5)
        took = (vim.uv.hrtime() - started) / 1e6
        assert(ok, what .. ": git add outside did not clear the signs in 3 s: " .. state())
        assert(took < 1500, string.format("%s: git add cleared the signs in %.0f ms; expected about 0.3 s"
            .. " (gitsigns waits 200 ms after the git folder changes)", what, took))
        vim.cmd("bwipeout!")
    end
    follow(root, "the main worktree")
    follow(root .. "-task", "a linked worktree")

    external.setup(opts)
    vim.fn.delete(root .. "-task", "rf")
    vim.fn.delete(root, "rf")
end

-- The git letters of the file panel (Space e) follow the repository after
-- buffer switches with the panel open (neo-tree's own watch of .git stops
-- then) and for a file in a closed folder (neo-tree watches only the open
-- ones): lua/panel_git.lua asks neo-tree for git status.
do
    local home = vim.fn.getcwd()
    local root = assert(vim.uv.fs_realpath(vim.fn.fnamemodify(vim.fn.tempname(), ":h"))) .. "/panel-git"
    vim.fn.mkdir(root .. "/sub", "p")
    vim.fn.mkdir(root .. "/deep/inner", "p")
    local function run(command)
        local result = vim.system(command, { cwd = root, text = true }):wait()
        assert(result.code == 0, table.concat(command, " ") .. ": " .. (result.stderr or ""))
    end
    for name, text in pairs({ ["a.txt"] = "a", ["sub/b.txt"] = "b", ["c.txt"] = "c", ["deep/inner/d.txt"] = "d" }) do
        vim.fn.writefile({ text }, root .. "/" .. name)
    end
    run({ "git", "init", "-q", "-b", "main" })
    run({ "git", "add", "." })
    run({ "git", "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "init" })

    vim.cmd.cd(root)
    assert(vim.wait(3000, function() return require("panel_git").watched() == root end, 10),
        "the panel watch follows :cd: " .. tostring(require("panel_git").watched()))
    vim.cmd.edit(root .. "/a.txt")
    local columns = vim.o.columns
    local function check_panel_width(expected)
        local width
        assert(vim.wait(2000, function()
            for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
                if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "neo-tree" then
                    width = vim.api.nvim_win_get_width(win)
                    return true
                end
            end
        end, 10), "expected a file panel after Neotree show")
        assert(width == expected, ("panel at %d columns: expected %d, got %d"):format(vim.o.columns, expected, width))
    end
    vim.o.columns = 80
    vim.cmd("Neotree show reveal left")
    local git = require("neo-tree.git")
    -- The status letters neo-tree keeps for a file: ".M" changed, "M." staged.
    local function letters(name)
        local worktree = git.worktrees[root]
        return worktree and worktree.status and (worktree.status[root .. "/" .. name] or "clean") or "no status yet"
    end
    assert(vim.wait(5000, function() return letters("a.txt") ~= "no status yet" end, 10), "neo-tree ran no git status")
    check_panel_width(24)
    -- Buffer switches with the panel open: the panel follows the file.
    for index = 1, 6 do
        vim.cmd.edit(root .. (index % 2 == 0 and "/a.txt" or "/sub/b.txt"))
        vim.wait(300)
    end
    run({ "sh", "-c", "printf 'x\\n' >> c.txt" })
    assert(vim.wait(3000, function() return letters("c.txt") == ".M" end, 10), "c.txt changed: " .. letters("c.txt"))
    vim.wait(1200) -- past neo-tree's own once-a-second limit

    run({ "git", "add", "c.txt" })
    assert(vim.wait(3000, function() return letters("c.txt") == "M." end, 10),
        "git add outside after buffer switches: the panel still shows c.txt as " .. letters("c.txt")
        .. " after 3 s, expected M. (staged)")
    vim.wait(1200)
    run({ "sh", "-c", "printf 'y\\n' >> deep/inner/d.txt" })
    assert(vim.wait(3000, function() return letters("deep/inner/d.txt") == ".M" end, 10),
        "a file changed in a closed folder: the panel still shows it as " .. letters("deep/inner/d.txt")
        .. " after 3 s, expected .M")

    -- The letters as drawn: a change in the index dim (its group's
    -- ...Staged twin), one in the work tree bright, both for MM.
    local function drawn(name)
        for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
            local buf = vim.api.nvim_win_get_buf(win)
            if vim.bo[buf].filetype == "neo-tree" then
                for row, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
                    if line:find(" " .. name, 1, true) then
                        -- The highlights over a single letter (the name may
                        -- take a git colour too), left to right.
                        local marks = vim.api.nvim_buf_get_extmarks(buf, -1, { row - 1, 0 }, { row - 1, -1 },
                            { details = true })
                        table.sort(marks, function(a, b) return a[3] < b[3] end)
                        local groups = {}
                        for _, mark in ipairs(marks) do
                            local group, last = mark[4].hl_group, mark[4].end_col
                            local text = last and line:sub(mark[3] + 1, last) or ""
                            if type(group) == "string" and group:find("^NeoTreeGit") and text:match("^%S%s?$") then
                                table.insert(groups, group)
                            end
                        end
                        return table.concat(groups, " ")
                    end
                end
            end
        end
        return "no line for " .. name
    end
    assert(vim.wait(2000, function() return drawn("c.txt") == "NeoTreeGitModifiedStaged" end, 20),
        "c.txt staged (M.): the letter should be dim, NeoTreeGitModifiedStaged; drawn: " .. drawn("c.txt"))
    vim.wait(1200)
    run({ "sh", "-c", "printf 'z\\n' >> c.txt" })
    assert(vim.wait(3000, function() return drawn("c.txt") == "NeoTreeGitModifiedStaged NeoTreeGitModified" end, 20),
        "c.txt staged and changed again (MM): a dim and a bright M; status " .. letters("c.txt") .. ", drawn: "
        .. drawn("c.txt"))

    vim.cmd("Neotree close")
    vim.o.columns = 160
    vim.cmd("Neotree show reveal left")
    check_panel_width(36)
    vim.cmd("Neotree close")
    vim.o.columns = columns
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.startswith(vim.api.nvim_buf_get_name(buf), root) then
            vim.api.nvim_buf_delete(buf, { force = true })
        end
    end
    vim.cmd.cd(home)
    vim.fn.delete(root, "rf")
end

local diagnostics = vim.diagnostic.config()
assert(diagnostics.virtual_text == false and diagnostics.virtual_lines == false,
    "no built-in diagnostic text: it cut what did not fit")
assert(type(diagnostics.cursor_diagnostic) == "table" and vim.diagnostic.handlers.cursor_diagnostic,
    "the messages of the cursor line in full (lua/cursor_diagnostic.lua)")
for _, language in ipairs({ "go", "sql", "comment" }) do
    assert(pcall(vim.treesitter.language.add, language), "parser " .. language)
end
local injections = vim.treesitter.query.get("go", "injections")
assert(injections and vim.tbl_contains(injections.captures, "injection.content"), "Go injections")
local found_sql = false
for _, file in ipairs(vim.treesitter.query.get_files("go", "injections")) do
    found_sql = found_sql or file:find("after/queries/go/injections.scm", 1, true) ~= nil
end
assert(found_sql, "SQL injection query for Go strings is on the runtimepath")

assert(type(require("dap").adapters.delve) == "function", "delve adapter")
assert(require("big_file").opts.max_lines == 10000, "big file threshold")

local retrigger = require("completion_retrigger").opts
assert(retrigger.keyword_min_length == 2, "keyword completion from the 2nd character")
assert(retrigger.keyword_debounce_ms == 400, "keyword pause")
assert(retrigger.member_min_length == 0, "the menu opens on the dot itself")

local symbols = require("fzf-lua.config").globals.lsp.symbols
assert(symbols.symbol_style == 1, "icon plus kind name")
assert(symbols.symbol_icons.Function == require("icons").kind["function"]
    and symbols.symbol_icons.Struct == require("icons").kind.struct, "the symbol icons of lua/icons.lua")
for kind, icon in pairs(symbols.symbol_icons) do
    assert(vim.fn.strdisplaywidth(icon) == 1, "one column for " .. kind)
    for _, code in ipairs(vim.fn.str2list(icon)) do
        assert((code >= 0xE000 and code <= 0xF8FF) or code >= 0xF0000, "a Nerd Font glyph for " .. kind)
    end
end

assert(require("fzf-lua.config").globals.winopts.fullscreen == true, "pickers take the whole screen")
local tree_win, preview_win = require("graph_view").open({
    title = " graph ",
    lines = { "root", "  child" },
    entries = { {}, {} },
})
for _, win in ipairs({ tree_win, preview_win }) do
    assert(win, "graph view window")
    local frame = vim.api.nvim_win_get_config(win)
    assert(frame.height == vim.o.lines - vim.o.cmdheight - 2 and frame.row == 0,
        "graph view on the whole screen: " .. vim.inspect(frame))
end
vim.api.nvim_win_close(preview_win, true)
vim.api.nvim_win_close(tree_win, true)

local change_tree = require("change_tree")
assert(change_tree.opts.auto == false, "build after save is off by default")
change_tree.toggle_auto()
assert(change_tree.opts.auto == true, "toggle turns it on")
change_tree.toggle_auto()
assert(change_tree.opts.auto == false, "toggle turns it off again")

print("FULL_INIT_OK")

-- Icons and the panel: devicons knows Go by name, which-key is set up and
-- names the prefixes, neo-tree keeps Space as the leader in its window.
local glyph = require("nvim-web-devicons").get_icon("main.go", nil, { default = true })
assert(glyph and glyph ~= "", "devicons glyph for a Go file")
assert(require("nvim-web-devicons").get_icon("no-such-kind", nil, {}) ~= nil, "a default icon for a file of no known type")
require("neo-tree").ensure_config()
local neotree = require("neo-tree.setup").config
local mappings = neotree.window.mappings
assert(mappings["<space>"] == "none" and mappings["<Right>"] == "open" and mappings["<Left>"] == "close_node",
    "neo-tree keys: " .. vim.inspect(mappings))
local tree_window = neotree.filesystem.window
-- neo-tree keeps the filter box keys in lower case.
assert(tree_window.mappings["<C-h>"] == "clear_filter" and tree_window.fuzzy_finder_mappings["<c-h>"] == "close_clear_filter"
    and tree_window.fuzzy_finder_mappings["<esc>"] == "close", "Ctrl-h drops the filter, the other filter keys stay")

-- Esc with the menu: choose, then close; the icon first in a menu row.
assert(vim.fn.maparg("<Esc>", "i", false, true).desc == "Choose from the menu / close it / leave Insert", "Esc in Insert")
assert(vim.o.completeitemalign == "kind,abbr,menu", "the kind icon first")

-- Tab / S-Tab walk the placeholders of a completed call in Insert and
-- Select mode; gopls is asked for them.
for _, mode in ipairs({ "i", "s" }) do
    assert(vim.fn.maparg("<Tab>", mode, false, true).desc == "Next placeholder", "Tab in " .. mode)
    assert(vim.fn.maparg("<S-Tab>", mode, false, true).desc == "Previous placeholder", "S-Tab in " .. mode)
end
assert(vim.fn.maparg("<Tab>", "i", false, true).expr == 1, "Tab stays Tab outside a snippet")
local snippet_end = vim.api.nvim_get_autocmds({ group = "snippet_keys", event = "ModeChanged" })
assert(#snippet_end == 1 and snippet_end[1].pattern == "*:n", "Esc ends the placeholders")

-- One set of icons: the symbol pickers, the window bar and the completion
-- menu draw a method with the same glyph.
local icons = require("icons")
local fzf_symbols = require("fzf-lua.config").globals.lsp.symbols.symbol_icons
assert(fzf_symbols.Method == icons.kind.method and fzf_symbols.Struct == icons.kind.struct
    and fzf_symbols.Function == icons.kind["function"] and fzf_symbols.Field == icons.kind.field, "fzf symbols from lua/icons.lua")
assert(require("breadcrumbs").opts.icons.method == icons.kind.method
    and require("breadcrumbs").opts.icons.type == icons.kind.struct, "the window bar from lua/icons.lua")
assert(require("completion_look").convert({ label = "m", kind = vim.lsp.protocol.CompletionItemKind.Method }).kind == icons.kind.method,
    "the completion menu from lua/icons.lua")

-- Every picker: the normal mode binds and no hiding on Esc.
local fzf_globals = require("fzf-lua.config").globals
assert(fzf_globals.defaults.no_hide == true, "Esc is not fzf-lua's hide")
for _, key in ipairs({ "esc", "i", "j", "k", "g", "q", "l", "h" }) do
    assert((fzf_globals.keymap.fzf[key] or ""):match("^transform:"), "picker bind " .. key)
end
assert(fzf_globals.keymap.fzf["ctrl-f"] == "half-page-down", "the default fzf binds stay")
assert(neotree.filesystem.follow_current_file.enabled, "the panel follows the current file")
-- flash on s, nvim-surround on ys / cs / ds with Visual S, conform runs
-- gofumpt on Go only and leaves other file types alone.
for _, lhs in ipairs({ "s", "S", "ys", "cs", "ds" }) do
    assert(has_map("n", lhs), "missing normal mapping " .. lhs)
end
assert(vim.fn.maparg("S", "x"):find("surround", 1, true), "Visual S is nvim-surround's")
assert(vim.fn.maparg("s", "x") ~= "" and vim.fn.maparg("r", "o") ~= "", "flash in Visual and as a motion")
local conform = require("conform")
assert(vim.deep_equal(conform.formatters_by_ft.go, { "gofumpt" }), "gofumpt for Go")
assert(conform.formatters_by_ft.lua == nil, "Lua is not formatted")
-- The tools by the paths install.sh chose for the go in PATH.
local go_tools = require("go_tools")
assert(conform.formatters.gofumpt.command == go_tools.path("gofumpt"), "gofumpt by its path")
assert(require("go_debug").opts.dlv == go_tools.path("dlv"), "dlv by its path")
assert(vim.lsp.config.gopls.cmd[1] == go_tools.path("gopls"), "gopls by its path")
-- The status line stays Neovim's own.
assert(not vim.o.statusline:find("%%f") and not vim.o.statusline:find("%%F") and vim.o.statusline:find("%l", 1, true)
    and vim.o.winborder == "rounded", "the status line without the file name, rounded floating windows")
local signs = vim.diagnostic.config().signs.text
assert(signs[vim.diagnostic.severity.ERROR] == "\u{f057}" and signs[vim.diagnostic.severity.HINT] == "\u{f0eb}",
    "diagnostic glyphs: nf-fa times-circle and lightbulb, not empty strings")
local wk_ok = pcall(require("which-key").add, { { "<leader>z", group = "probe" } })
assert(wk_ok, "which-key accepts a group")
print("INIT_ICONS_OK")
