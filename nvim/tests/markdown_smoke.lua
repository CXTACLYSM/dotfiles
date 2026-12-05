-- Markdown read view with the full init.lua: drawn on open, no Nerd Font
-- glyphs anywhere in the config, callout titles cover their raw text,
-- Space m toggles the buffer, page tables are closed boxes, the cursor line
-- stays drawn while reading, long lines wrap between words, the window bar
-- names the section, LSP hover floats are drawn too, the theme colours the
-- headings, and `nvim -R` keeps the cursor line drawn.
local view = require("markdown_view")

local function private_use(text)
    for _, code in ipairs(vim.fn.str2list(text)) do
        if (code >= 0xE000 and code <= 0xF8FF) or code >= 0xF0000 then
            return true
        end
    end
    return false
end

local function walk(value, path)
    if type(value) == "table" then
        for key, item in pairs(value) do
            walk(item, path .. "." .. tostring(key))
        end
    elseif type(value) == "string" then
        assert(not private_use(value), "Nerd Font glyph left in " .. path)
    end
end

local config = view.config(false)
walk(config, "config")
assert(config.sign.enabled == false, "no signs: the column belongs to git and diagnostics")
assert(config.latex.enabled == false, "no external LaTeX converter")
assert(config.anti_conceal.enabled == true, "raw cursor line while editing")
assert(vim.deep_equal(config.anti_conceal.disabled_modes, { "n", "no", "c" }) and config.win_options.concealcursor.rendered == "nc",
    "reading keeps the cursor line drawn: no raw line in Normal, operator-pending and command-line mode; got "
    .. vim.inspect({ config.anti_conceal.disabled_modes, config.win_options.concealcursor }))
assert(view.config(true).anti_conceal.enabled == false, "nvim -R draws the cursor line too")
assert(config.checkbox.checked.icon == "☑" and config.checkbox.unchecked.icon == "☐", "plain checkboxes")
for name, callout in pairs(config.callout) do
    assert(not callout.rendered:find("^%s"), "callout " .. name .. " starts with its word")
    assert(
        vim.fn.strdisplaywidth(callout.rendered) >= vim.fn.strdisplaywidth(callout.raw),
        "callout " .. name .. " covers " .. callout.raw
    )
end
assert(view.strip_icons("\u{f0b21} Note") == "Note", "icon and its space go")
assert(view.strip_icons("▄") == "▄", "ordinary symbols stay")
local diagrams = require("markdown_diagrams")
assert(view.diagrams and diagrams.config.reader == false, "node is here, the diagrams are on, the cursor shows a source")
print("MARKDOWN_CONFIG_OK")

-- Column widths of a page table (md-render shares the width in proportion
-- to the widest cells): a short column beside a long one keeps its longest
-- word; a table where no column falls short, or that fits, is untouched.
local function cell(text)
    return { text = text }
end
local starved = {
    col_widths = { 6, 150 },
    headers = { cell("Окно"), cell("Что в нём") },
    rows = { { cell("editor"), cell(string.rep("набрано devlog make run ", 6)) } },
}
local fitted = view.fit_columns(starved, "", 70)
-- 70 columns: the indent, "│ " and " " per column and the last "│" leave 63.
assert(fitted ~= starved and fitted.col_widths[1] == 6 and fitted.col_widths[1] + fitted.col_widths[2] == 63,
    "the short column keeps its longest word (6 of 63): " .. vim.inspect(fitted.col_widths))
assert(fitted.rows == starved.rows and starved.col_widths[1] == 6, "the parsed table itself is not changed")
local wide_key = vim.tbl_extend("force", {}, starved, { col_widths = { 30, 150 } })
wide_key.rows = { { cell("a long key in the first column"), cell(string.rep("prose ", 25)) } }
assert(view.fit_columns(wide_key, "", 70) == wide_key, "no column falls short: md-render's own widths")
local fits = vim.tbl_extend("force", {}, starved, { col_widths = { 6, 40 } })
assert(view.fit_columns(fits, "", 70) == fits, "a table that fits is untouched")
print("MARKDOWN_TABLE_WIDTHS_OK")

