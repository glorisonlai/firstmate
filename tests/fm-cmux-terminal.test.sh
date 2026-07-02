#!/usr/bin/env bash
# Behavior tests for the Cmux terminal backend.
#
# These use a fake `cmux` CLI, so they do not launch the real app. The tests pin:
#   - fm-spawn creates a Cmux workspace target and records terminal=cmux.
#   - the Cmux worktree cwd probe still feeds the normal isolation guard.
#   - fm-send and fm-peek resolve bare fm-<id> targets through cmux metadata.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TMP_ROOT=$(fm_test_tmproot fm-cmux-terminal)

make_repo() {
  local dir=$1
  fm_git_init_commit "$dir"
  cd "$dir" && pwd
}

make_fake_cmux() {
  local dir=$1 fakebin
  fakebin=$(fm_fakebin "$dir")
  cat > "$fakebin/cmux" <<'SH'
#!/usr/bin/env bash
set -u
log=${FM_FAKE_CMUX_LOG:-/dev/null}
printf 'cmux %s\n' "$*" >> "$log"

if [ "${1:-}" = "--id-format" ]; then
  shift 2
fi

case "${1:-}" in
  new-workspace)
    printf '%s\n' "${FM_FAKE_CMUX_WORKSPACE:-workspace:7}"
    ;;
  send)
    text=
    for arg in "$@"; do text=$arg; done
    case "$text" in
      *'printf'*'PWD'*' > '*)
        file=$(printf '%s\n' "$text" | sed -n "s/.*> '\([^']*\)'.*/\1/p")
        [ -n "$file" ] && printf '%s\n' "${FM_FAKE_CMUX_PWD:-}" > "$file"
        ;;
    esac
    ;;
  send-key)
    ;;
  read-screen)
    cat "${FM_FAKE_CMUX_SCREEN:-/dev/null}" 2>/dev/null || true
    ;;
  close-workspace)
    ;;
  *)
    ;;
esac
exit 0
SH
  chmod +x "$fakebin/cmux"
  # Fake treehouse: the cmux backend leases the worktree in-process now, so
  # `treehouse get --lease` must print only the worktree path to stdout.
  cat > "$fakebin/treehouse" <<'SH'
#!/usr/bin/env bash
set -u
log=${FM_FAKE_TREEHOUSE_LOG:-/dev/null}
printf 'treehouse %s\n' "$*" >> "$log"
case "${1:-}" in
  get) printf '%s\n' "${FM_FAKE_TREEHOUSE_WT:-}" ;;
esac
exit 0
SH
  chmod +x "$fakebin/treehouse"
  : > "$dir/cmux.log"
  : > "$dir/treehouse.log"
  : > "$dir/screen.txt"
  printf '%s\n' "$fakebin"
}

