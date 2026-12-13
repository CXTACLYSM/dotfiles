#!/usr/bin/env bash
# Регрессионные проверки tmux-части: tmux.conf читается сервером без
# ошибок, сегмент git статус-бара (git-status.sh) и просмотр изменений
# prefix G (gitview) на временных репозиториях, документация prefix i
# (docs) с запросами grpcurl для rpc на временном проекте, наборы проектов
# и снимок сессий dev (-w, -W, -s, -r) с переключателем prefix f.
# Свой сервер tmux живёт в каталоге проверки (TMUX_TMPDIR) и не трогает
# рабочие сессии; репозитории — во временном каталоге с чистым git config.
#
#   tmux/verify.sh
set -euo pipefail

unset TMUX TMUX_PANE
here="$(cd "$(dirname "$0")" && pwd)"

step() {
  printf '\n== %s ==\n' "$1"
}

for command in tmux git fzf delta difft zsh nvim rg; do
  command -v "$command" >/dev/null 2>&1 || {
    echo "$command is required" >&2
    exit 1
  }
done

work="$(mktemp -d)"
export TMUX_TMPDIR="$work"
# The hooks of tmux.conf on the servers of the checks write the snapshot of
# sessions (dev -s), the order of sessions and the logs: into the folder of
# the checks, not into the state of the machine.
export XDG_STATE_HOME="$work/state"
# attention status (status-right) reads the status files of Claude Code:
# those of the checks, not the live agents of the machine.
export CLAUDE_CONFIG_DIR="$work/claude"
socket=dotfiles-verify
# A failed check leaves no server behind: the one of the checks, the one of
# the dev step (the default socket, inside $work) and the outer client.
trap 'tmux -L "$socket" kill-server 2>/dev/null || true; tmux kill-server 2>/dev/null || true; tmux -L verify-outer kill-server 2>/dev/null || true; rm -rf "$work"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_STATUS_TTL=0

# $1: what; $2: got; $3: want.
same() {
  if [[ "$2" != "$3" ]]; then
    printf '%s: got %q, want %q\n' "$1" "$2" "$3" >&2
    exit 1
  fi
}

# $1: what; $2: got; $3: a part of it.
has() {
  if [[ "$2" != *"$3"* ]]; then
    printf '%s: no %q in:\n%s\n' "$1" "$3" "$2" >&2
    exit 1
  fi
}

# The counters of tokens of the checks (attention tokens in the background
# of tmux, one per window, seconds long) are done: a count asked directly
# then runs itself, it is not handed over to one of them.
wait_counters() {
  for _ in $(seq 1 60); do
    pgrep -f "attention tokens -t .* $work/" >/dev/null || return 0
    sleep 0.1
  done
}

commit() {
  git -C "$1" -c user.name=fixture -c user.email=fixture@localhost commit -q --allow-empty -m "${2:-fixture}"
}

step "Versions"
tmux -V
git --version

step "tmux.conf"
tmux -L "$socket" -f /dev/null new-session -d -s probe -x 120 -y 30
tmux -L "$socket" source-file "$here/tmux.conf"
right="$(tmux -L "$socket" show -gv status-right)"
# What needs a process on the right of the bar is one #() job: each job
# that ends redraws the status line, and the open tree is built again.
[[ "$right" == *"#(~/.config/dotfiles/tmux/status-right "* ]] || { echo "status-right without tmux/status-right: $right" >&2; exit 1; }
same "status-right: one job" "$(grep -o '#(' <<<"$right" | wc -l | tr -d ' ')" "1"
# The session of a task is "project@branch": the project in its own plate,
# the branch in a second one; a plain session has one plate. The current
# window is a plate without the underline tmux adds by default; the index
# of a window is dimmer than its name.
tmux -L "$socket" new-session -d -s 'proj@TASK-1' -x 120 -y 30
left="$(tmux -L "$socket" display-message -p -t 'proj@TASK-1' '#{E:status-left}')"
[[ "$left" == *" proj #[default]#[fg=#b4befe,bg=#313244] @TASK-1 #[default]"* ]] || { echo "status-left of a task session: $left" >&2; exit 1; }
left="$(tmux -L "$socket" display-message -p -t probe '#{E:status-left}')"
[[ "$left" == *" probe #[default] "* && "$left" != *"@"* ]] || { echo "status-left of a plain session: $left" >&2; exit 1; }
# Muted at rest (blue name on the dark plate of the current window), bright
# only while tmux waits for something: prefix (yellow), copy mode (mauve).
# Without a client prefix is never on: session_windows (true) stands in.
[[ "$left" == "#[fg=#89b4fa,bg=#313244,bold] probe "* ]] || { echo "the session plate at rest is not muted: $left" >&2; exit 1; }
left="$(tmux -L "$socket" display-message -p -t probe '#{E:#{s/client_prefix/session_windows/:status-left}}')"
[[ "$left" == "#[fg=#1e1e2e,bg=#f9e2af,bold] probe "* ]] || { echo "the session plate after prefix is not yellow: $left" >&2; exit 1; }
# Pane borders in the colour of the window separators of nvim (WinSeparator
# of catppuccin mocha: crust), the active one a step lighter.
same "pane border" "$(tmux -L "$socket" show -gv pane-border-style)" "fg=#11111b"
same "active pane border" "$(tmux -L "$socket" show -gv pane-active-border-style)" "fg=#45475a"
# Every colour of tmux and lazygit is one of the palette of the nvim theme
# (and the cursor line of nvim, a blend of it).
palette="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/site/pack/core/opt/catppuccin/lua/catppuccin/palettes/mocha.lua"
if [[ -f "$palette" ]]; then
  allowed=" $(grep -o '#[0-9a-fA-F]\{6\}' "$palette" | tr 'A-F' 'a-f' | tr '\n' ' ') #2a2b3c "
  for file in "$here"/tmux.conf "$here"/attention "$here"/view "$here"/status-right "$here"/git-status.sh "$here"/deadline.sh "$here"/deadline-view.sh "$here/../git/lazygit.yml"; do
    for colour in $(grep -o '#[0-9a-fA-F]\{6\}' "$file" | tr 'A-F' 'a-f' | sort -u); do
      [[ "$allowed" == *" $colour "* ]] || { echo "$(basename "$file"): $colour is not in the catppuccin mocha palette of nvim" >&2; exit 1; }
    done
  done
else
  echo "  catppuccin is not installed for nvim: the palette check is skipped"
fi
tmux -L "$socket" kill-session -t 'proj@TASK-1'
[[ "$(tmux -L "$socket" show -gv window-status-current-style)" == default ]] || { echo "the current window is underlined" >&2; exit 1; }
[[ "$(tmux -L "$socket" show -gv window-status-format)" == *'#[fg=#6c7086]#I #[fg=#a6adc8]#W'* ]] || { echo "window index is not dimmed" >&2; exit 1; }
keys="$(tmux -L "$socket" list-keys -T prefix)"
[[ "$keys" == *" G "*gitview* ]] || { echo "prefix G is not bound to gitview" >&2; exit 1; }
hooks="$(tmux -L "$socket" show-hooks -g | grep -c 'dev -s -q')"
[[ "$hooks" -ge 12 ]] || { echo "snapshot hooks: $hooks" >&2; exit 1; }
# Entering a session: the marks of its window seen, the project checked,
# then the snapshot (it once took the index of "seen" and hid it).
same "the hooks of a session entered" "$(tmux -L "$socket" show-hooks -g client-session-changed | sed 's/ .*attention seen.*/ seen/; s/ .*dev -c.*/ check/; s/ .*dev -s.*/ snapshot/; s/ .*@cmd.*/ cmd/' | tr '\n' ' ')" "client-session-changed[0] cmd client-session-changed[1] check client-session-changed[2] seen client-session-changed[3] snapshot "
# The tree: its format in @tree_format (tmux/order opens it again the same
# way), no keys of lines; S-Up/S-Down and K/J reorder sessions in the tree.
has "prefix s: the tree of the format @tree_format, without the preview (v shows it)" "$(tmux -L "$socket" list-keys -T prefix s)" 'choose-tree -NZs -F "#{E:@tree_format}"'
has "prefix s: the tree without keys of lines" "$(tmux -L "$socket" list-keys -T prefix s)" "-K ''"
# Nothing runs before the tree opens: the width of the column of names is
# counted by the hooks of sessions.
[[ "$(tmux -L "$socket" list-keys -T prefix s)" != *run-shell* ]] || { echo "prefix s runs a process before the tree: $(tmux -L "$socket" list-keys -T prefix s)" >&2; exit 1; }
# prefix A: the same tree, only the windows of agents, every session open;
# prefix a: to the agent that waits longest.
has "prefix A: the tree with the sessions open" "$(tmux -L "$socket" list-keys -T prefix A)" 'choose-tree -NZw'
has "prefix A: the filter of agents" "$(tmux -L "$socket" list-keys -T prefix A)" '-f "#{E:@tree_agent}"'
has "prefix a: to the agent that waits longest" "$(tmux -L "$socket" list-keys -T prefix a)" 'attention next -t #{window_id}'
for event in session-created session-renamed session-closed; do
  has "the width of names in the tree: the hook $event" "$(tmux -L "$socket" show-hooks -g "$event")" "order width"
done
has "tmux/order opens the tree as prefix s does" "$(cat "$here/order")" "choose-tree -t \$pane -NZs -K '' -F '#{E:@tree_format}'"
for key in S-Up K S-Down J; do
  has "$key: in the tree the order of sessions, elsewhere the key itself" "$(tmux -L "$socket" list-keys -T root "$key")" "tmux/order"
done
# The Russian layout: the same key, the same command (tmux/ru-keys runs
# from tmux.conf through run-shell, so give it a moment).
for _ in 1 2 3 4 5 6 7 8 9 10; do tmux -L "$socket" list-keys -T prefix ы 2>/dev/null | grep -q . && break; sleep 0.3; done
for key in ы а п ш е; do   # s f g i t
  [[ "$(tmux -L "$socket" list-keys -T prefix "$key" 2>/dev/null)" == *"-T prefix $key "* ]] || { echo "no prefix $key" >&2; exit 1; }
done
[[ "$(tmux -L "$socket" list-keys -T prefix ы)" == *choose-tree* ]] || { echo "prefix ы is not the tree" >&2; exit 1; }
[[ "$(tmux -L "$socket" list-keys -T prefix п)" == *lazygit* ]] || { echo "prefix п is not lazygit" >&2; exit 1; }
[[ "$(tmux -L "$socket" list-keys -T copy-mode-vi н)" == *copy-pipe* ]] || { echo "copy mode: н is not y" >&2; exit 1; }
# In the root table only Alt-letter: a plain letter there is typing.
if tmux -L "$socket" list-keys -T root ы 2>/dev/null | grep -q .; then echo "a plain letter is bound in the root table" >&2; exit 1; fi
tmux -L "$socket" kill-server
echo "TMUX_CONF_OK"

step "git segment of the status bar"
status="$here/git-status.sh"
repo="$work/repo"
mkdir -p "$repo"
git -C "$repo" init -q -b main
echo 'package main' > "$repo/main.go"
git -C "$repo" add -A
commit "$repo"
same "clean"            "$("$status" --plain "$repo")" "main"
echo '// change' >> "$repo/main.go"
same "unstaged"         "$("$status" --plain "$repo")" "main*"
git -C "$repo" add -A
same "staged"           "$("$status" --plain "$repo")" "main+"
echo '// more' >> "$repo/main.go"
same "both"             "$("$status" --plain "$repo")" "main*+"
git -C "$repo" add -A
commit "$repo" second
same "clean again"      "$("$status" --plain "$repo")" "main"
same "outside git"      "$("$status" --plain "$work")" ""
same "missing dir"      "$("$status" --plain "$work/nowhere")" ""

# A linked worktree (dev -b): @branch.
git -C "$repo" worktree add -q -b task "$work/wt" >/dev/null 2>&1
same "worktree"         "$("$status" --plain "$work/wt")" "@task"
echo 'x' > "$work/wt/new.go"
same "worktree, untracked files are not changes" "$("$status" --plain "$work/wt")" "@task"

# Ahead of and behind the upstream.
git clone -q --bare "$repo" "$work/remote.git"
git -C "$repo" remote add origin "$work/remote.git"
git -C "$repo" fetch -q origin
git -C "$repo" branch -q -u origin/main main
same "in sync"          "$("$status" --plain "$repo")" "main"
commit "$repo" third
same "ahead"            "$("$status" --plain "$repo")" "main ↑1"
git -C "$repo" reset -q --hard HEAD~2
same "behind"           "$("$status" --plain "$repo")" "main ↓1"
git -C "$repo" checkout -q --detach origin/main
sha="$(git -C "$repo" rev-parse --short HEAD)"
same "detached"         "$("$status" --plain "$repo")" "$sha"
git -C "$repo" checkout -q main

# tmux styles in the real output; the cache answers within its ttl.
styled="$("$status" "$repo")"
[[ "$styled" == '#[fg=#a6adc8]main'*'#[default] ' ]] || { echo "styled: $styled" >&2; exit 1; }
styled="$("$status" "$work/wt")"
[[ "$styled" == '#[fg=#b4befe]@task#[default] ' ]] || { echo "styled worktree: $styled" >&2; exit 1; }
export TMPDIR="$work/tmp" GIT_STATUS_TTL=60
mkdir -p "$TMPDIR"
same "first answer"     "$("$status" --plain "$repo")" "main ↓1"
echo '// late' >> "$repo/main.go"
same "cached answer"    "$("$status" --plain "$repo")" "main ↓1"
same "fresh answer"     "$(GIT_STATUS_TTL=0 "$status" --plain "$repo")" "main* ↓1"
[[ -n "$(ls "$TMPDIR"/dev-git-status-*/ 2>/dev/null)" ]] || { echo "no cache files" >&2; exit 1; }
# The cache lives only in a directory of our own: with no TMPDIR it is the
# shared /tmp, where another user could have made the directory first, or
# a link to a foreign one. Not ours: no cache, the same answer.
same "the own directory of the cache: for its owner only" "$(stat -f %Lp "$TMPDIR/dev-git-status-$UID")" "700"
mkdir -p "$work/shared" "$work/foreign"
ln -s "$work/foreign" "$work/shared/dev-git-status-$UID"
same "a foreign directory of the cache: the answer all the same" "$(TMPDIR="$work/shared" "$status" --plain "$repo")" "main* ↓1"
same "a foreign directory of the cache: nothing written into it" "$(ls -A "$work/foreign")" ""
echo "GIT_STATUS_OK"