-- A page table in a closed box: md-render leaves it open at the top and
-- the bottom (the bars start at the header row and look cut off) and runs
-- its rules through the bars. The borders come from the table's own lines
-- (wide characters, wrapped cells), take the border colour and the source
-- rows next to them; image placements move down one line.
do
    local indent = "  "
    local lines = {
        indent .. "│ Окно   │ Что в нём  │",
        indent .. "│────────│────────────│",
        indent .. "│ editor │ набрано    │",
        indent .. "│        │ devlog     │",
        indent .. "│────────│────────────│",
        indent .. "│ 名前   │ x          │",
    }
    local hls = { {}, {}, {}, {}, {}, {} }
    local links = { {}, {}, {}, {}, {}, {} }
    local images = { { line_offset = 5 } }
    local offsets = { 0, 1, 2, 2, 2, 3 }
    local out, out_hls, out_links, out_images, out_offsets = view.close_table(indent, lines, hls, links, images, offsets)
    local want = {
        indent .. "┌────────┬────────────┐",
        indent .. "│ Окно   │ Что в нём  │",
        indent .. "├────────┼────────────┤",
        indent .. "│ editor │ набрано    │",
        indent .. "│        │ devlog     │",
        indent .. "├────────┼────────────┤",
        indent .. "│ 名前   │ x          │",
        indent .. "└────────┴────────────┘",
    }
    assert(vim.deep_equal(out, want), "a closed box with joints:\n" .. table.concat(out, "\n"))
    for _, line in ipairs(out) do
        assert(vim.fn.strdisplaywidth(line) == vim.fn.strdisplaywidth(want[1]), "every line as wide as the box: " .. line)
    end
    assert(#out_hls == 8 and out_hls[1][1].hl == "FloatBorder" and out_hls[8][1].hl == "FloatBorder" and #out_links == 8,
        "the borders take the border colour and no links")
    assert(vim.deep_equal(out_offsets, { 0, 0, 1, 2, 2, 2, 3, 3 }), "the borders take the source rows next to them: "
        .. vim.inspect(out_offsets))
    assert(out_images[1].line_offset == 6, "an image placement moves down one line")
    local plain = { "not a table" }
    assert(view.close_table("", plain, { {} }, { {} }, {}, { 0 }) == plain, "anything else is left as it is")
end
print("MARKDOWN_TABLE_BOX_OK")

local ns = assert(vim.api.nvim_get_namespaces()["render-markdown.nvim"], "render-markdown namespace")

local function marks(buf)
    return #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})
end

local function wait_for(cond, what)
    assert(vim.wait(3000, cond, 20), "timed out: " .. what)
end

local file = vim.fn.tempname() .. ".md"
vim.fn.writefile({
    "# Title",
    "",
    "Text with `code` and a [link](https://example.com).",
    "",
    "```go",
    "x := 1",
    "```",
    "",
    "| a | b |",
    "|---|---|",
    "| 1 | 2 |",
    "| a long key in the first column | and a cell of prose that is far wider than any column a narrow window could give it, so that it has to wrap over several rows |",
    "",
    "- [x] done",
    "- [ ] open",
    "",
    "> [!NOTE]",
    "> body",
    "",
    "```mermaid",
    "graph LR",
    "    H[Handler] --> S[Service]",
    "    S --> R[(Postgres)]",
    "```",
    "",
    "after",
    "",
    "| Window | What is there |",
    "|---|---|",
    "| `editor` | `nvim .` is running |",
    "| `server` | `devlog make run` typed, waiting for Enter; one pane per target when there are several of them, three at most, and nothing when the project has no Makefile |",
}, file)

vim.cmd.edit(file)
local buf = vim.api.nvim_get_current_buf()
assert(vim.bo[buf].filetype == "markdown", "markdown filetype")
wait_for(function()
    return marks(buf) > 0
end, "marks in the markdown buffer")
assert(vim.wo.conceallevel == 3, "raw marks hidden while drawn")
print(string.format("MARKDOWN_RENDER_OK marks=%d", marks(buf)))