test_spawn_cmux_workspace() {
  local home proj wt fakebin log out status meta
  home="$TMP_ROOT/spawn-home"
  proj=$(make_repo "$TMP_ROOT/spawn-proj")
  wt="$TMP_ROOT/spawn-wt"
  git -C "$proj" worktree add -q --detach "$wt" >/dev/null 2>&1
  mkdir -p "$home/data/cmux-spawn-a1"
  printf 'brief\n' > "$home/data/cmux-spawn-a1/brief.md"

  fakebin=$(make_fake_cmux "$TMP_ROOT/spawn-fake")
  log="$TMP_ROOT/spawn-fake/cmux.log"
  thlog="$TMP_ROOT/spawn-fake/treehouse.log"
  out=$(FM_ROOT_OVERRIDE='' FM_HOME="$home" \
    FM_STATE_OVERRIDE="$home/state" FM_DATA_OVERRIDE="$home/data" \
    FM_PROJECTS_OVERRIDE="$home/projects" FM_CONFIG_OVERRIDE="$home/config" \
    FM_CREW_TERMINAL=cmux FM_SPAWN_NO_GUARD=1 \
    FM_FAKE_CMUX_LOG="$log" FM_FAKE_TREEHOUSE_LOG="$thlog" FM_FAKE_TREEHOUSE_WT="$wt" \
    PATH="$fakebin:$PATH" \
    "$ROOT/bin/fm-spawn.sh" cmux-spawn-a1 "$proj" codex 2>&1)
  status=$?

  expect_code 0 "$status" "cmux spawn should succeed against an isolated worktree"
  assert_contains "$out" "window=cmux:workspace:7:fm-cmux-spawn-a1" "spawn did not report the cmux workspace target"
  meta="$home/state/cmux-spawn-a1.meta"
  assert_contains "$(cat "$meta")" "terminal=cmux" "spawn meta did not record terminal=cmux"
  assert_contains "$(cat "$meta")" "worktree=$wt" "spawn meta did not record the leased worktree"
  # Worktree is leased deterministically in-process, not by typing into the shell.
  assert_contains "$(cat "$thlog")" "treehouse get --lease --lease-holder fm-cmux-spawn-a1" "spawn did not lease the worktree via treehouse"
  # Workspace opens directly IN the leased worktree, and with --focus true: cmux
  # allocates the terminal surface lazily on first selection, so an unfocused (or
  # default-focus) workspace never gets a live terminal while the user is active
  # elsewhere.
  assert_contains "$(cat "$log")" "new-workspace --name fm-cmux-spawn-a1 --cwd $wt --focus true" "spawn did not open a named, focused cmux workspace in the worktree"
  case "$(cat "$log")" in
    *"--focus false"*) fail "spawn must not create the cmux workspace unfocused (surface stays unallocated)" ;;
    *"-- treehouse get"*) fail "spawn must not type treehouse get into the cmux workspace (it leases in-process)" ;;
  esac
  # Surface-readiness poll before any keystrokes.
  assert_contains "$(cat "$log")" "read-screen --workspace workspace:7 --lines 1" "spawn did not wait for the cmux terminal surface to come up"
  # The agent launch command is sent into the ready workspace.
  assert_contains "$(cat "$log")" "send --workspace workspace:7 -- codex " "spawn did not send the agent launch into the cmux workspace"
  pass "fm-spawn: Cmux backend leases a worktree and launches the agent inside it"
}

test_send_and_peek_cmux_target() {
  local home fakebin log screen out status
  home="$TMP_ROOT/send-home"
  mkdir -p "$home/state"
  cat > "$home/state/cmux-send-b2.meta" <<'EOF'
window=cmux:workspace:9:fm-cmux-send-b2
worktree=/tmp/fake
project=/tmp/fake
harness=codex
terminal=cmux
kind=ship
EOF
  touch "$home/state/.last-watcher-beat"

  fakebin=$(make_fake_cmux "$TMP_ROOT/send-fake")
  log="$TMP_ROOT/send-fake/cmux.log"
  screen="$TMP_ROOT/send-fake/screen.txt"
  printf 'hello from cmux\n' > "$screen"

  out=$(FM_HOME="$home" FM_FAKE_CMUX_LOG="$log" FM_FAKE_CMUX_SCREEN="$screen" PATH="$fakebin:$PATH" \
    "$ROOT/bin/fm-send.sh" fm-cmux-send-b2 "please continue" 2>&1)
  status=$?
  expect_code 0 "$status" "fm-send should submit to a cmux workspace"
  [ -z "$out" ] || fail "fm-send should stay quiet on successful cmux send: $out"
  assert_contains "$(cat "$log")" "send --workspace workspace:9 -- please continue" "fm-send did not use cmux send"
  assert_contains "$(cat "$log")" "send-key --workspace workspace:9 enter" "fm-send did not press Enter through cmux"

  out=$(FM_HOME="$home" FM_FAKE_CMUX_LOG="$log" FM_FAKE_CMUX_SCREEN="$screen" PATH="$fakebin:$PATH" \
    "$ROOT/bin/fm-peek.sh" fm-cmux-send-b2 10 2>&1)
  status=$?
  expect_code 0 "$status" "fm-peek should read a cmux workspace"
  assert_contains "$out" "hello from cmux" "fm-peek did not read the cmux screen"
  assert_contains "$(cat "$log")" "read-screen --workspace workspace:9 --lines 10" "fm-peek did not call cmux read-screen"
  pass "fm-send/fm-peek: bare task targets resolve to Cmux workspaces"
}

test_spawn_cmux_workspace
test_send_and_peek_cmux_target