step "git viewer (prefix G)"
view="$here/gitview"
vrepo="$work/view"
mkdir -p "$vrepo"
git -C "$vrepo" init -q -b main
printf 'package main\n\nfunc main() {}\n' > "$vrepo/main.go"
echo '# view' > "$vrepo/README.md"
git -C "$vrepo" add -A
commit "$vrepo" first
printf 'package main\n\nfunc main() {\n\tprintln("hi")\n}\n' > "$vrepo/main.go"
echo 'new' > "$vrepo/new.txt"
git -C "$vrepo" add new.txt
echo 'notes' > "$vrepo/notes.txt"
strip() { sed $'s/\e\\[[0-9;]*m//g'; }
# $1: what; $2: text; $3: needle.
cd "$vrepo"
same "changes" "$("$view" --list changes | strip)" \
  "$(printf 'file\t M  main.go\tmain.go\nfile\tA   new.txt\tnew.txt\nfile\t??  notes.txt\tnotes.txt')"
same "staged" "$("$view" --list staged | strip)" "$(printf 'file\tA   new.txt\tnew.txt')"
log="$("$view" --list log | strip)"
[[ "$log" =~ ^commit$'\t'[0-9a-f]+\ first\ \ fixture,\ .*$'\t'[0-9a-f]+$ ]] || { echo "log: $log" >&2; exit 1; }
same "branch without origin" "$("$view" --list branch | strip)" "$(printf 'none\tнет коммитов сверх main\t-')"
git clone -q --bare "$vrepo" "$work/view-remote.git"
git -C "$vrepo" remote add origin "$work/view-remote.git"
git -C "$vrepo" fetch -q origin
git -C "$vrepo" remote set-head origin -a >/dev/null
same "branch in sync" "$("$view" --list branch | strip)" "$(printf 'none\tнет коммитов сверх origin/HEAD\t-')"
git -C "$vrepo" add main.go
commit "$vrepo" second
branch="$("$view" --list branch | strip)"
[[ "$branch" =~ ^commit$'\t'[0-9a-f]+\ second ]] && [[ "$(printf '%s\n' "$branch" | wc -l | tr -d ' ')" == 1 ]] ||
  { echo "branch: $branch" >&2; exit 1; }
git -C "$vrepo" reset -q --soft HEAD~1
git -C "$vrepo" restore -q --staged main.go

export FZF_PREVIEW_COLUMNS=100 COLUMNS=100
has "delta preview of a file"   "$(FZF_PROMPT='changes · delta › ' "$view" --preview file main.go | strip)" 'println("hi")'
has "difft preview of a file"   "$(FZF_PROMPT='changes · difft › ' "$view" --preview file main.go | strip)" 'println("hi")'
has "difft names the language"  "$(FZF_PROMPT='changes · difft › ' "$view" --preview file main.go | strip)" 'main.go --- Go'
has "git preview of a file"     "$(FZF_PROMPT='changes · git › ' "$view" --preview file main.go | strip)" '+	println("hi")'
has "untracked file, delta"     "$(FZF_PROMPT='changes · delta › ' "$view" --preview file notes.txt | strip)" 'notes'
has "untracked file, difft"     "$(FZF_PROMPT='changes · difft › ' "$view" --preview file notes.txt | strip)" 'notes'
has "untracked file, git"       "$(FZF_PROMPT='changes · git › ' "$view" --preview file notes.txt | strip)" '+notes'
has "staged file"               "$(FZF_PROMPT='staged · delta › ' "$view" --preview file new.txt | strip)" 'new.txt'
sha="$(git -C "$vrepo" rev-parse --short HEAD)"
has "commit, delta"             "$(FZF_PROMPT='log · delta › ' "$view" --preview commit "$sha" | strip)" 'first'
has "commit, difft"             "$(FZF_PROMPT='log · difft › ' "$view" --preview commit "$sha" | strip)" 'README.md --- Text'
has "commit, git"               "$(FZF_PROMPT='log · git › ' "$view" --preview commit "$sha" | strip)" '+# view'
same "nothing to show"          "$(FZF_PROMPT='branch · git › ' "$view" --preview none - | strip)" 'нечего показывать'
same "a wrong prompt falls back" "$(FZF_PROMPT='?' "$view" --cycle mode)" "change-prompt(staged · delta › )+reload($view --list staged)+first"
same "next mode"                "$(FZF_PROMPT='branch · git › ' "$view" --cycle mode)" "change-prompt(changes · git › )+reload($view --list changes)+first"
same "next renderer"            "$(FZF_PROMPT='log · git › ' "$view" --cycle renderer)" 'change-prompt(log · delta › )+refresh-preview'
export GITVIEW_PAGER=cat
has "whole file, delta"         "$(FZF_PROMPT='changes · delta › ' "$view" --open file main.go | strip)" 'println("hi")'
has "whole file, difft"         "$(FZF_PROMPT='changes · difft › ' "$view" --open file main.go | strip)" 'println("hi")'
has "whole commit, git"         "$(FZF_PROMPT='log · git › ' "$view" --open commit "$sha" | strip)" 'first'
unset GITVIEW_PAGER FZF_PREVIEW_COLUMNS
cd "$work"
if "$view" "$work" >/dev/null 2>&1; then
  echo "gitview opened outside a repository" >&2
  exit 1
fi
echo "GITVIEW_OK"

step "documentation (prefix i): rpc requests"
docs="$here/docs"
drepo="$work/docs-project"
mkdir -p "$drepo/api/order/v1" "$drepo/cmd/app"
printf 'module example.com/docsfix\n\ngo 1.23\n' > "$drepo/go.mod"
echo '# docs fixture' > "$drepo/README.md"
cat > "$drepo/cmd/app/main.go" <<'EOF_DOCS_MAIN'
package main

import (
	"google.golang.org/grpc"
	"google.golang.org/grpc/reflection"
)

func main() {
	server := grpc.NewServer()
	reflection.Register(server)
}
EOF_DOCS_MAIN
cat > "$drepo/api/order/v1/order.proto" <<'EOF_DOCS_PROTO'
syntax = "proto3";

package order.v1;

// OrderService manages orders.
service OrderService {
  // CreateOrder places an order.
  rpc CreateOrder(CreateOrderRequest) returns (CreateOrderResponse);
  rpc GetOrder (GetOrderRequest) returns (Order);
}

message CreateOrderRequest {
  int64 user_id = 1;
  repeated string tags = 2;
}

message CreateOrderResponse { Order order = 1; }
message GetOrderRequest { int64 id = 1; }
message Order { int64 id = 1; }
EOF_DOCS_PROTO
git -C "$drepo" init -q -b main
cd "$drepo"
listed="$("$docs" --list)"
has "the contract is listed" "$listed" "$(printf 'api\tapi/order/v1/order.proto\tapi\tapi/order/v1/order.proto')"
has "an rpc is listed"       "$listed" "$(printf 'rpc\tOrderService/CreateOrder api/order/v1/order.proto\trpc\tapi/order/v1/order.proto\tOrderService\tCreateOrder')"
has "the second rpc too"     "$listed" "$(printf 'rpc\tOrderService/GetOrder api/order/v1/order.proto\trpc\tapi/order/v1/order.proto\tOrderService\tGetOrder')"
preview="$("$docs" --preview rpc api/order/v1/order.proto OrderService CreateOrder | strip)"
has "the rpc with its comment" "$preview" '// CreateOrder places an order.'
has "the request message"      "$preview" 'repeated string tags = 2;'
has "the command"              "$preview" "grpcurl -plaintext -d '{\"user_id\": 0, \"tags\": [\"\"]}' localhost:8080 order.v1.OrderService/CreateOrder"
same "copy" "$(DOCS_CLIPBOARD=cat "$docs" --copy rpc api/order/v1/order.proto OrderService GetOrder)" \
  "grpcurl -plaintext -d '{\"id\": 0}' localhost:8080 order.v1.OrderService/GetOrder"
# Enter on an rpc: the command typed into a new rpc window of the session.
tmux -f /dev/null new-session -d -s shop -n editor -c "$drepo" -x 160 -y 40
"$docs" --open rpc api/order/v1/order.proto OrderService CreateOrder
same "rpc window" "$(tmux list-windows -t shop -F '#W' | tr '\n' ' ')" "editor rpc "
same "the rpc window is shown" "$(tmux display-message -p -t shop '#W')" "rpc"
for _ in 1 2 3 4 5 6 7 8 9 10; do
  pane="$(tmux capture-pane -p -t shop:rpc | tr -d '\n')"
  [[ "$pane" == *"order.v1.OrderService/CreateOrder"* ]] && break
  sleep 0.5
done
has "the command is typed, not run" "$pane" "grpcurl -plaintext -d '{\"user_id\": 0, \"tags\": [\"\"]}' localhost:8080 order.v1.OrderService/CreateOrder"
"$docs" --open rpc api/order/v1/order.proto OrderService GetOrder
same "the same window again" "$(tmux list-windows -t shop -F '#W' | tr '\n' ' ')" "editor rpc "
tmux kill-server
# Enter on a document (two arguments, not the four of an rpc): the file in
# a read-only nvim. (Under no_unset the missing $4 and $5 once stopped the
# script and Enter did nothing.)
mkdir -p "$work/stub"
printf '#!/bin/sh\nprintf "%%s\\n" "$@" > "%s/nvim.args"\n' "$work" > "$work/stub/nvim"
chmod +x "$work/stub/nvim"
echo '# shop' > "$drepo/README.md"
PATH="$work/stub:$PATH" "$docs" --open md README.md
has "a document opens for reading" "$(tr '\n' ' ' < "$work/nvim.args")" "-R "
has "the document itself" "$(tail -n 1 "$work/nvim.args")" "README.md"
cd "$work"
echo "DOCS_OK"

step "dev: sets of projects, snapshot and restore"
dev="$here/dev"
projects="$here/projects"
export DEV_SETS="$work/sets" DEV_LAYOUTS="$work/layouts" DEV_PROJECT_ROOTS="$work/roots"
mkdir -p "$work/proj" "$work/other" "$work/layouts" "$work/roots/proj" "$work/roots/spare"
printf 'module example.com/proj\n\ngo 1.23\n' > "$work/proj/go.mod"
git -C "$work/proj" init -q -b main
git -C "$work/proj" add -A
commit "$work/proj" init
# A layout without nvim: the windows are enough for the checks.
printf "win editor\nwin server 'echo server'\nwin tests\n" > "$work/layouts/proj.zsh"
other="$(cd "$work/other" && pwd -P)"
work_real="$(cd "$work" && pwd -P)"
snapshot="$work/state/dev/sessions"
state_of() { awk -F'\t' -v s="$1" '$1 == "session" && $2 == s { print $9 }' "$snapshot"; }
tmux -f /dev/null new-session -d -s seed -c "$work" -x 120 -y 30
same "dev -d" "$(cd "$work/proj" && "$dev" -d)" "proj"
same "layout windows" "$(tmux list-windows -t '=proj' -F '#W' | tr '\n' ' ')" "editor server tests "
# No layout file: the windows by default, shell the last one (no git window).
mkdir -p "$work/auto"
printf 'module example.com/auto\n\ngo 1.23\n' > "$work/auto/go.mod"
same "dev -d without a layout" "$(cd "$work/auto" && "$dev" -d)" "auto"
same "default windows, no git window" "$(tmux list-windows -t '=auto' -F '#W' | tr '\n' ' ')" "editor server tests infra shell "
tmux kill-session -t '=auto'
# A folder of several projects: one session of the folder itself, the same
# windows, none per project; per-project windows only when named.
mkdir -p "$work/many/api" "$work/many/web"
printf 'module example.com/api\n\ngo 1.23\n' > "$work/many/api/go.mod"
printf '{}\n' > "$work/many/web/package.json"
same "dev -d in a folder of projects" "$(cd "$work/many" && "$dev" -d)" "many"
same "windows of the folder, none per project" "$(tmux list-windows -t '=many' -F '#W' | tr '\n' ' ')" "editor server tests infra shell "
same "the folder is the root" "$(tmux show -t '=many:' -qv @dev_root)" "$work/many"
tmux kill-session -t '=many'
same "dev -d with projects named" "$(cd "$work/many" && "$dev" -d api web)" "many"
same "windows per named project" "$(tmux list-windows -t '=many' -F '#W' | tr '\n' ' ')" "api/editor api/server api/tests web/editor web/server web/tests infra shell "
tmux kill-session -t '=many'
tmux new-window -d -t '=proj:' -n extra -c "$work/other"
tmux split-window -d -t '=proj:extra' -c "$work"
tmux select-window -t '=proj:tests'
"$dev" -s >/dev/null
[[ -f "$snapshot" ]] || { echo "no snapshot at $snapshot" >&2; exit 1; }
# dev keeps the root as typed ($work/proj); tmux reports real paths for panes.
has "the session with its root" "$(cat "$snapshot")" "$(printf 'session\tproj\t%s\tproj\t\t\t' "$work/proj")"
has "the extra window" "$(cat "$snapshot")" "$(printf 'window\tproj\t3\textra\t')"
has "a pane with its directory" "$(cat "$snapshot")" "$(printf 'pane\tproj\t3\t0\t%s\t' "$other")"
same "the active window is recorded" "$(awk -F'\t' '$1 == "session" && $2 == "proj" { print $8 }' "$snapshot")" "tests"
same "an open session is live" "$(state_of proj)" "live"
same "dev -W" "$(grep -v '^#' <("$dev" -W team >/dev/null; cat "$work/sets/team"))" "$work/proj"