-- Space m: the page (md-render) takes the window in place of the source:
-- a read-only buffer of its own, the table boxed with its cells wrapped
-- (nothing cut to "…"), the heading without its `#`, no line numbers;
-- Space m there brings the source back with its numbers, and the source
-- is untouched.
local page_win = vim.api.nvim_get_current_win()
local page_map = vim.fn.maparg("<leader>m", "n", false, true)
assert(page_map.buffer == 1 and page_map.desc == "Markdown page / source", "Space m in markdown buffers")
vim.api.nvim_win_set_cursor(page_win, { 11, 0 })
page_map.callback()
local page_buf = vim.api.nvim_get_current_buf()
assert(page_buf ~= buf and vim.b[page_buf].md_render and vim.bo[page_buf].filetype == "md-render",
    "the page is a buffer of md-render: " .. vim.inspect({ page_buf, vim.bo[page_buf].filetype }))
assert(vim.bo[page_buf].modifiable == false, "the page is read-only")
assert(vim.api.nvim_buf_get_name(page_buf):find("[render]", 1, true), "named after the source: " .. vim.api.nvim_buf_get_name(page_buf))
local page_text = table.concat(vim.api.nvim_buf_get_lines(page_buf, 0, -1, false), "\n")
assert(page_text:find("Title", 1, true) and not page_text:find("# Title", 1, true), "the heading without its #: " .. page_text)
assert(page_text:find("│", 1, true) and page_text:find("│ a ", 1, true), "the table boxed: " .. page_text)
do
    local page_lines = vim.api.nvim_buf_get_lines(page_buf, 0, -1, false)
    local header
    for i, line in ipairs(page_lines) do
        if line:find("│ a ", 1, true) then
            header = i
            break
        end
    end
    local last = header
    -- Rows and rules; a class like [│├] would match bytes, not characters.
    local function inside(line)
        return line and (line:find("^%s*│") or line:find("^%s*├")) ~= nil
    end
    while inside(page_lines[last + 1]) do
        last = last + 1
    end
    assert(page_lines[header - 1]:find("^%s*┌─") and page_lines[header + 1]:find("^%s*├─.*┼.*┤%s*$")
        and (page_lines[last + 1] or ""):find("^%s*└─.*┴.*┘%s*$"),
        "the page table is a closed box, not cut off at the top:\n"
        .. table.concat(vim.list_slice(page_lines, header - 1, last + 1), "\n"))
end
assert(not page_text:find("…", 1, true) and page_text:find("several rows", 1, true),
    "a wide cell wraps instead of being cut: " .. page_text)
assert(page_text:find("│ editor ", 1, true) and page_text:find("│ server ", 1, true),
    "a short column beside a long one keeps its words whole (not edi / tor): " .. page_text)
assert(vim.wo.number == false and vim.wo.relativenumber == false, "no line numbers on the page")
assert(vim.wo.winbar == "", "the page has no breadcrumbs bar")
assert(vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified == false, "the source is untouched")
local back_map = vim.fn.maparg("<leader>m", "n", false, true)
assert(back_map.buffer == 1 and back_map.desc == "Markdown page / source", "Space m in the page")
back_map.callback()
assert(vim.api.nvim_get_current_buf() == buf and vim.api.nvim_get_current_win() == page_win, "back to the source in the same window")
assert(vim.wo.number == true and vim.wo.relativenumber == true, "the numbers are back")
assert(vim.api.nvim_win_get_cursor(page_win)[1] == 11, "the cursor on the same line: " .. vim.api.nvim_win_get_cursor(page_win)[1])
assert(marks(buf) > 0, "render-markdown still draws the source")