# Without a server the snapshot stays; the first snapshot of a new server
# carries the sessions of the old one over as kept.
tmux kill-server
same "no server: the snapshot is kept" "$("$dev" -s 2>&1 || true)" "dev: нет сессий tmux — снимок не изменён"
same "still live in the file" "$(state_of proj)" "live"
tmux -f /dev/null new-session -d -s seed -c "$work" -x 120 -y 30
"$dev" -s >/dev/null
same "a new server: the old session is kept" "$(state_of proj)" "kept"
has "with its windows" "$(cat "$snapshot")" "$(printf 'window\tproj\t3\textra\t')"
# The own order of sessions (prefix s, tmux/order): proj before seed,
# though seed is open first; dev -r lines them up after restoring.
printf 'proj\nseed\n' > "$work/state/dev/order"
has "dev -r" "$("$dev" -d -r)" "восстановлено: proj"
same "dev -r: the sessions in their own order" "$(tmux list-sessions -O index -F '#{session_name}' | tr '\n' ' ')" "proj seed "
"$dev" -s >/dev/null
same "the snapshot in the order of the tree" "$(awk -F'\t' '$1 == "session" { print $2 }' "$snapshot" | tr '\n' ' ')" "proj seed "
rm -f "$work/state/dev/order"
same "windows of the layout and the extra one" "$(tmux list-windows -t '=proj' -F '#W' | tr '\n' ' ')" "editor server tests extra "
same "panes of the extra window in their directories" "$(tmux list-panes -t '=proj:extra' -F '#{pane_current_path}' | tr '\n' ' ')" "$other $work_real "
same "the active window again" "$(tmux display-message -p -t '=proj:' '#{window_name}')" "tests"
# The command of the layout is typed once and waits for Enter. Typed before
# zsh is up, it is echoed by the terminal too ("echo server%" above the
# prompt), so the prompt line (the last one) is what counts.
for _ in 1 2 3 4 5 6 7 8 9 10; do
  prompt_line="$(tmux capture-pane -p -t '=proj:server' | grep -v '^$' | tail -n 1)"
  [[ "$prompt_line" == *"echo server"* ]] && break
  sleep 0.2
done
same "a typed command of the layout, once on the prompt line ($prompt_line)" "$(grep -o 'echo server' <<< "$prompt_line" | wc -l | tr -d ' ')" "1"
has "nothing to restore twice" "$("$dev" -d -r)" "proj (уже открыта)"
"$dev" -s >/dev/null
same "restored: live again" "$(state_of proj)" "live"

# Closed on the same server: dropped from the snapshot. A kept session of
# the previous server survives the snapshots of this one.
tmux kill-session -t '=proj'
"$dev" -s >/dev/null
same "a closed session is forgotten" "$(state_of proj)" ""
printf 'server\t1\nsession\tproj\t%s\tproj\t\t\t\ttests\tlive\nwindow\tproj\t0\teditor\t\t1\npane\tproj\t0\t0\t%s\tzsh\t1\n' "$work/proj" "$work/proj" > "$snapshot"
"$dev" -s >/dev/null
same "from the previous server: kept" "$(state_of proj)" "kept"
"$dev" -s >/dev/null
same "and kept through the next snapshot" "$(state_of proj)" "kept"
# A saved session whose directory is gone is skipped, the others come back.
printf 'session\tgone\t%s/gone\tgone\t\t\t\teditor\tkept\nwindow\tgone\t0\teditor\t\t1\npane\tgone\t0\t0\t%s/gone\tzsh\t1\n' "$work" "$work" >> "$snapshot"
restored="$("$dev" -d -r 2>&1)"
has "gone directory skipped" "$restored" "gone (нет каталога"
has "proj restored anyway" "$restored" "восстановлено: proj"
same "dev -r by name, already open" "$("$dev" -d -r proj)" "пропущено: proj (уже открыта)"

# prefix f: a saved session is listed as ○ instead of its directory, with
# a preview from the snapshot.
tmux kill-session -t '=proj'
listed="$("$projects" --list)"
has "saved session listed" "$listed" "$(printf 'saved\t○ proj\tproj')"
[[ "$listed" != *"roots/proj"* ]] || { echo "the directory of a saved session is listed twice" >&2; exit 1; }
has "spare directory listed" "$listed" "roots/spare"
has "saved preview: windows" "$("$projects" --preview saved proj)" "0 editor"
has "saved preview: directories" "$("$projects" --preview saved proj)" "$work/proj"

# Sets: dev -w opens every project, -d only prints the sessions.
same "dev -w (list)" "$("$dev" -w | tr '\n' ' ')" "team:   $work/proj "
same "dev -d -w" "$("$dev" -d -w team)" "proj"
tmux has-session -t '=proj'
if "$dev" -w nowhere 2>/dev/null; then echo "an unknown set opened" >&2; exit 1; fi
# dev -c writes the plate of a problem only when it changes: every write of
# an option redraws tmux, and the check runs at each entering of a session.
tmux new-session -d -s calm -c "$work/other"
tmux set -t '=calm:' @dev_root "$work/other"
sleep 0.5
tmux set-hook -g after-set-option 'set -gF @writes "#{e|+:#{?@writes,#{@writes},0},1}"'
tmux set -g @writes 0
"$dev" -c -q calm
same "dev -c: no problem, no plate, nothing written" "$(( $(tmux show -gv @writes) - 1 ))" "0"
tmux set -t '=calm:' @dev_warn 'old news'
tmux set -g @writes 0
"$dev" -c -q calm
same "dev -c: a stale plate goes, one write" "$(( $(tmux show -gv @writes) - 1 )):$(tmux show -t '=calm:' -qv @dev_warn)" "1:"
tmux set-hook -gu after-set-option
tmux kill-server
unset DEV_SETS DEV_LAYOUTS DEV_PROJECT_ROOTS
echo "DEV_SESSIONS_OK"

step "attention: an agent waiting for you (prefix s, status bar)"
attention="$here/attention"
tmux -L "$socket" kill-server 2>/dev/null || true
tmux -L "$socket" -f "$here/tmux.conf" new-session -d -s shop -n editor -x 120 -y 24 -c "$work"
for w in server tests; do tmux -L "$socket" new-window -d -t shop -n "$w" -c "$work"; done
tmux -L "$socket" new-session -d -s billing -n editor -x 120 -y 24 -c "$work"
tmux -L "$socket" new-window -d -t billing -n tests -c "$work"
asock="$(tmux -L "$socket" display -p '#{socket_path}')"
pane_of() { tmux -L "$socket" display -p -t "$1" '#{pane_id}'; }
# The hook runs inside the pane: $TMUX_PANE names the window; outside tmux nothing happens.
TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:tests)" "$attention" wait
TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:editor)" "$attention" done
TMUX="$asock,0,0" TMUX_PANE="$(pane_of billing:tests)" "$attention" wait
same "marks on the windows" "$(TMUX="$asock,0,0" "$attention" list | sort | tr '\t\n' ' ;')" "billing tests wait;shop editor done;shop tests wait;"
( unset TMUX TMUX_PANE; "$attention" wait; ) && echo "  outside tmux: quiet"
# The counter of waiting windows is a format: no process, it changes in the
# redraw of the mark itself; attention status prints nothing.
same "the counter of waiting windows" "$(tmux -L "$socket" display -p -t shop:editor '#{E:@status_waiting}')" "#[fg=#1e1e2e,bg=#f9e2af,bold] ? 2 #[default] "
same "attention status prints nothing" "$(TMUX="$asock,0,0" "$attention" status)" ""
# The plate of the view (prefix S) is a format too: while its session is.
tmux -L "$socket" new-session -d -s view -x 120 -y 24 -c "$work"
same "the plate of the view while it is open" "$(tmux -L "$socket" display -p -t shop:editor '#{E:@status_view}')" "#[fg=#1e1e2e,bg=#89b4fa,bold] view #[default] "
tmux -L "$socket" kill-session -t view
same "the plate of the view goes with it" "$(tmux -L "$socket" display -p -t shop:editor '#{E:@status_view}')" ""
# What needs a process is one job: one line; the plate of a problem of the
# project in it is a format of @dev_warn, so tmux shows it at once with the
# option.
job="$(TMUX="$asock,0,0" "$here/status-right" "$work")"
[[ "$job" != *$'\n'* ]] || { echo "tmux/status-right printed more than one line: $job" >&2; exit 1; }
tmux -L "$socket" set -t shop @dev_warn 'GOPROXY недоступен'
has "the job: the plate of the problem of the project" "$(tmux -L "$socket" display -p -t shop:editor "$job")" "⚠ GOPROXY недоступен"
tmux -L "$socket" set -t shop -u @dev_warn
[[ "$(tmux -L "$socket" display -p -t shop:editor "$job")" != *"⚠ GOPROXY"* ]] || { echo "the job: a plate without a problem" >&2; exit 1; }
has "the status bar: ? at the waiting window" "$(tmux -L "$socket" display -p -t shop:editor '#{W:#{E:window-status-format}}')" 'tests#[fg=#f9e2af,bold] ?'
has "the status bar: ✓ at the finished one" "$(tmux -L "$socket" display -p -t shop:editor '#{W:#{E:window-status-format}}')" 'editor#[fg=#a6e3a1] ✓'
has "status-right counts the waiting windows" "$(tmux -L "$socket" show -gv status-right)" '#{E:@status_waiting}'
tree="$(tmux -L "$socket" show -gv @tree_format)"
has "prefix s is the tree with the marks" "$(tmux -L "$socket" list-keys -T prefix s)" 'choose-tree -NZs -F "#{E:@tree_format}"'
has "the session line lists the waiting windows" "$tree" '#{W:#{?#{==:#{@attention},wait}'
same "the session line rendered" "$(tmux -L "$socket" display -p -t shop:editor '#{W:#{?#{==:#{@attention},wait},? #{window_name} ,}}#{W:#{?#{==:#{@attention},done},✓ #{window_name} ,}}')" "? tests ✓ editor "
# The column of window counts follows the longest session name, however
# long: the tree is opened by a real client (nested in an outer server) and
# read off the screen: "+ name:" (no keys of lines), a space, the count in 2 columns.
long=a-very-long-project-name@TASK-12345
tmux -L "$socket" new-session -d -s "$long" -x 120 -y 24 -c "$work"
tmux -L verify-outer -f /dev/null new-session -d -x 120 -y 24 "TMUX= tmux -L $socket attach -t $long"
sleep 1
tmux -L verify-outer send-keys C-b s
tree_screen=""
for _ in 1 2 3 4 5 6 7 8 9 10; do
  tree_screen="$(tmux -L verify-outer capture-pane -p)"
  [[ "$tree_screen" == *"$long:"* ]] && break
  sleep 0.2
done
has "the tree is open" "$tree_screen" "$long:"
columns="$(printf '%s\n' "$tree_screen" | awk '/^[+-] [^ ]/ { print index($0, " windows") }' | sort -u | tr '\n' ' ')"
same "the window counts in one column, after the longest name ($long)" "$columns" "$(( 2 + ${#long} + 1 + 1 + 2 + 1 )) "
tmux -L verify-outer kill-server
tmux -L "$socket" kill-session -t "$long"
# The width follows the sessions (their hooks, in the background): a closed
# long name gives its place back, a renamed one takes it.
for _ in $(seq 1 30); do [[ "$(tmux -L "$socket" show -gv @tree_name_width)" == 7 ]] && break; sleep 0.1; done
same "the width of names after the long session closed (billing)" "$(tmux -L "$socket" show -gv @tree_name_width)" "7"
tmux -L "$socket" rename-session -t billing billing-and-more
for _ in $(seq 1 30); do [[ "$(tmux -L "$socket" show -gv @tree_name_width)" == 16 ]] && break; sleep 0.1; done
same "the width of names after a rename" "$(tmux -L "$socket" show -gv @tree_name_width)" "16"
tmux -L "$socket" rename-session -t billing-and-more billing
# Entering a window: done is seen and goes, wait stays until the agent answers.
tmux -L "$socket" select-window -t shop:tests
sleep 0.5
tmux -L "$socket" select-window -t shop:editor
sleep 0.7
same "done gone on entering, wait kept" "$(TMUX="$asock,0,0" "$attention" list | sort | tr '\t\n' ' ;')" "billing tests wait;shop tests wait;"
TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:tests)" "$attention" busy
TMUX="$asock,0,0" TMUX_PANE="$(pane_of billing:tests)" "$attention" clear
same "busy and clear" "$(TMUX="$asock,0,0" "$attention" list | tr '\t\n' ' ;')" "shop tests busy;"
has "the status bar: ⋯ at the working window" "$(tmux -L "$socket" display -p -t shop:editor '#{W:#{E:window-status-format}}')" 'tests#[fg=#89b4fa] ⋯'
TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:editor)" "$attention" busy
same "the current window: no ⋯ (the agent is in sight there), only ?" "$(tmux -L "$socket" display -p -t shop:editor '#{E:window-status-current-format}' | grep -c '⋯')" "0"
has "the tree: the window line says it works (or with what tool)" "$tree" '#{?#{==:#{@attention},busy},#[fg=#89b4fa]⋯ #[fg=#a6adc8]#{p42:#{?@agent_tool,#{=/40/…:@agent_tool},работает}}'
has "the tree: the session line lists the working windows" "$tree" '#{W:#{?#{==:#{@attention},busy},#[fg=#89b4fa]⋯ '
same "the session line rendered with a working window" "$(tmux -L "$socket" display -p -t shop:editor '#{W:#{?#{==:#{@attention},busy},⋯ #{window_name} ,}}')" "⋯ editor ⋯ tests "
TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:editor)" "$attention" clear
same "no counter without waiting windows" "$(tmux -L "$socket" display -p -t shop:editor '#{E:@status_waiting}')" ""
# done at the window in sight (a client with the focus shows it) is no news:
# no ✓ there; without the focus it is; the focus back marks it seen. The
# client is real, nested in an outer server; the focus comes as the
# terminal sends it (ESC [ I / ESC [ O, focus-events on).
tmux -L verify-outer -f /dev/null new-session -d -x 120 -y 24 "TMUX= tmux -L $socket attach -t shop"
sleep 1
tmux -L "$socket" select-window -t shop:server
tmux -L verify-outer send-keys -l $'\e[I'
sleep 0.5
has "the client has the focus" "$(tmux -L "$socket" list-clients -F '#{client_flags}')" "focused"
TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:server)" "$attention" done
TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:tests)" "$attention" done
same "done: none at the window in sight, ✓ at the other" "$(TMUX="$asock,0,0" "$attention" list | sort | tr '\t\n' ' ;')" "shop tests done;"
tmux -L verify-outer send-keys -l $'\e[O'
sleep 0.5
TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:server)" "$attention" done
same "done without the focus: ✓" "$(TMUX="$asock,0,0" "$attention" list | sort | tr '\t\n' ' ;')" "shop server done;shop tests done;"
tmux -L verify-outer send-keys -l $'\e[I'
sleep 0.7
same "the focus back: ✓ of the window in sight seen" "$(TMUX="$asock,0,0" "$attention" list | sort | tr '\t\n' ' ;')" "shop tests done;"
# Tokens: -i reads the JSON of the hook, the context of the last answer of
# the main agent (not a subagent) is read off the transcript in the
# background. A # and a space in the path survive run-shell.
transcript="$work/my #1 session.jsonl"
cat > "$transcript" <<'JSONL'
{"type":"user","message":{"content":"how is usage counted"}}
{"type":"assistant","isSidechain":false,"message":{"usage":{"input_tokens":2,"cache_creation_input_tokens":1318,"cache_read_input_tokens":96974,"output_tokens":213}}}
{"type":"assistant","isSidechain":true,"message":{"usage":{"input_tokens":5,"cache_read_input_tokens":500000}}}
{"type":"user","message":{"content":"a tool result that says \"usage\" too"}}
{"type":"assistant","isSidechain":false,"message":{"usage":{"input_tok
JSONL
jq -n --arg t "$transcript" '{hook_event_name: "PostToolUse", transcript_path: $t}' |
  TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:tests)" "$attention" busy -i -a claude
for _ in 1 2 3 4 5 6 7 8 9 10; do [[ "$(tmux -L "$socket" show -wv -t shop:tests @agent_tokens 2>/dev/null)" == 98k ]] && break; sleep 0.2; done
same "tokens of the context: 2 + 1318 + 96974" "$(tmux -L "$socket" show -wv -t shop:tests @agent_tokens 2>/dev/null)" "98k"
same "and the state as usual, the agent named" "$(tmux -L "$socket" display -p -t shop:tests '#{@attention} #{@agent}')" "busy claude"
# Codex: event_msg token_count, input_tokens of the last request (the cache
# is a part of them); an event without info later does not reset it.
rollout="$work/rollout-2026-01-01T00-00-00-0001.jsonl"
cat > "$rollout" <<'JSONL'
{"type":"session_meta","payload":{"id":"0001","cwd":"/tmp/proj"}}
{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":500000,"cached_input_tokens":480000,"output_tokens":9000,"total_tokens":509000},"last_token_usage":{"input_tokens":61234,"cached_input_tokens":60000,"output_tokens":300,"total_tokens":61534},"model_context_window":272000}}}
{"type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"usage"}]}}
{"type":"event_msg","payload":{"type":"token_count","info":null}}
JSONL
jq -n --arg t "$rollout" '{hook_event_name: "Stop", transcript_path: $t, model: "gpt-5"}' |
  TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:editor)" "$attention" done -i -a codex
for _ in 1 2 3 4 5 6 7 8 9 10; do [[ "$(tmux -L "$socket" show -wv -t shop:editor @agent_tokens 2>/dev/null)" == 61k ]] && break; sleep 0.2; done
same "codex: tokens of the last request" "$(tmux -L "$socket" display -p -t shop:editor '#{@agent} #{@agent_tokens}')" "codex 61k"
# The answer reaches the transcript after the hook (Stop: about a second
# later): the count is taken again.
late="$work/late.jsonl"
printf '{"type":"user","message":{"content":"hi"}}\n' > "$late"
jq -n --arg t "$late" '{hook_event_name: "Stop", transcript_path: $t}' |
  TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:server)" "$attention" done -i
sleep 0.5
printf '{"type":"assistant","message":{"usage":{"input_tokens":4200}}}\n' >> "$late"
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do [[ "$(tmux -L "$socket" show -wv -t shop:server @agent_tokens 2>/dev/null)" == 4k ]] && break; sleep 0.2; done
same "an answer written after the hook is counted" "$(tmux -L "$socket" show -wv -t shop:server @agent_tokens 2>/dev/null)" "4k"
# One counter per window: tool calls come in tens a turn, and a burst of
# hooks runs one count over the journal at a time; the last answer wins.
burst="$work/burst.jsonl"
: > "$burst"
most=0
for i in 1 2 3 4 5 6; do
  printf '{"type":"assistant","isSidechain":false,"message":{"usage":{"input_tokens":%d}}}\n' $(( i * 1000 )) >> "$burst"
  jq -n --arg t "$burst" '{hook_event_name: "PreToolUse", transcript_path: $t, tool_name: "Bash", tool_input: {command: "true"}}' |
    TMUX="$asock,0,0" TMUX_PANE="$(pane_of billing:editor)" "$attention" busy -i -a claude
  sleep 0.1
  now_counting="$(pgrep -f "attention tokens -t .* $burst" | wc -l | tr -d ' ')"
  if (( now_counting > most )); then most=$now_counting; fi
done
same "a burst of hooks: counters of one window at once" "$most" "1"
for _ in $(seq 1 30); do [[ "$(tmux -L "$socket" show -wv -t billing:editor @agent_tokens 2>/dev/null)" == 6k ]] && break; sleep 0.2; done
same "a burst of hooks: the last answer counted" "$(tmux -L "$socket" show -wv -t billing:editor @agent_tokens 2>/dev/null)" "6k"
wait_counters
printf '{"type":"assistant","message":{"usage":{"input_tokens":950}}}\n' > "$work/small.jsonl"
printf '{"type":"assistant","message":{"usage":{"input_tokens":1234567}}}\n' > "$work/big.jsonl"
TMUX="$asock,0,0" "$attention" tokens -t shop:editor "$work/small.jsonl"
same "tokens under a thousand" "$(tmux -L "$socket" show -wv -t shop:editor @agent_tokens)" "950"
TMUX="$asock,0,0" "$attention" tokens -t shop:editor "$work/big.jsonl"
same "tokens over a million" "$(tmux -L "$socket" show -wv -t shop:editor @agent_tokens)" "1.2M"
TMUX="$asock,0,0" "$attention" tokens -t shop:editor "$work/missing.jsonl"
same "no transcript: the old count stays" "$(tmux -L "$socket" show -wv -t shop:editor @agent_tokens)" "1.2M"
# The locks of the counters too live only in a directory of our own (as
# the cache of git): not ours — the count runs alone, with no file there.
ln -s "$work/foreign" "$work/shared/dotfiles-attention-$UID"
TMPDIR="$work/shared" TMUX="$asock,0,0" "$attention" tokens -t shop:editor "$work/small.jsonl"
same "a foreign directory of locks: counted all the same" "$(tmux -L "$socket" show -wv -t shop:editor @agent_tokens)" "950"
same "a foreign directory of locks: nothing written into it" "$(ls -A "$work/foreign")" ""
# tokens runs in the background of tmux (run-shell -b): any status but 0
# tmux shows the user as "… returned 1". A journal of Claude has no limits
# of the plan — that once ended the count with 1.
for journal in "$transcript" "$work/missing.jsonl"; do
  rc=0
  TMUX="$asock,0,0" "$attention" tokens -t shop:editor "$journal" || rc=$?
  same "tokens ends with 0, or run-shell shows its status ($(basename "$journal"))" "$rc" "0"
done
# zsh reads a script as it runs: a background tokens (seconds long) whose
# file is rewritten meanwhile (git pull, an edit) must not read on from its
# old place in the new text and run pieces of it.
wait_counters
cp "$attention" "$work/attention-copy"
TMUX="$asock,0,0" "$work/attention-copy" tokens -t shop:editor "$work/big.jsonl" 2>"$work/rewrite.err" &
copy_job=$!
sleep 0.5
{ sed -n 1,5p "$attention"; for i in $(seq 1 40); do echo "# a line that moves the rest of the file"; done; sed -n '6,$p' "$attention"; } > "$work/attention-longer"
cat "$work/attention-longer" > "$work/attention-copy"
copy_rc=0; wait "$copy_job" || copy_rc=$?
same "the script rewritten under a running tokens: exit status" "$copy_rc" "0"
same "the script rewritten under a running tokens: errors" "$(cat "$work/rewrite.err")" ""
# What waits for the answer (-i at a request): the tool and its main
# argument, or the text of the question; white space squeezed, a # doubled
# (the tree draws #[...] as a style). wait remembers since when.
printf '%s\n' '{"tool_name":"Edit","tool_input":{"file_path":"/w/proj/main.go"}}' |
  TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:server)" "$attention" wait -i -a codex
same "what waits: the file of an edit" "$(tmux -L "$socket" show -wv -t shop:server @attention_what)" "Edit: main.go"
printf '%s\n' '{"message":"Pick a database"}' |
  TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:server)" "$attention" wait -i -a codex
same "what waits: the text of a question" "$(tmux -L "$socket" show -wv -t shop:server @attention_what)" "Pick a database"
printf '%s\n' '{"tool_name":"Bash","tool_input":{"command":"go test ./...\n   -run X  #[fg=red]"}}' |
  TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:server)" "$attention" wait -i -a codex
same "what waits: a command in one line, # doubled" "$(tmux -L "$socket" show -wv -t shop:server @attention_what)" "Bash: go test ./... -run X ##[fg=red]"
since="$(tmux -L "$socket" show -wv -t shop:server @attention_since)"
(( $(date +%s) - since < 5 )) || { echo "wait: since $since, not now ($(date +%s))" >&2; exit 1; }
# Subagents: counted inside tmux, so parallel hooks lose no step; never
# below zero; a new turn starts from none.
for _ in 1 2 3; do TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:tests)" "$attention" sub start & done
wait
same "three subagents started at once" "$(tmux -L "$socket" show -wv -t shop:tests @agent_subs)" "3"
TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:tests)" "$attention" sub stop
same "one finished" "$(tmux -L "$socket" show -wv -t shop:tests @agent_subs)" "2"
tmux -L verify-outer send-keys C-b s
tree_screen=""
for _ in 1 2 3 4 5 6 7 8 9 10; do
  tree_screen="$(tmux -L verify-outer capture-pane -p)"
  [[ "$tree_screen" == *"shop:"* ]] && break
  sleep 0.2
done
tmux -L verify-outer send-keys Right
sleep 0.5
tree_screen="$(tmux -L verify-outer capture-pane -p)"
since_shown="$(tmux -L "$socket" display -p -t shop:server '#{t/p:@attention_since}')"
has "the tree: the icon of Claude Code, the tokens and the subagents at the working window" "$(printf '%s\n' "$tree_screen" | grep 'shop:')" "⋯   tests 98k ⇉2"
has "the tree: the waiting window with the time it waits since" "$(printf '%s\n' "$tree_screen" | grep 'shop:')" "?   server $since_shown"
has "the tree: the window line says what waits" "$(printf '%s\n' "$tree_screen" | grep ': server')" "? Bash: go test ./... -run X #[fg=red] "
has "the tree: the window line says since when" "$(printf '%s\n' "$tree_screen" | grep ': server')" " с $since_shown "
has "the tree: the window line counts the subagents" "$(printf '%s\n' "$tree_screen" | grep ': tests')" "98k  ⇉2"
has "the tree: the icon of Codex at the finished one, its model (from the hook) and tokens" "$(printf '%s\n' "$tree_screen" | grep 'shop:')" "✓   editor gpt-5 1.2M"
for _ in 1 2 3; do TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:tests)" "$attention" sub stop; done
same "subagents never below zero" "$(tmux -L "$socket" show -wv -t shop:tests @agent_subs)" ""
TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:tests)" "$attention" sub start
TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:tests)" "$attention" turn -a claude
same "a new turn: busy, no subagents" "$(tmux -L "$socket" display -p -t shop:tests '#{@attention} #{@agent_subs}')" "busy "
# A session started (or resumed): the agent waits for input, so no mark,
# but its icon and the tokens of a resumed session come at once.
tmux -L "$socket" set-option -wu -t shop:tests @agent_tokens
jq -n --arg t "$transcript" '{hook_event_name: "SessionStart", source: "resume", transcript_path: $t}' |
  TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:tests)" "$attention" start -i -a claude