-- The page's look stays its own: a file opened in its window from the
-- page (the panel's Enter, :e, a picker), a split from it, the page
-- entered again by :b# and left by Space m all keep the window's line
-- numbers and sign column for the next file. md-render sets them with
-- :set semantics, which made every new file of that window numberless.
do
    local function window(label)
        local win = vim.api.nvim_get_current_win()
        local global = function(name)
            return vim.api.nvim_get_option_value(name, { win = win, scope = "global" })
        end
        return string.format("%s: number=%s relativenumber=%s signcolumn=%s (window default: number=%s signcolumn=%s)",
            label, tostring(vim.wo[win].number), tostring(vim.wo[win].relativenumber), vim.wo[win].signcolumn,
            tostring(global("number")), global("signcolumn"))
    end
    local function numbered(label)
        local state = window(label)
        assert(vim.wo.number and vim.wo.relativenumber and vim.wo.signcolumn == "yes", "line numbers expected; " .. state)
    end
    local other = vim.fn.tempname() .. ".txt"
    local beside = vim.fn.tempname() .. ".txt"
    vim.fn.writefile({ "other" }, other)
    vim.fn.writefile({ "beside" }, beside)
    vim.api.nvim_set_current_win(page_win)
    page_map.callback()
    assert(vim.b[vim.api.nvim_get_current_buf()].md_render and not vim.wo.number, window("the page again"))
    -- As the panel's Enter does it: from another window into the page's
    -- window (md-render dresses it again on entering) and :edit at once.
    vim.cmd("topleft vnew")
    local side = vim.api.nvim_get_current_win()
    vim.api.nvim_set_current_win(page_win)
    vim.cmd.edit(other)
    numbered("a new file opened over the page from another window, as the panel's Enter")
    vim.api.nvim_win_close(side, true)
    -- Back on the page by :buffer, and a split with a file from it at once.
    vim.cmd("buffer " .. page_buf)
    assert(not vim.wo.number and vim.wo.signcolumn == "no", "the page entered by :buffer keeps its look; " .. window("page"))
    vim.cmd("vsplit " .. vim.fn.fnameescape(beside))
    numbered("a file split from the page")
    vim.cmd.close()
    vim.api.nvim_set_current_win(page_win)
    vim.fn.maparg("<leader>m", "n", false, true).callback()
    numbered("Space m back to the source")
    vim.cmd("silent! bwipeout! " .. vim.fn.bufnr(other) .. " " .. vim.fn.bufnr(beside))
    vim.fn.delete(other)
    vim.fn.delete(beside)
    vim.cmd.buffer(buf)
end
print("MARKDOWN_PAGE_OK")

-- Reading. The cursor line stays drawn in Normal mode: render-markdown
-- keeps its marks there (anti_conceal) and Tree-sitter keeps the URL of a
-- link hidden (concealcursor). A long line wraps between words with list
-- items indented under their text, in a markdown file window only: not in
-- the next file of the window, not in a float sized by its text.
do
    vim.api.nvim_set_current_win(page_win)
    vim.cmd.buffer(buf)
    local function row_marks(row)
        return #vim.api.nvim_buf_get_extmarks(buf, ns, { row, 0 }, { row, -1 }, {})
    end
    vim.api.nvim_win_set_cursor(page_win, { 1, 0 })
    vim.wait(300)
    local away = row_marks(2)
    vim.api.nvim_win_set_cursor(page_win, { 3, 0 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
    vim.wait(300)
    assert(away > 0 and row_marks(2) == away,
        string.format("the link line under the cursor keeps its drawing in Normal mode: %d marks away, %d under the cursor",
            away, row_marks(2)))
    assert(vim.wo[page_win].concealcursor == "nc", "the link's URL stays hidden on the cursor line: concealcursor="
        .. vim.wo[page_win].concealcursor)

    local function wrap(win)
        return string.format("linebreak=%s breakindent=%s breakindentopt=%s", tostring(vim.wo[win].linebreak),
            tostring(vim.wo[win].breakindent), vim.wo[win].breakindentopt)
    end
    assert(vim.wo[page_win].linebreak and vim.wo[page_win].breakindent and vim.wo[page_win].breakindentopt == "list:-1",
        "a markdown window wraps between words, list items under their text: " .. wrap(page_win))
    assert(vim.o.breakat == " \t", "only at a space: a path or a hyphenated word stays whole; breakat=" .. vim.inspect(vim.o.breakat))
    local text_file = vim.fn.tempname() .. ".txt"
    vim.fn.writefile({ "plain" }, text_file)
    vim.cmd.edit(text_file)
    assert(not vim.wo[page_win].linebreak and not vim.wo[page_win].breakindent
        and not vim.api.nvim_get_option_value("linebreak", { win = page_win, scope = "global" }),
        "the next file of the window keeps its own wrapping: " .. wrap(page_win))
    vim.cmd.buffer(buf)
    assert(vim.wo[page_win].linebreak, "back to the markdown file: " .. wrap(page_win))
    vim.cmd("silent! bwipeout! " .. vim.fn.bufnr(text_file))
    vim.fn.delete(text_file)

    local scratch = vim.api.nvim_create_buf(false, true)
    vim.bo[scratch].filetype = "markdown"
    local float = vim.api.nvim_open_win(scratch, false, { relative = "editor", row = 1, col = 1, width = 20, height = 3 })
    vim.api.nvim_win_call(float, function()
        vim.api.nvim_exec_autocmds("BufWinEnter", { buffer = scratch })
    end)
    assert(not vim.wo[float].linebreak, "a markdown float keeps wrapping at any character (its size counts on it)")
    vim.api.nvim_win_close(float, true)
end

-- The sections of a markdown file in the window bar, by their headings
-- without the marks of code and emphasis.
do
    local doc = vim.fn.tempname() .. ".md"
    vim.fn.writefile({ "# Plan", "", "## Steps `one`", "", "text", "", "### Status **now**", "", "- item", "", "## Risks" }, doc)
    vim.cmd.edit(doc)
    local doc_buf = vim.api.nvim_get_current_buf()
    wait_for(function()
        return vim.treesitter.highlighter.active[doc_buf] ~= nil
    end, "Tree-sitter on the markdown file")
    local breadcrumbs = require("breadcrumbs")
    local function at(row)
        return table.concat(breadcrumbs.scopes(doc_buf, row - 1, 0), " › ")
    end
    assert(at(5) == "Plan › Steps one", "in a section: " .. at(5))
    assert(at(9) == "Plan › Steps one › Status now", "in a subsection: " .. at(9))
    assert(at(11) == "Plan › Risks", "the next section: " .. at(11))
    vim.api.nvim_win_set_cursor(0, { 9, 0 })
    local bar = breadcrumbs.render()
    assert(bar:find("Status now", 1, true) and bar:find("BreadcrumbSection", 1, true), "the bar names the section: " .. bar)
    vim.cmd("silent! bwipeout! " .. doc_buf)
    vim.fn.delete(doc)
    vim.api.nvim_set_current_win(page_win)
    vim.cmd.buffer(buf)
end
print("MARKDOWN_READING_OK")

-- Code on the page is shown whole: md-render cut a line wider than the page
-- at "…" (and Enter on the block turned wrapping off, so the rest ran off
-- the right edge). The line is whole and coloured to its end; the window
-- of the page wraps it under its indentation after ↪, locally.
do
    local long = "\treturn nil, status.Errorf(codes.InvalidArgument, \"validate place order request for customer %s: %v\", "
        .. "req.GetCustomerId(), err) // " .. string.rep("tail ", 12)
    local doc = vim.fn.tempname() .. ".md"
    vim.fn.writefile({ "# Code", "", "```go", "func f() error {", long, "}", "```", "" }, doc)
    vim.api.nvim_set_current_win(page_win)
    vim.cmd.edit(doc)
    local doc_buf = vim.api.nvim_get_current_buf()
    view.page()
    local code_page = vim.api.nvim_get_current_buf()
    assert(vim.b[code_page].md_render, "the code page is open")
    local page_lines = vim.api.nvim_buf_get_lines(code_page, 0, -1, false)
    local row
    for i, line in ipairs(page_lines) do
        if line:find("status.Errorf", 1, true) then
            row = i
        end
    end
    assert(row and page_lines[row]:sub(-#long) == long and not page_lines[row]:find("…", 1, true),
        "the long code line is whole on the page, not cut at …: " .. vim.inspect(row and page_lines[row]))
    local coloured_end = 0
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(code_page, -1, { row - 1, 0 }, { row - 1, -1 }, { details = true })) do
        if type(mark[4].hl_group) == "string" and mark[4].hl_group:find("%.go$") then
            coloured_end = math.max(coloured_end, mark[4].end_col or 0)
        end
    end
    assert(coloured_end > vim.api.nvim_win_get_width(page_win),
        string.format("the code is coloured past the old cut (to byte %d of %d)", coloured_end, #page_lines[row]))
    local wo = vim.wo[page_win]
    assert(wo.wrap and wo.linebreak and wo.breakindent and wo.showbreak == "↪ ",
        "the page wraps a long code line under its indentation after ↪: " .. vim.inspect({ wo.wrap, wo.linebreak, wo.breakindent, wo.showbreak }))
    assert(vim.api.nvim_get_option_value("showbreak", { win = page_win, scope = "global" }) == "",
        "the ↪ is the page's own, not the window's default")
    view.page()
    assert(vim.api.nvim_get_current_buf() == doc_buf and vim.wo[page_win].showbreak == "", "the source has no ↪")
    vim.cmd("silent! bwipeout! " .. doc_buf)
    vim.fn.delete(doc)
    vim.cmd.buffer(buf)
end
print("MARKDOWN_CODE_OK")

-- One colour for one meaning, alike in the buffer (render-markdown) and on
-- the page (md-render): headings one warm colour, H3 and deeper bold text,
-- a band under H1 only; links lavender and underlined; list marks and the
-- borders of tables one dim grey; code on the dark ground; the text of
-- quotes, bold and italic in the colour of text. The page uses groups of
-- its own instead of the editor-wide Underlined, Special, FloatBorder and
-- String, and a code block gets its ground as a band across the window.
do
    local function hl(name)
        return vim.api.nvim_get_hl(0, { name = name, link = false })
    end
    local function x(value)
        return value and string.format("#%06x", value) or "none"
    end
    local function same(what, buffer_value, page_value)
        assert(buffer_value ~= nil and buffer_value == page_value,
            string.format("%s: the buffer has %s, the page %s", what, x(buffer_value), x(page_value)))
    end
    local text = hl("Normal").fg
    local h1, h2, h3 = hl("@markup.heading.1.markdown"), hl("@markup.heading.2.markdown"), hl("@markup.heading.3.markdown")
    same("H1", h1.fg, hl("MdRenderH1").fg)
    same("H2", h2.fg, hl("MdRenderH2").fg)
    same("H3", h3.fg, hl("MdRenderH3").fg)
    assert(h1.fg == h2.fg and h3.fg == text and h3.bold, string.format(
        "headings one warm colour, H3 bold text: H1 %s, H2 %s, H3 %s (text %s)", x(h1.fg), x(h2.fg), x(h3.fg), x(text)))
    assert(vim.deep_equal(view.config(false).heading.backgrounds, { "RenderMarkdownH1Bg", "MarkdownHeadingNoBand" })
        and hl("RenderMarkdownH1Bg").bg and not hl("MarkdownHeadingNoBand").bg,
        "a band under H1 only: deeper levels fell back to DiffAdd / DiffChange")
    local link = hl("@markup.link.label.markdown_inline")
    same("links", link.fg, hl("MarkdownPageLink").fg)
    assert(link.underline and hl("MarkdownPageLink").underline, "links underlined in both")
    same("list marks", hl("RenderMarkdownBullet").fg, hl("MarkdownPageMarker").fg)
    same("list numbers", hl("@markup.list.markdown").fg, hl("MarkdownPageMarker").fg)
    same("table borders", hl("RenderMarkdownTableRow").fg, hl("MarkdownPageBorder").fg)
    assert(not hl("MarkdownPageBorder").bg, "page borders without the dark ground of floats")
    same("code ground", hl("RenderMarkdownCode").bg, hl("MarkdownPageCodeGround").bg)
    assert(not hl("MarkdownPageCodeGround").fg, "the ground of a code block has no colour of text: as a line highlight it covered the colours of the code")
    for _, name in ipairs({ "MarkdownPageCode", "@markup.raw.block.markdown", "@markup.quote.markdown",
        "@markup.strong.markdown_inline", "@markup.italic.markdown_inline" }) do
        assert(hl(name).fg == text, string.format("%s in the colour of text: %s, text %s", name, x(hl(name).fg), x(text)))
    end

    vim.api.nvim_set_current_win(page_win)
    vim.cmd.buffer(buf)
    view.page()
    local page = vim.api.nvim_get_current_buf()
    local used, code_band, link_starts = {}, false, {}
    local marks = vim.api.nvim_buf_get_extmarks(page, -1, 0, -1, { details = true })
    for _, mark in ipairs(marks) do
        code_band = code_band or mark[4].line_hl_group == "MarkdownPageCodeGround"
        local group = mark[4].hl_group
        if type(group) == "string" then
            -- md-render's own mark of a link (Underlined with its URL, to be
            -- clicked) stays; its colour comes from MarkdownPageLink.
            if not (group == "Underlined" and mark[4].url) then
                used[group] = true
            end
            if group == "MarkdownPageLink" then
                link_starts[mark[2] .. ":" .. mark[3]] = true
            end
        end
    end
    for _, editor_group in ipairs({ "Underlined", "Special", "FloatBorder", "String" }) do
        assert(not used[editor_group], "the page still colours with the editor-wide " .. editor_group)
    end
    for _, mark in ipairs(marks) do
        if mark[4].hl_group == "Underlined" and mark[4].url then
            assert(link_starts[mark[2] .. ":" .. mark[3]], "a link of the page without its colour: " .. mark[4].url)
        end
    end
    assert(used.MarkdownPageLink and used.MarkdownPageBorder and code_band,
        "the page's own groups in use (link, border, code to the edge): " .. vim.inspect(vim.tbl_keys(used)))
    view.page()
end
print("MARKDOWN_PALETTE_OK")

-- The mermaid block: node draws it, the lines come as overlays over the
-- source in box-drawing characters; the cursor inside reveals the source.
local diagram_ns = assert(vim.api.nvim_get_namespaces().markdown_diagrams, "markdown_diagrams namespace")
local function diagram_marks(b)
    return vim.api.nvim_buf_get_extmarks(b, diagram_ns, 0, -1, { details = true })
end
local function overlays(b)
    local found = {}
    for _, mark in ipairs(diagram_marks(b)) do
        if mark[4].virt_text then
            table.insert(found, { mark[2] + 1, mark[4].virt_text[1][1] })
        end
    end
    return found
end
assert(vim.wait(15000, function()
    return #diagram_marks(buf) > 0
end, 50), "the diagram is drawn (node)")
local drawn = overlays(buf)
local boxes = 0
for _, line in ipairs(drawn) do
    -- Lines 21–23 are the source between the fences (20 and 24).
    assert(line[1] >= 21 and line[1] <= 23, "the overlay stays on the source lines of the block: line " .. line[1])
    if line[2]:find("[┌└│─]") then
        boxes = boxes + 1
    end
end
assert(boxes > 0, "box-drawing characters in the diagram: " .. vim.inspect(drawn))
assert(table.concat(vim.tbl_map(function(line) return line[2] end, drawn), "\n"):find("Handler", 1, true),
    "the diagram names its nodes")
vim.api.nvim_win_set_cursor(0, { 21, 0 })
vim.cmd.doautocmd("CursorMoved")
assert(vim.wait(2000, function()
    return #overlays(buf) == 0
end, 20), "the cursor in the block reveals its source")
vim.api.nvim_win_set_cursor(0, { 1, 0 })
vim.cmd.doautocmd("CursorMoved")
assert(vim.wait(2000, function()
    return #overlays(buf) == #drawn
end, 20), "the cursor out of the block draws it again")
-- A diagram taller than its block, at the very end of the file: the rows
-- that do not fit are virtual lines under the last source line, not under
-- the closing fence that render-markdown conceals.
local tail = vim.fn.tempname() .. ".md"
vim.fn.writefile({
    "# Tail",
    "",
    "```mermaid",
    "graph TD",
    "    A[Start] --> B{Ok?}",
    "    B -->|yes| C[Done]",
    "```",
}, tail)
vim.cmd.edit(tail)
local tail_buf = vim.api.nvim_get_current_buf()
assert(vim.wait(15000, function()
    return #diagram_marks(tail_buf) > 0
end, 50), "the tail diagram is drawn")
local rest
for _, mark in ipairs(diagram_marks(tail_buf)) do
    if mark[4].virt_lines then
        assert(mark[2] + 1 == 6, "the rest hangs under the last source line, not the fence: line " .. (mark[2] + 1))
        rest = mark[4].virt_lines
    end
end
assert(rest and #rest > 5 and rest[#rest][1][1]:find("└", 1, true), "the whole drawing: " .. vim.inspect(rest))
vim.cmd.bdelete(tail_buf)
vim.fn.delete(tail)
vim.cmd.buffer(buf)
print("MARKDOWN_DIAGRAM_OK")

-- render-markdown drops (not delays) an update that comes within its
-- debounce (100 ms) of the previous one; a person never presses Space m
-- that fast after a redraw, the test has to wait.
local function settle()
    vim.wait(250, function()
        return false
    end)
end

local toggle = vim.fn.maparg("<leader>M", "n", false, true)
assert(toggle.buffer == 1 and toggle.desc == "Markdown drawn / raw", "Space M in markdown buffers")
settle()
toggle.callback()
wait_for(function()
    return marks(buf) == 0 and #diagram_marks(buf) == 0
end, "raw view after Space m, the diagram gone with it")
-- Entering the buffer again does not draw the diagram back.
vim.cmd.doautocmd("BufEnter")
settle()
assert(#diagram_marks(buf) == 0, "a raw buffer stays raw on BufEnter")
settle()
toggle.callback()
wait_for(function()
    return marks(buf) > 0
end, "drawn view after the second Space m")
assert(vim.wait(15000, function()
    return #diagram_marks(buf) > 0
end, 50), "the diagram after the second Space m")
print("MARKDOWN_TOGGLE_OK")

local float_buf = vim.lsp.util.open_floating_preview({ "# Hover", "", "```go", "func F()", "```" }, "markdown", {})
wait_for(function()
    return marks(float_buf) > 0
end, "marks in a hover float")
print("MARKDOWN_HOVER_OK")

for _, group in ipairs({ "RenderMarkdownH1Bg", "RenderMarkdownH2Bg", "RenderMarkdownCode" }) do
    local hl = vim.api.nvim_get_hl(0, { name = group })
    assert(hl.link == nil and hl.bg ~= nil, group .. " comes from the theme, not a default link")
end
-- Code inside a line and bold read as text (init.lua, custom_highlights of
-- the theme): the code not in the green of strings and on the dark ground
-- of code blocks, alike in the buffer and on the page (md-render, which has
-- drawn the page above and set its own defaults by now); bold not red.
local function hl(name)
    return vim.api.nvim_get_hl(0, { name = name, link = false })
end
local function hex(value)
    return value and string.format("#%06x", value) or "none"
end
local code, ground = hl("@markup.raw.markdown_inline"), hl("RenderMarkdownCode").bg
assert(code.fg and code.fg ~= hl("String").fg, "inline code not in the green of strings: " .. hex(code.fg))
assert(hl("RenderMarkdownCodeInline").bg == ground,
    string.format("inline code on the ground of code blocks %s, got %s", hex(ground), hex(hl("RenderMarkdownCodeInline").bg)))
local page_code = hl("MdRenderInlineCode")
assert(page_code.fg == code.fg and page_code.bg == ground,
    string.format("the page draws inline code as the buffer does (%s on %s), got %s on %s",
        hex(code.fg), hex(ground), hex(page_code.fg), hex(page_code.bg)))
local strong = hl("@markup.strong.markdown_inline")
assert(strong.bold and strong.fg == hl("Normal").fg,
    string.format("bold in the colour of the text %s, got %s bold=%s", hex(hl("Normal").fg), hex(strong.fg), tostring(strong.bold)))
print("MARKDOWN_THEME_OK")

vim.fn.delete(file)
print("MARKDOWN_SMOKE_OK")