for _ in 1 2 3 4 5 6 7 8 9 10; do [[ "$(tmux -L "$socket" show -wv -t shop:tests @agent_tokens 2>/dev/null)" == 98k ]] && break; sleep 0.2; done
same "a session started: no mark, the icon and the tokens at once" "$(tmux -L "$socket" display -p -t shop:tests '#{@attention}|#{@agent}|#{@agent_tokens}')" "|claude|98k"
has "the tree: the window line has the tokens, grey until the context fills" "$tree" '#{?#{e|>=:#{?@agent_fill,#{@agent_fill},0},80},#f9e2af,#6c7086}}]#{?@agent_tokens,#{@agent_tokens},}'
# The ✓ seen (entering the window) leaves the agent in the session line,
# quiet: its icon, name and tokens, until the agent is closed.
tmux -L verify-outer send-keys q
tmux -L "$socket" select-window -t shop:editor
sleep 0.7
same "entering: the ✓ of the agent window seen" "$(tmux -L "$socket" show -wv -t shop:editor @attention 2>/dev/null)" ""
tmux -L verify-outer send-keys C-b s
sleep 0.6
tree_screen="$(tmux -L verify-outer capture-pane -p)"
has "the tree: the agent without a mark, its icon and tokens, stays in the session line" "$(printf '%s\n' "$tree_screen" | grep 'shop:')" "    editor gpt-5 1.2M"
if printf '%s\n' "$tree_screen" | grep 'shop:' | grep -q "✓   editor"; then echo "the seen ✓ is still drawn" >&2; exit 1; fi
# An agent started before its hooks named it (no @agent yet) is known by
# the process of a pane, any pane of the window: claude* or codex*. A tiny
# program that only waits stands for them (copies of system programs are
# killed by macOS, a link shows the name of its target).
if command -v cc >/dev/null 2>&1; then
  mkdir -p "$work/agents"
  printf '#include <unistd.h>\nint main(void) { for (;;) pause(); }\n' > "$work/agents/wait.c"
  cc -o "$work/agents/claude.exe" "$work/agents/wait.c"
  cp "$work/agents/claude.exe" "$work/agents/codex"
  tmux -L "$socket" new-session -d -s legacy -n old -x 120 -y 24 "$work/agents/claude.exe"
  tmux -L "$socket" new-window -d -t legacy -n cx -c "$work"
  tmux -L "$socket" split-window -d -t legacy:cx "$work/agents/codex"
  sleep 0.5
  tmux -L verify-outer send-keys q
  tmux -L verify-outer send-keys C-b s
  sleep 0.6
  tree_screen="$(tmux -L verify-outer capture-pane -p)"
  has "the tree: agents known by their processes" "$(printf '%s\n' "$tree_screen" | grep 'legacy:')" "windows    old    cx"
  tmux -L "$socket" kill-session -t legacy
else
  echo "  cc not found: the agent known by its process not checked"
fi
tmux -L verify-outer kill-server
TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:tests)" "$attention" clear
TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:tests)" "$attention" sub start
TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:tests)" "$attention" wait
TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:tests)" "$attention" clear
same "clear: the tokens, the agent, the time, the request and the subagents go too" "$(tmux -L "$socket" display -p -t shop:tests '#{@agent_tokens}#{@agent}#{@attention_since}#{@attention_what}#{@agent_subs}')" ""
# The count is taken again after 1 and 3 s: an agent closed meanwhile
# (SessionEnd) does not get its tokens back.
tmux -L "$socket" set-option -w -t shop:tests @agent claude
wait_counters
TMUX="$asock,0,0" "$attention" tokens -t shop:tests "$transcript" &
late_count=$!
sleep 0.5
TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:tests)" "$attention" clear
wait "$late_count"
same "a closed agent: a late count writes nothing" "$(tmux -L "$socket" display -p -t shop:tests '#{@agent_tokens}#{@agent}#{@agent_model}')" ""
for w in editor server; do TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:$w)" "$attention" clear; done
# ask: the permission prompt of an agent. No hook comes when it is
# answered (the next one comes after the approved command has run), so
# tmux watches the bottom rows of the pane, where the answers are; a line
# above them blinks while the prompt waits (as in Claude Code).
fake="$work/fake-prompt"
cat > "$fake" <<'PROMPT'
#!/bin/zsh
export LC_ALL=C
( while :; do printf '\e[1;1H* run'; sleep 0.2; printf '\e[1;1H  run'; sleep 0.2; done ) &
printf '\e[2J\e[3;1HDo you want to proceed?\n 1. Yes\n 2. No\n\n Esc to cancel'
read -k1
kill $!
printf '\e[2J\e[1;1Hrunning'
sleep 60
PROMPT
chmod +x "$fake"
tmux -L "$socket" new-window -d -t shop -n agent "$fake"
sleep 0.5
TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:agent)" "$attention" ask
sleep 2.5
same "the prompt waits: the mark stays though a line above it blinks" "$(tmux -L "$socket" show -wv -t shop:agent @attention)" "wait"
tmux -L "$socket" send-keys -t shop:agent 1
for _ in 1 2 3 4 5 6 7 8 9 10; do [[ "$(tmux -L "$socket" show -wv -t shop:agent @attention)" == busy ]] && break; sleep 0.2; done
same "answered in the pane: busy within a second, before any hook" "$(tmux -L "$socket" show -wv -t shop:agent @attention)" "busy"
TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:agent)" "$attention" wait
tmux -L "$socket" send-keys -t shop:agent x
sleep 1.5
same "a plain wait is not watched" "$(tmux -L "$socket" show -wv -t shop:agent @attention)" "wait"
tmux -L "$socket" kill-server
# The hooks of Claude Code: written once, foreign hooks kept, idempotent.
settings="$work/claude-settings.json"
printf '{"theme":"dark","hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}' > "$settings"
if "$here/agent-hooks" --check claude "$settings" >/dev/null; then echo "check passed before the hooks were written" >&2; exit 1; fi
"$here/agent-hooks" claude "$settings"
"$here/agent-hooks" --check claude "$settings" || { echo "hooks missing after writing" >&2; exit 1; }
"$here/agent-hooks" claude "$settings"
same "foreign Stop hook kept, ours once" "$(jq -c '[.hooks.Stop[].hooks[0].command]' "$settings")" '["say done","~/.config/dotfiles/tmux/attention done -i -a claude"]'
same "the other settings untouched" "$(jq -r .theme "$settings")" "dark"
# The status line of Claude Code (the model, the effort, the limits of the
# plan come only through it): written when the place is free, a foreign
# one kept; without it the check fails.
same "claude: the status line of attention" "$(jq -c .statusLine "$settings")" '{"type":"command","command":"~/.config/dotfiles/tmux/attention line -a claude"}'
foreign="$work/claude-foreign.json"
printf '{"statusLine":{"type":"command","command":"my-line"}}' > "$foreign"
"$here/agent-hooks" claude "$foreign"
same "claude: a foreign status line is kept" "$(jq -r .statusLine.command "$foreign")" "my-line"
"$here/agent-hooks" --check claude "$foreign" || { echo "a foreign status line made the check fail" >&2; exit 1; }
jq 'del(.statusLine)' "$settings" > "$work/no-line.json"
has "claude: no status line, the check says so" "$("$here/agent-hooks" --check claude "$work/no-line.json" || true)" "statusLine"
same "claude events" "$(jq -r '.hooks | keys | join(" ")' "$settings")" "Elicitation ElicitationResult Notification PermissionRequest PostToolUse PostToolUseFailure PreToolUse SessionEnd SessionStart Stop StopFailure SubagentStart SubagentStop UserPromptSubmit"
same "permission prompts and questions: ask (wait until answered in the pane)" "$(jq -r '.hooks.Notification[0].matcher, .hooks.PermissionRequest[0].hooks[0].command, .hooks.Elicitation[0].hooks[0].command' "$settings" | tr '\n' ';')" "elicitation_dialog|elicitation_url_dialog|agent_needs_input;~/.config/dotfiles/tmux/attention ask -i -a claude;~/.config/dotfiles/tmux/attention ask -i -a claude;"
same "a finished tool call or question: busy" "$(jq -r '.hooks.PostToolUse[0].hooks[0].command, .hooks.PostToolUseFailure[0].hooks[0].command, .hooks.ElicitationResult[0].hooks[0].command' "$settings" | sed 's|.*attention ||' | tr '\n' ';')" "busy -a claude;busy -a claude;busy -a claude;"
same "a turn done, ended by an API error fail, a prompt a new turn, a session end clear" "$(jq -r '.hooks.Stop[1].hooks[0].command, .hooks.StopFailure[0].hooks[0].command, .hooks.UserPromptSubmit[0].hooks[0].command, .hooks.SessionEnd[0].hooks[0].command' "$settings" | sed 's|.*attention ||' | tr '\n' ';')" "done -i -a claude;fail -i -a claude;turn -a claude;clear -a claude;"
same "the tokens are counted where a new answer was written" "$(jq -r '[.hooks | to_entries[] | select(any(.value[].hooks[0].command; contains(" -i "))) | .key] | sort | join(" ")' "$settings")" "Elicitation Notification PermissionRequest PreToolUse SessionStart Stop StopFailure"
same "a session start: start, the tokens counted" "$(jq -r '.hooks.SessionStart[0].hooks[0].command' "$settings" | sed 's|.*attention ||')" "start -i -a claude"
same "subagents counted" "$(jq -r '.hooks.SubagentStart[0].hooks[0].command, .hooks.SubagentStop[0].hooks[0].command' "$settings" | sed 's|.*attention ||' | tr '\n' ';')" "sub start -a claude;sub stop -a claude;"
# Codex: the same events in ~/.codex/hooks.json, Interrupt instead of Notification; a missing file is created.
codex_hooks="$work/codex/hooks.json"
mkdir -p "$work/codex"
"$here/agent-hooks" codex "$codex_hooks"
"$here/agent-hooks" --check codex "$codex_hooks" || { echo "codex hooks missing after writing" >&2; exit 1; }
same "codex events" "$(jq -r '.hooks | keys | join(" ")' "$codex_hooks")" "Interrupt PermissionRequest PostToolUse PreToolUse SessionEnd SessionStart Stop UserPromptSubmit"
same "codex: approval marks wait, an interrupt ends the turn" "$(jq -r '.hooks.PermissionRequest[0].hooks[0].command, .hooks.Interrupt[0].hooks[0].command' "$codex_hooks" | sed 's|.*attention ||' | tr '\n' ' ')" "wait -i -a codex done -i -a codex "
same "codex: a session start" "$(jq -r '.hooks.SessionStart[0].hooks[0].command' "$codex_hooks" | sed 's|.*attention ||')" "start -i -a codex"
# One shared process of Codex runs the hooks of all its windows: each hook
# passes its JSON, whose cwd names the pane.
same "codex: every hook passes its JSON (-i), for the pane by its cwd" "$(jq -r '[.hooks | to_entries[] | select(any(.value[].hooks[0].command; contains(" -i ") | not)) | .key] | join(" ")' "$codex_hooks")" ""
if "$here/agent-hooks" --check cursor "$codex_hooks" 2>/dev/null; then echo "an unknown agent must be refused" >&2; exit 1; fi
# Codex runs the hooks of all its windows in one shared process (codex
# app-server daemon) with the TMUX_PANE of the pane where Codex was started
# first, maybe Claude by now: the pane of Codex is the one where codex*
# runs in the cwd of the hook. $work is under /var, tmux reports /private/var.
if command -v cc >/dev/null 2>&1; then
  [[ -x "$work/agents/codex" ]] || {
    mkdir -p "$work/agents"
    printf '#include <unistd.h>\nint main(void) { for (;;) pause(); }\n' > "$work/agents/wait.c"
    cc -o "$work/agents/codex" "$work/agents/wait.c"
  }
  mkdir -p "$work/proj" "$work/chat"
  tmux -L "$socket" new-session -d -s first -n agent -x 120 -y 24 -c "$work"
  tmux -L "$socket" new-session -d -s proj -n cx -x 120 -y 24 -c "$work/proj" "$work/agents/codex"
  tmux -L "$socket" new-window -d -t proj -n shell -c "$work/proj"
  daemon="$(pane_of first:agent)"
  codex_hook() {  # $1: the command; $2: cwd
    jq -n --arg d "$2" '{hook_event_name: "PermissionRequest", cwd: $d, model: "gpt-5", tool_name: "Bash", tool_input: {command: "go test"}}' |
      TMUX="$asock,0,0" TMUX_PANE="$daemon" "$attention" "$1" -i -a codex
  }
  marks() { tmux -L "$socket" list-windows -a -F '#{session_name}:#{window_name}=#{@attention}#{@agent}' | grep -E '^(first|proj):' | tr '\n' ' '; }
  sleep 0.3
  codex_hook wait "$work/proj"
  same "codex: the mark in the window of its pane, not in the pane of the shared process" "$(marks)" "first:agent= proj:cx=waitcodex proj:shell= "
  same "codex: what it waits for" "$(tmux -L "$socket" show -wv -t proj:cx @attention_what)" "Bash: go test"
  codex_hook busy "$work/chat"
  same "codex: no codex in that folder, no mark anywhere" "$(marks)" "first:agent= proj:cx=waitcodex proj:shell= "
  tmux -L "$socket" new-session -d -s twin -x 120 -y 24 -c "$work/proj" "$work/agents/codex"
  sleep 0.3
  codex_hook done "$work/proj"
  same "codex: two in one folder, neither of them its own pane: no mark rather than a wrong one" "$(marks)" "first:agent= proj:cx=waitcodex proj:shell= "
  tmux -L "$socket" kill-session -t twin
  # Codex gone before its SessionEnd: the windows of Codex without codex* are
  # cleared, a live one keeps its marks.
  tmux -L "$socket" set-option -w -t proj:shell @agent codex \; set-option -w -t proj:shell @agent_tokens 61k
  codex_hook clear "$work/chat"
  same "codex: clear without its pane, only the windows of Codex where it is gone" "$(marks)$(tmux -L "$socket" show -wv -t proj:shell @agent_tokens 2>/dev/null)" "first:agent= proj:cx=waitcodex proj:shell= "
  codex_hook clear "$work/proj"
  same "codex: clear of its own pane" "$(marks)" "first:agent= proj:cx= proj:shell= "
  # Claude after Codex in one window: nothing of Codex stays with it.
  tmux -L "$socket" set-option -w -t first:agent @agent codex \; set-option -w -t first:agent @agent_tokens 61k \; \
    set-option -w -t first:agent @agent_window 272000 \; set-option -w -t first:agent @agent_title old
  echo '{"hook_event_name":"SessionStart","model":"claude-opus-5-5"}' | TMUX="$asock,0,0" TMUX_PANE="$daemon" "$attention" start -i -a claude
  same "start of another agent: nothing of the one before" "$(tmux -L "$socket" display -p -t first:agent '#{@agent}|#{@agent_model}|#{@agent_tokens}|#{@agent_window}|#{@agent_title}')" "claude|opus 5.5|||"
  tmux -L "$socket" set-option -w -t first:agent @agent_window 1000000
  echo '{"hook_event_name":"SessionStart","source":"compact"}' | TMUX="$asock,0,0" TMUX_PANE="$daemon" "$attention" start -i -a claude
  same "start of the same agent (compact) keeps what it knows" "$(tmux -L "$socket" display -p -t first:agent '#{@agent}|#{@agent_window}')" "claude|1000000"
  tmux -L "$socket" kill-session -t first \; kill-session -t proj
else
  echo "  cc not found: the pane of Codex by its folder not checked"
fi
echo "ATTENTION_OK"

step "the session tree: its look and the own order of sessions (prefix s)"
order="$here/order"
order_file="$XDG_STATE_HOME/dev/order"
rm -f "$order_file"
tmux -L "$socket" kill-server 2>/dev/null || true
tmux -L "$socket" -f "$here/tmux.conf" new-session -d -s shop -n editor -x 120 -y 24 -c "$work"
for w in server tests; do tmux -L "$socket" new-window -d -t shop -n "$w" -c "$work"; done
tmux -L "$socket" new-session -d -s billing -n editor -x 120 -y 24 -c "$work"
tmux -L "$socket" new-window -d -t billing -n tests -c "$work"
tmux -L "$socket" new-session -d -s mono -n editor -x 120 -y 24 -c "$work"
osock="$(tmux -L "$socket" display -p '#{socket_path}')"
order_now() { tmux -L "$socket" list-sessions -O index -F '#{session_name}' | tr '\n' ' '; }
# A session that moves keeps its processes, options and the marks of its
# current window: its hooks are quiet while it moves (@order_busy).
tmux -L "$socket" select-window -t '=shop:server'
tmux -L "$socket" set-option -t '=shop:' @dev_root "$work/shop"
shop_panes="$(tmux -L "$socket" list-panes -s -t '=shop' -F '#{window_name}:#{pane_pid}' | tr '\n' ' ')"
# A real client in mono (truecolor, as in iTerm), billing visited before it.
tmux -L verify-outer -f /dev/null new-session -d -x 120 -y 24 "TERM=xterm-256color TMUX= tmux -L $socket attach -t mono"
sleep 1
client="$(tmux -L "$socket" list-clients -F '#{client_name}')"
tmux -L "$socket" switch-client -c "$client" -t '=billing'
sleep 1.1
tmux -L "$socket" switch-client -c "$client" -t '=mono'
sleep 0.5
tmux -L "$socket" set-option -w -t '=shop:server' @attention done
tmux -L "$socket" set-option -w -t '=shop:server' @cmd fail
# The tree: wait until it is open; the selected line (in mode-style).
tree_open() {
  tmux -L verify-outer send-keys C-b s
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    [[ "$(tmux -L "$socket" list-clients -F '#{pane_mode}')" == tree-mode ]] && break
    sleep 0.2
  done
  sleep 0.3
}
selected() { tmux -L verify-outer capture-pane -p -e | grep -m1 '48;2;69;71;90' | sed $'s/\e\\[[0-9;]*m//g'; }
# A key in the tree: wait until the order changes (or a second passes).
press() {
  local before; before="$(order_now)"
  tmux -L verify-outer send-keys "$1"
  for _ in 1 2 3 4 5 6 7 8 9 10; do [[ "$(order_now)" != "$before" ]] && break; sleep 0.1; done
  sleep 0.4
}
tree_open
line="$(tmux -L verify-outer capture-pane -p | grep -m1 'shop:')"
[[ "$line" == "+ shop: "* ]] || { echo "the tree line does not start with the sign (keys of lines?): $line" >&2; exit 1; }
same "the sign and the branches of the tree in the grey of the palette" "$(tmux -L verify-outer capture-pane -p -e | grep -m1 'shop' | cut -c1-21)" $'\e[38;2;108;112;134m+ '
same "the colours of tmux 3.8 for them" "$(for c in light-grey green red; do tmux -L "$socket" show -sv dark-theme-$c; done | tr '\n' ' ')" "#6c7086 #6c7086 #6c7086 "
has "the tree opens on the current session" "$(selected)" "+ mono:"
press K
same "K: the session goes up" "$(order_now)" "shop mono billing "
has "K: the tree again, the cursor on it" "$(selected)" "+ mono:"
same "K: the client stays in its session and pane, in the tree" "$(tmux -L "$socket" list-clients -F '#{client_session} #{pane_mode}')" "mono tree-mode"
press S-Up
same "S-Up: the session goes up" "$(order_now)" "mono shop billing "
has "S-Up: the cursor on it" "$(selected)" "+ mono:"
press S-Up
same "S-Up at the top: nothing" "$(order_now)" "mono shop billing "
same "a moved session keeps its processes" "$(tmux -L "$socket" list-panes -s -t '=shop' -F '#{window_name}:#{pane_pid}' | tr '\n' ' ')" "$shop_panes"
same "a moved session keeps its options and current window" "$(tmux -L "$socket" display -p -t '=shop:' '#{@dev_root} #{window_name}')" "$work/shop server"
same "a moved session keeps the marks of its current window (hooks quiet)" "$(tmux -L "$socket" display -p -t '=shop:server' '#{@attention} #{@cmd}')" "done fail"
same "the hooks speak again after the move" "$(tmux -L "$socket" show -gv @order_busy 2>/dev/null)" ""
# prefix f: the time of the last visit moves with the session.
listed="$(TMUX="$osock,0,0" TMUX_PANE="$(tmux -L "$socket" list-clients -F '#{pane_id}')" "$here/projects" --list | grep '^session' | cut -f3 | tr '\n' ' ')"
same "prefix f: billing visited before shop, though both moved" "$listed" "billing shop "
press J
same "J: the session goes down" "$(order_now)" "shop mono billing "
has "J: the cursor on it" "$(selected)" "+ mono:"
same "J: the client follows its session, the same pane" "$(tmux -L "$socket" list-clients -F '#{client_session} #{pane_mode}')" "mono tree-mode"
press S-Down
same "S-Down: the session goes down" "$(order_now)" "shop billing mono "
same "the order is saved" "$(tr '\n' ' ' < "$order_file")" "shop billing mono "
# On a window line: the windows swap, as in tmux 3.8; sessions stay.
tmux -L verify-outer send-keys g
tmux -L verify-outer send-keys l
tmux -L verify-outer send-keys j
tmux -L verify-outer send-keys j
sleep 0.3
has "the cursor on the second window of shop" "$(selected)" "2: server"
tmux -L verify-outer send-keys S-Up
sleep 0.8
same "S-Up on a window: the windows swap" "$(tmux -L "$socket" list-windows -t '=shop' -F '#{window_name}' | tr '\n' ' ')" "server editor tests "
same "S-Up on a window: the sessions stay" "$(order_now)" "shop billing mono "
# Out of the tree the keys reach the program as they are.
tmux -L verify-outer send-keys q
sleep 0.3
tmux -L "$socket" send-keys -t '=mono:' 'cat -v' Enter
sleep 0.3
for key in S-Up K S-Down J Enter; do tmux -L verify-outer send-keys "$key"; done
sleep 0.5
has "out of the tree: S-Up, K, S-Down, J reach the program" "$(tmux -L "$socket" capture-pane -p -t '=mono:')" '^[[1;2AK^[[1;2BJ'
tmux -L "$socket" send-keys -t '=mono:' C-c
# The order of a closed session is kept in its place; apply lines up the
# open ones by the file (dev -r calls it after restoring).
printf 'mono\ngone\nbilling\nshop\n' > "$order_file"
TMUX="$osock,0,0" "$order" apply
same "apply: the sessions in the saved order" "$(order_now)" "mono billing shop "
tree_open
tmux -L verify-outer send-keys g
press J
same "a closed session keeps its place in the saved order" "$(tr '\n' ' ' < "$order_file")" "billing mono gone shop "
tmux -L verify-outer send-keys q
# Entering a session: the ✓ of its window is seen (the hook of the snapshot
# once took the place of this one).
tmux -L "$socket" set-option -w -t '=billing:' @attention done
tmux -L "$socket" switch-client -c "$client" -t '=billing'
for _ in 1 2 3 4 5 6 7 8 9 10; do [[ -z "$(tmux -L "$socket" show -wv -t '=billing:' @attention 2>/dev/null)" ]] && break; sleep 0.2; done
same "a session entered: the ✓ of its window is seen" "$(tmux -L "$socket" show -wv -t '=billing:' @attention 2>/dev/null)" ""
tmux -L verify-outer kill-server
tmux -L "$socket" kill-server
rm -f "$order_file"
echo "TREE_ORDER_OK"

step "the tree: the model, what agents do and the limits of the plans (prefix s)"
tmux -L "$socket" kill-server 2>/dev/null || true
tmux -L "$socket" -f "$here/tmux.conf" new-session -d -s shop -n editor -x 150 -y 30 -c "$work"
for w in server tests; do tmux -L "$socket" new-window -d -t shop -n "$w" -c "$work"; done
tmux -L "$socket" new-session -d -s mono -n editor -x 150 -y 30 -c "$work"
asock="$(tmux -L "$socket" display -p '#{socket_path}')"
# The JSON of a hook into attention, run inside the pane of a window.
hook() { local w=$1 json=$2; shift 2; printf '%s' "$json" | TMUX="$asock,0,0" TMUX_PANE="$(pane_of "$w")" "$attention" "$@"; }
show_w() { tmux -L "$socket" display -p -t "$1" "$2"; }
now=$(date +%s)
# Hooks: the model in short, the tool at work, the start of the last
# answer, the title of a session; busy counts from the start of the turn.
hook shop:server '{}' turn -a claude
turn_since="$(show_w shop:server '#{@attention_since}')"
sleep 1.1
hook shop:server '{"model":"claude-fable-5-2","tool_name":"Edit","tool_input":{"file_path":"/w/internal/order/service.go"}}' busy -i -a claude
same "a tool call: the model in short, the tool at work" "$(show_w shop:server '#{@agent_model}|#{@agent_tool}|#{@attention}')" "fable 5.2|Edit: service.go|busy"
same "busy keeps the time its turn began" "$(show_w shop:server '#{@attention_since}')" "$turn_since"
hook shop:server '{"last_assistant_message":"Tests   green,\nPR #42 ready"}' done -i -a claude
same "done: the start of the answer (spaces squeezed, # doubled), no tool" "$(show_w shop:server '#{@agent_last}|#{@agent_tool}')" "Tests green, PR ##42 ready|"
hook shop:editor '{"model":"gpt-5.3-codex","last_assistant_message":"ok"}' done -i -a codex
same "codex: the model in short" "$(show_w shop:editor '#{@agent_model}')" "gpt-5.3 codex"
hook mono:editor '{"model":"claude-sonnet-5-5","session_title":"Billing   migration","source":"startup"}' start -i -a claude
same "a session started: the model and the title" "$(show_w mono:editor '#{@attention}|#{@agent_model}|#{@agent_title}')" "|sonnet 5.5|Billing migration"
# The status line of Claude Code: the model, the effort, the limits of the
# plan (a reset as a number or as an ISO time); it prints nothing.
reset5=$((now + 3600)) reset7=$((now + 259200))
line_json="$(printf '{"model":{"id":"claude-opus-5-5"},"effort":{"level":"max"},"rate_limits":{"five_hour":{"used_percentage":82.4,"resets_at":%s},"seven_day":{"used_percentage":31,"resets_at":"%s"}}}' "$reset5" "$(date -u -r "$reset7" +%Y-%m-%dT%H:%M:%S.000Z)")"
same "the status line prints nothing" "$(hook shop:tests "$line_json" line -a claude)" ""
same "the status line: the agent, the model, the effort" "$(show_w shop:tests '#{@agent}|#{@agent_model}|#{@agent_effort}')" "claude|opus 5.5|max"
same "the status line: the limits of the plan" "$(tmux -L "$socket" show -gv @limit_claude_5h)|$(( $(tmux -L "$socket" show -gv @limit_claude_5h_reset) - now ))|$(tmux -L "$socket" show -gv @limit_claude_7d)|$(( $(tmux -L "$socket" show -gv @limit_claude_7d_reset) - now ))" "82|3600|31|259200"
limits="$(tmux -L "$socket" show -gv @agent_limits)"
has "the line of limits: 5 hours, yellow from 70 %" "$limits" "5ч #[fg=#f9e2af]82%"
has "the line of limits: when it resets, from 75 %" "$limits" "до $(date -r "$reset5" +%H:%M)"
has "the line of limits: the week, grey" "$limits" "нед #[fg=#6c7086]31%"
same "below 90 %: no limits out of the tree" "$(tmux -L "$socket" show -gv @agent_limits_alert)" ""
# The journals: Claude — the model, the effort, the title; Codex — the
# model and the effort (turn_context), the limits (token_count).
printf '%s\n' '{"type":"ai-title","aiTitle":"Fix the  flaky\ntest"}' \
  '{"type":"assistant","isSidechain":false,"effort":"high","message":{"model":"claude-fable-5-2","usage":{"input_tokens":10,"cache_read_input_tokens":41000}}}' > "$work/claude-model.jsonl"
TMUX="$asock,0,0" "$attention" tokens -t mono:editor "$work/claude-model.jsonl"
same "claude journal: tokens, model, effort, title" "$(show_w mono:editor '#{@agent_tokens}|#{@agent_model}|#{@agent_effort}|#{@agent_title}')" "41k|fable 5.2|high|Fix the flaky test"
printf '%s\n' '{"type":"turn_context","payload":{"cwd":"/w","approval_policy":"never","model":"gpt-5.3-codex","effort":"high"}}' \
  "{\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"info\":{\"last_token_usage\":{\"input_tokens\":12345}},\"rate_limits\":{\"primary\":{\"used_percent\":91.6,\"window_minutes\":300,\"resets_at\":$((now + 1800))},\"secondary\":{\"used_percent\":3.2,\"window_minutes\":10080,\"resets_at\":$((now + 400000))}}}}" > "$work/codex-limits.jsonl"
TMUX="$asock,0,0" "$attention" tokens -t shop:editor "$work/codex-limits.jsonl"
same "codex journal: tokens, model, effort" "$(show_w shop:editor '#{@agent_tokens}|#{@agent_model}|#{@agent_effort}')" "12k|gpt-5.3 codex|high"
same "codex journal: the limits" "$(tmux -L "$socket" show -gv @limit_codex_5h)|$(tmux -L "$socket" show -gv @limit_codex_7d)" "92|3"
has "from 90 %: the limits of Codex out of the tree too, red" "$(tmux -L "$socket" show -gv @agent_limits_alert)" "5ч #[fg=#f38ba8]92%"
# Codex writes a token_count per family of limits (limit_id): the one of
# the account (codex) first, then those of single models, often with one
# window. The limits shown are of codex, each window by its length, not by
# its place; a window missing from a newer snapshot stays.
printf '%s\n' \
  "{\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"rate_limits\":{\"limit_id\":\"codex\",\"primary\":{\"used_percent\":12,\"window_minutes\":300,\"resets_at\":$((now + 1800))},\"secondary\":{\"used_percent\":47,\"window_minutes\":10080,\"resets_at\":$((now + 400000))}}}}" \
  "{\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"rate_limits\":{\"limit_id\":\"codex_bengalfox\",\"primary\":{\"used_percent\":3,\"window_minutes\":300,\"resets_at\":$((now + 1800))}}}}" \
  "{\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"info\":{\"last_token_usage\":{\"input_tokens\":7000}},\"rate_limits\":{\"limit_id\":\"codex\",\"primary\":{\"used_percent\":13,\"window_minutes\":300,\"resets_at\":$((now + 1800))}}}}" > "$work/codex-families.jsonl"
TMUX="$asock,0,0" "$attention" tokens -t shop:editor "$work/codex-families.jsonl"
same "codex: the limits of the account, not of a single model; the week kept" "$(tmux -L "$socket" show -gv @limit_codex_5h)|$(tmux -L "$socket" show -gv @limit_codex_7d)" "13|47"
printf '{"type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":7000}},"rate_limits":{"primary":{"used_percent":61,"window_minutes":10080,"resets_at":%s}}}}\n' $((now + 400000)) > "$work/codex-weekly.jsonl"
tmux -L "$socket" set-option -gu @limit_codex_7d
TMUX="$asock,0,0" "$attention" tokens -t shop:editor "$work/codex-weekly.jsonl"
same "codex: a weekly window in the place of primary is the week" "$(tmux -L "$socket" show -gv @limit_codex_7d)" "61"
# Back to the numbers the checks below draw.
TMUX="$asock,0,0" "$attention" tokens -t shop:editor "$work/codex-limits.jsonl"
# A turn ended by an API error: ✗ and the reason; a limit says when it resets.
tmux -L "$socket" set-option -w -t shop:tests @agent_tokens 41k
hook shop:tests '{"error":"rate_limit","error_details":"429"}' fail -i -a claude
same "a limit ended the turn: ✗ and when it resets" "$(show_w shop:tests '#{@attention}|#{@attention_what}')" "fail|лимит до $(date -r "$reset5" +%H:%M)"
has "the status bar: ✗ at the window whose turn failed" "$(show_w shop:editor '#{W:#{E:window-status-format}}')" 'tests#[fg=#f38ba8] ✗'
hook shop:server '{"error":"overloaded"}' fail -i -a claude
same "an overloaded API" "$(show_w shop:server '#{@attention_what}')" "перегрузка API"
# A failed turn waits silently: a red counter next to "? N", a format too.
same "the counter of failed turns" "$(tmux -L "$socket" display -p -t shop:editor '#{E:@status_failed}')" "#[fg=#1e1e2e,bg=#f38ba8,bold] ✗ 2 #[default] "
has "status-right shows the failed turns" "$(tmux -L "$socket" show -gv status-right)" '#{E:@status_failed}'
# Esc in Claude Code gives no hook, but its status file says idle: ⋯ goes
# when that came after the turn began. The pane counts: the session and
# the window written at the start of Claude go stale when the pane moves.
mkdir -p "$CLAUDE_CONFIG_DIR/sessions"
hook shop:server '{}' turn -a claude
tmux -L "$socket" set-option -w -t shop:server @attention_since $((now - 60))
server_pane="$(pane_of shop:server)" tests_pane="$(pane_of shop:tests)"
printf '{"status":"idle","tmux":"shop:@99.%s","statusUpdatedAt":%s000}' "$server_pane" $((now - 120)) > "$CLAUDE_CONFIG_DIR/sessions/1.json"
printf '{"status":"idle","tmux":"shop:@99.%s","statusUpdatedAt":%s000}' "$tests_pane" "$(date +%s)" > "$CLAUDE_CONFIG_DIR/sessions/2.json"
TMUX="$asock,0,0" "$attention" status >/dev/null
same "idle before the turn, or of another pane: ⋯ stays" "$(show_w shop:server '#{@attention}')" "busy"
printf '{"status":"idle","tmux":"old:@99.%s","statusUpdatedAt":%s000}' "$server_pane" "$(date +%s)" > "$CLAUDE_CONFIG_DIR/sessions/1.json"
TMUX="$asock,0,0" "$attention" status >/dev/null
same "idle after the turn began (Esc), its pane moved meanwhile: ⋯ goes" "$(show_w shop:server '#{@attention}')" ""
rm -f "$CLAUDE_CONFIG_DIR"/sessions/*.json
# A limit whose window has reset leaves the line.
tmux -L "$socket" set-option -g @limit_claude_5h_reset $((now - 5))
TMUX="$asock,0,0" "$attention" status >/dev/null
if [[ "$(tmux -L "$socket" show -gv @agent_limits)" == *"82%"* ]]; then echo "a limit whose window has reset is still drawn: $(tmux -L "$socket" show -gv @agent_limits)" >&2; exit 1; fi
tmux -L "$socket" set-option -g @limit_claude_5h_reset "$reset5"
TMUX="$asock,0,0" "$attention" status >/dev/null
# The tree on a real client: the session line — the model family and the
# tokens; the window lines — what, since when, the model and the effort;
# the bottom line — the limits while the tree is open, from 90 % always.
# Shell commands of windows without an agent: the marks of the status bar
# (● runs, ✓ ended, ✗ failed) in the tree too; a window of an agent shows
# the agent, not the command it runs in.
# The fill of the context window colours the tokens: from 80 % yellow,
# from 90 % red. Claude sends the size of its window in its status line,
# Codex writes it in its journal; the fill is of the tokens shown.
hook mono:editor '{"model":{"id":"claude-sonnet-5-5"},"context_window":{"context_window_size":200000}}' line -a claude
printf '{"type":"assistant","isSidechain":false,"message":{"usage":{"input_tokens":5,"cache_read_input_tokens":171000}}}\n' > "$work/fill.jsonl"
TMUX="$asock,0,0" "$attention" tokens -t mono:editor "$work/fill.jsonl"
same "Claude: 171k of a window of 200k (its status line)" "$(show_w mono:editor '#{@agent_tokens} #{@agent_window} #{@agent_fill}')" "171k 200000 85"
# The title of an agent with a mark closes its window line.
tmux -L "$socket" set-option -w -t shop:tests @agent_title 'Checkout flow'
tmux -L "$socket" new-window -d -t shop -n build -c "$work"
tmux -L "$socket" set-option -w -t shop:build @cmd fail
tmux -L "$socket" set-option -w -t shop:server @cmd run
tmux -L verify-outer -f /dev/null new-session -d -x 150 -y 30 "TERM=xterm-256color TMUX= tmux -L $socket attach -t mono"
sleep 1
tree_open
line="$(tmux -L verify-outer capture-pane -p | grep -m1 'shop:')"
has "the session line: the failed command of a window without an agent" "$line" "✗ build"
[[ "$line" != *"● server"* ]] || { echo "the window of an agent shows the mark of its command: $line" >&2; exit 1; }
# The count of windows is grey: the eye looks for the marks (tmux joins it
# with the grey ":" of the name into one run of the colour).
grey_count=$'\e\\[38;2;108;112;134m[^\e]*[0-9]+ windows'
[[ "$(tmux -L verify-outer capture-pane -p -e | grep -m1 'shop')" =~ $grey_count ]] || { echo "the count of windows is not grey: $(tmux -L verify-outer capture-pane -p -e | grep -m1 'shop' | cat -v)" >&2; exit 1; }
# Without the preview: the lines say what is in the windows, and the
# preview is half the work of each redraw of the tree; v shows it.
[[ "$(tmux -L verify-outer capture-pane -p)" != *"(sort:"* ]] || { echo "the tree opened with the preview" >&2; exit 1; }
tmux -L verify-outer send-keys v
sleep 0.4
has "v: the preview" "$(tmux -L verify-outer capture-pane -p)" "(sort:"
tmux -L verify-outer send-keys v v
sleep 0.4
has "the session line: ✗, the family of the model and the tokens" "$line" "tests opus 41k"
has "the session line: Codex with its family and tokens" "$line" "editor gpt-5.3 12k"
has "the session line: attached right after the count" "$(tmux -L verify-outer capture-pane -p | grep -m1 'mono:')" "windows · attached"
has "the bottom line in the tree: the limits of both agents" "$(tmux -L verify-outer capture-pane -p | tail -n 1)" "5ч 82% до $(date -r "$reset5" +%H:%M)"
has "the bottom line in the tree: Codex" "$(tmux -L verify-outer capture-pane -p | tail -n 1)" "5ч 92%"
tmux -L verify-outer send-keys g
tmux -L verify-outer send-keys l
sleep 0.4
screen="$(tmux -L verify-outer capture-pane -p)"
has "the window line: the start of the answer" "$(printf '%s\n' "$screen" | grep ': editor')" "✓ «ok»"
has "the window line: the model and the effort" "$(printf '%s\n' "$screen" | grep ': editor')" "gpt-5.3 codex high 12k"
has "the window line: the turn ended by the limit" "$(printf '%s\n' "$screen" | grep ': tests')" "✗ лимит до $(date -r "$reset5" +%H:%M)"
has "the window line: the mark of the command in the place of the icon" "$(printf '%s\n' "$screen" | grep ': build')" "build             ✗"
has "the window line: since when, the model" "$(printf '%s\n' "$screen" | grep ': tests')" "с $(show_w shop:tests '#{t/p:@attention_since}')  opus 5.5 max"
has "the window line: the title of the agent at its end" "$(printf '%s\n' "$screen" | grep ': tests')" "41k  Checkout flow"
# The cursor is on shop now: the line of mono is in its own colours (the
# selected one is in mode-style).
has "the session line: the tokens of a nearly full context yellow" "$(tmux -L verify-outer capture-pane -p -e | grep -m1 'mono')" $'\e[38;2;249;226;175m171k'
tmux -L verify-outer send-keys q
sleep 0.4
bottom="$(tmux -L verify-outer capture-pane -p | tail -n 1)"
has "the bottom line out of the tree: a limit from 90 %" "$bottom" "5ч 92%"
if [[ "$bottom" == *"82%"* ]]; then echo "out of the tree a limit under 90 % is drawn: $bottom" >&2; exit 1; fi
# Entering the window: the ✗ is seen, like ✓; clear takes all of the agent.
TMUX="$asock,0,0" "$attention" seen -t shop:tests
same "entering: the ✗ seen" "$(show_w shop:tests '#{@attention}')" ""
TMUX="$asock,0,0" "$attention" clear -t shop:editor
same "clear: the model, the effort, the tool, the answer, the title go too" "$(show_w shop:editor '#{@agent_model}#{@agent_effort}#{@agent_tool}#{@agent_last}#{@agent_title}')" ""
printf '{"type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":250000},"model_context_window":272000}}}\n' > "$work/codex-fill.jsonl"
TMUX="$asock,0,0" "$attention" tokens -t shop:editor "$work/codex-fill.jsonl"
same "Codex: 250k of a window of 272k (its journal)" "$(show_w shop:editor '#{@agent_tokens} #{@agent_window} #{@agent_fill}')" "250k 272000 91"
TMUX="$asock,0,0" "$attention" clear -t shop:editor
same "clear: the window and the fill go too" "$(show_w shop:editor '#{@agent_window}#{@agent_fill}')" ""
# prefix A: the same tree, only the windows of agents, every session open.
tmux -L verify-outer send-keys C-b A
for _ in $(seq 1 10); do [[ "$(tmux -L "$socket" list-clients -F '#{pane_mode}')" == tree-mode ]] && break; sleep 0.2; done
sleep 0.3
screen="$(tmux -L verify-outer capture-pane -p)"
has "prefix A: the lines of the windows of agents, not expanded by hand" "$screen" ": server"
[[ "$screen" != *": build"* ]] || { printf 'prefix A shows a window without an agent:\n%s\n' "$screen" >&2; exit 1; }
tmux -L verify-outer send-keys q
sleep 0.3
# prefix a: to the agent that waits longest (? by the time it waits), then
# ✗; again — the next one, round (a ✗ is seen on entering). From the tree
# too, which closes; with no one waiting a message, and the client stays.
client_window() { tmux -L "$socket" list-clients -F '#{window_id}'; }
window_of() { tmux -L "$socket" display -p -t "$1" '#{window_id}'; }
press_prefix_a() { tmux -L verify-outer send-keys C-b a; sleep 0.6; }
now=$(date +%s)
tmux -L "$socket" set-option -w -t shop:tests @attention wait \; set-option -w -t shop:tests @attention_since $((now - 300))
tmux -L "$socket" set-option -w -t shop:server @attention wait \; set-option -w -t shop:server @attention_since $((now - 60))
tmux -L "$socket" set-option -w -t shop:build @attention fail \; set-option -w -t shop:build @attention_since $((now - 30))
press_prefix_a
same "prefix a: the longest wait first" "$(client_window)" "$(window_of shop:tests)"
press_prefix_a
same "prefix a again: the next wait" "$(client_window)" "$(window_of shop:server)"
press_prefix_a
same "prefix a again: a failed turn after the waits" "$(client_window)" "$(window_of shop:build)"
for _ in $(seq 1 10); do [[ -z "$(show_w shop:build '#{@attention}')" ]] && break; sleep 0.2; done
same "the failed turn seen on entering" "$(show_w shop:build '#{@attention}')" ""
press_prefix_a
same "prefix a again: round to the first" "$(client_window)" "$(window_of shop:tests)"
tree_open
press_prefix_a
same "prefix a from the tree: the tree closes, the next wait" "$(tmux -L "$socket" list-clients -F '#{pane_mode}|#{window_id}')" "|$(window_of shop:server)"
tmux -L "$socket" set-option -wu -t shop:tests @attention \; set-option -wu -t shop:server @attention
press_prefix_a
same "prefix a, no one waits: the client stays" "$(client_window)" "$(window_of shop:server)"
has "prefix a, no one waits: it says so" "$(tmux -L verify-outer capture-pane -p | tail -n 1)" "никто не ждёт"
tmux -L verify-outer kill-server
# Every write of an option makes tmux redraw all its clients and build the
# open tree again, and hooks come in tens a turn: an event writes only what
# changed (counted by the hook after-set-option).
tmux -L "$socket" set-hook -g after-set-option 'set -gF @writes "#{e|+:#{?@writes,#{@writes},0},1}"'
writes() { tmux -L "$socket" set -g @writes 0; "$@" >/dev/null; sleep 0.2; echo $(( $(tmux -L "$socket" show -gv @writes) - 1 )); }
tool='{"model":"claude-opus-5-5","tool_name":"Bash","tool_input":{"command":"go vet ./..."}}'
hook shop:server "$tool" busy -i -a claude
same "writes: the same tool call again" "$(writes hook shop:server "$tool" busy -i -a claude)" "0"
same "writes: a tool call ended, the agent works on (PostToolUse)" "$(writes hook shop:server '{}' busy -a claude)" "0"
same "writes: another tool, only it" "$(writes hook shop:server '{"model":"claude-opus-5-5","tool_name":"Read","tool_input":{"file_path":"/w/a.go"}}' busy -i -a claude)" "1"
hook shop:tests "$line_json" line -a claude
same "writes: the same status line of Claude again" "$(writes hook shop:tests "$line_json" line -a claude)" "0"
same "writes: the periodic status, nothing changed (the limits line too)" "$(writes env TMUX="$asock,0,0" "$attention" status)" "0"
same "writes: entering a window without ✓ or ✗" "$(writes env TMUX="$asock,0,0" "$attention" seen -t shop:server)" "0"
same "writes: a subagent stopped when none runs" "$(writes hook shop:server '{}' sub stop)" "0"
TMUX="$asock,0,0" "$attention" clear -t shop:server
same "writes: clear of a closed agent" "$(writes env TMUX="$asock,0,0" "$attention" clear -t shop:server)" "0"
tmux -L "$socket" set-hook -gu after-set-option
tmux -L "$socket" kill-server
echo "TREE_AGENTS_OK"

step "fzf popups: the normal mode of the nvim pickers (j / k, i, Esc)"
# The binds are fzf transforms that read the prompt; run them as fzf would.
normal_run() {
  zsh -c 'source "$1"; key=$2; prompt=$3
    for ((i = 1; i <= ${#fzf_normal_binds}; i += 2)); do
      b=${fzf_normal_binds[i+1]}; [[ $b == "$key:"* ]] && bind=${b#$key:}
    done
    FZF_PROMPT=$prompt zsh -c "${bind#transform:}"' _ "$here/fzf-normal.zsh" "$1" "$2"
}
same "the list opens in the normal mode" "$(zsh -c 'source "$1"; fzf_normal_prompt вид' _ "$here/fzf-normal.zsh")" "вид ·N › "
same "j moves in the normal mode" "$(normal_run j 'вид ·N › ')" "down"
same "j types while typing" "$(normal_run j 'вид › ')" "put(j)"
same "k, g, l, q, h" "$(normal_run k 'вид ·N › ') $(normal_run g 'вид ·N › ') $(normal_run l 'вид ·N › ') $(normal_run q 'вид ·N › ') [$(normal_run h 'вид ·N › ')]" "up first accept abort []"
same "Esc leaves typing for the normal mode, the base kept" "$(normal_run esc 'вид › ')" "change-prompt(вид ·N › )"
same "Esc in the normal mode closes" "$(normal_run esc 'вид ·N › ')" "abort"
same "i types again" "$(normal_run i 'вид ·N › ')" "change-prompt(вид › )"
same "i while typing is a letter" "$(normal_run i 'вид › ')" "put(i)"
same "without a base" "$(normal_run esc '› ') $(normal_run i '·N › ')" "change-prompt(·N › ) change-prompt(› )"
for picker in view projects; do
  has "$picker uses the normal mode" "$(cat "$here/$picker")" 'fzf-normal.zsh'
done
echo "FZF_NORMAL_OK"

step "view: windows of several sessions on one screen (prefix S)"
view="$here/view"
tmux -L "$socket" kill-server 2>/dev/null || true
tmux -L "$socket" -f "$here/tmux.conf" new-session -d -s shop -n editor -x 120 -y 30 -c "$work"
for w in server tests; do tmux -L "$socket" new-window -d -t shop -n "$w" -c "$work"; done
tmux -L "$socket" new-session -d -s billing -n tests -x 120 -y 30 -c "$work"
tmux -L "$socket" new-session -d -s mono -n editor -x 120 -y 30 -c "$work"
tmux -L "$socket" split-window -d -h -t mono:editor -c "$work"
asock="$(tmux -L "$socket" display -p '#{socket_path}')"
TMUX="$asock,0,0" TMUX_PANE="$(pane_of shop:tests)" "$attention" wait -a codex
tmux -L "$socket" set-option -w -t shop:tests @agent_tokens 61k
tmux -L "$socket" set-option -w -t shop:tests @attention_what 'Bash: make test'
tmux -L "$socket" set-option -w -t shop:tests @agent_subs 2
for o in "@agent_model gpt-5.3 codex" "@agent_effort high" "@agent_tool Edit: main.go" "@agent_last Done, PR ##7" "@agent_title A title" "@agent_window 272000" "@agent_fill 44"; do
  tmux -L "$socket" set-option -w -t shop:tests "${o%% *}" "${o#* }"
done
view_since="$(tmux -L "$socket" show -wv -t shop:tests @attention_since)"
mono_layout="$(tmux -L "$socket" display -p -t mono:editor '#{window_layout}')"
has "prefix S toggles the view" "$(tmux -L "$socket" list-keys -T prefix S)" 'view toggle'
# The badge of the view is a format of status-right (@status_view): it
# comes and goes with the session of the view, no process.
has "status-right names the view" "$(tmux -L "$socket" show -gv status-right)" '#{E:@status_view}'
same "no view: no badge" "$(tmux -L "$socket" display -p -t shop:tests '#{E:@status_view}')" ""
TMUX="$asock,0,0" "$view" make shop:tests billing:tests mono:editor
same "the view holds the panes of the three windows" "$(tmux -L "$socket" list-panes -t view -F '#{@view_origin}' | sort | tr '\n' ' ')" "billing:tests mono:editor mono:editor shop:tests "
same "the windows left their sessions, a stub keeps a session alive" "$(tmux -L "$socket" list-windows -a -F '#{session_name}:#{window_index}=#{window_name}' | tr '\n' ' ')" "billing:1=· mono:1=· shop:1=editor shop:2=server view:1=view "
same "the view window names its panes" "$(tmux -L "$socket" show -wv -t view:1 pane-border-status)" "top"
same "the badge while the view is open" "$(tmux -L "$socket" display -p -t shop:tests '#{E:@status_view}')" "#[fg=#1e1e2e,bg=#89b4fa,bold] view #[default] "
has "the record of where each window came from" "$(cat "$work/state/dev/view")" "$(printf 'W\t%s\tshop\t3\ttests' "$(tmux -L "$socket" display -p -t view:1.3 '#{@view_origin}' >/dev/null; echo '@2')")"
if TMUX="$asock,0,0" "$view" make billing:tests 2>/dev/null; then echo "a second view must be refused" >&2; exit 1; fi
TMUX="$asock,0,0" "$view" back
same "back: every window in its session at its index, the stubs gone, the view gone" "$(tmux -L "$socket" list-windows -a -F '#{session_name}:#{window_index}=#{window_name}:#{window_panes}' | tr '\n' ' ')" "billing:1=tests:1 mono:1=editor:2 shop:1=editor:1 shop:2=server:1 shop:3=tests:1 "
same "the layout of a split window is back" "$(tmux -L "$socket" display -p -t mono:editor '#{window_layout}')" "$mono_layout"
same "the attention mark is back" "$(tmux -L "$socket" show -wv -t shop:tests @attention)" "wait"
same "the agent, its tokens, the request, the time and the subagents are back" "$(tmux -L "$socket" display -p -t shop:tests '#{@agent} #{@agent_tokens} #{@attention_what} #{@attention_since} #{@agent_subs}')" "codex 61k Bash: make test $view_since 2"
same "its model, effort, tool, last answer, title and context are back" "$(tmux -L "$socket" display -p -t shop:tests '#{@agent_model}|#{@agent_effort}|#{@agent_tool}|#{@agent_last}|#{@agent_title}|#{@agent_window}|#{@agent_fill}')" "gpt-5.3 codex|high|Edit: main.go|Done, PR ##7|A title|272000|44"
same "no origin marks left on the panes" "$(tmux -L "$socket" list-panes -a -F '#{@view_origin}' | tr -d '\n')" ""
[[ -f "$work/state/dev/view" ]] && { echo "the record must go with the view" >&2; exit 1; }
# From the tree: the marks come one by one, the view is built when they stop.
TMUX="$asock,0,0" "$view" pick shop:tests
TMUX="$asock,0,0" "$view" pick billing:tests
sleep 1.2
same "pick: the view from the tagged windows" "$(tmux -L "$socket" list-panes -t view -F '#{@view_origin}' | sort | tr '\n' ' ')" "billing:tests shop:tests "
TMUX="$asock,0,0" "$view" back
same "and back" "$(tmux -L "$socket" list-windows -a -F '#{session_name}:#{window_index}' | tr '\n' ' ')" "billing:1 mono:1 shop:1 shop:2 shop:3 "
# renumber-windows: the neighbours moved down when a window left; two middle
# windows of six come back exactly where they were.
tmux -L "$socket" new-session -d -s six -n editor -x 120 -y 30 -c "$work"
for w in server tests infra shell git; do tmux -L "$socket" new-window -d -t six -n "$w" -c "$work"; done
TMUX="$asock,0,0" "$view" make six:tests six:shell
same "the rest renumbered meanwhile" "$(tmux -L "$socket" list-windows -t six -F '#{window_index}=#{window_name}' | tr '\n' ' ')" "1=editor 2=server 3=infra 4=git "
TMUX="$asock,0,0" "$view" back
same "the order of the session is back" "$(tmux -L "$socket" list-windows -t six -F '#{window_index}=#{window_name}' | tr '\n' ' ')" "1=editor 2=server 3=tests 4=infra 5=shell 6=git "
TMUX="$asock,0,0" "$view" make six:git
TMUX="$asock,0,0" "$view" back
same "the last window comes back last" "$(tmux -L "$socket" list-windows -t six -F '#{window_index}=#{window_name}' | tr '\n' ' ')" "1=editor 2=server 3=tests 4=infra 5=shell 6=git "
# A target that is no window: refused before anything moves (tmux itself
# answers an empty id, or another window of the session, for a bad target).
if TMUX="$asock,0,0" "$view" make six:tests nosuch:1 2>/dev/null; then echo "a missing window must be refused" >&2; exit 1; fi
if TMUX="$asock,0,0" "$view" make six:tests six:9 2>/dev/null; then echo "a missing index must be refused" >&2; exit 1; fi
same "nothing moved, no view" "$(tmux -L "$socket" list-windows -a -F '#{session_name}' | sort -u | tr '\n' ' ')" "billing mono shop six "
has "the error is logged" "$(cat "$work/state/dev/view.log")" "нет окна nosuch:1"
# The record lost while a view is open: back brings the panes home by their labels.
TMUX="$asock,0,0" "$view" make six:tests billing:tests
rm -f "$work/state/dev/view"
TMUX="$asock,0,0" "$view" back
same "recovered by the labels: the windows are back, the stub and the view gone" "$(tmux -L "$socket" list-windows -a -F '#{session_name}:#{window_name}' | sort | tr '\n' ' ')" "billing:tests mono:editor shop:editor shop:server shop:tests six:editor six:git six:infra six:server six:shell six:tests "
has "the tree counts windows in English" "$(tmux -L "$socket" show -gv @tree_format)" 'session_windows} windows'
tmux -L "$socket" kill-server
echo "VIEW_OK"

printf '\nTMUX_VERIFY_OK\n'
