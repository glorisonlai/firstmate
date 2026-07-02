#!/usr/bin/env bash
# Shared terminal target helpers for firstmate.
#
# tmux targets keep their existing shape: <session>:fm-<id>.
# Cmux workspace targets use: cmux:<workspace-ref>:fm-<id>, where
# <workspace-ref> is the handle printed by `cmux new-workspace` (for example,
# workspace:2). The final fm-<id> segment keeps existing task-id extraction
# logic working.

fm_target_is_cmux() {
  case "$1" in cmux:*) return 0 ;; *) return 1 ;; esac
}

fm_target_cmux_workspace() {
  local target=$1 rest
  rest=${target#cmux:}
  rest=${rest%:fm-*}
  [ -n "$rest" ] || return 1
  printf '%s\n' "$rest"
}

fm_cmux_new_workspace() {  # <name> <cwd>
  local name=$1 cwd=$2 out ws ready i
  # Must pass --focus true (explicitly, not the default): cmux allocates a
  # workspace's terminal surface lazily on first selection. An unfocused (or
  # merely default-focus) workspace never becomes selected while the user is
  # active elsewhere, so its surface is never rendered - keystrokes vanish and
  # read-screen fails with "surface not found". Selecting it instantiates the
  # surface, which then stays live and readable after selection moves away.
  # The cost is that spawning briefly takes cmux's selection; that is inherent
  # to how cmux allocates terminal surfaces.
  out=$(cmux --id-format both new-workspace --name "$name" --cwd "$cwd" --focus true 2>&1) || {
    printf '%s\n' "$out" >&2
    return 1
  }
  ws=$(printf '%s\n' "$out" | grep -oE 'workspace:[^[:space:]",}]+' | head -1)
  if [ -z "$ws" ]; then
    printf 'error: cmux new-workspace did not print a workspace ref; output was:\n%s\n' "$out" >&2
    return 1
  fi
  # Wait for the terminal surface to come up before returning, so callers can
  # reliably send keys and read the screen instead of racing surface creation.
  ready=""
  for i in $(seq 1 "${FM_CMUX_SURFACE_TIMEOUT:-30}"); do
    if cmux read-screen --workspace "$ws" --lines 1 >/dev/null 2>&1; then ready=1; break; fi
    sleep 1
  done
  if [ -z "$ready" ]; then
    printf 'error: cmux workspace %s terminal surface did not come up within %ss\n' "$ws" "${FM_CMUX_SURFACE_TIMEOUT:-30}" >&2
    return 1
  fi
  printf '%s\n' "$ws"
}

fm_target_send_text() {  # <target> <text>
  local target=$1 text=$2 ws
  if fm_target_is_cmux "$target"; then
    ws=$(fm_target_cmux_workspace "$target") || return 1
    # cmux send interprets \n, \r and \t in the payload as key events (Enter /
    # Tab). Double every backslash so a literal backslash-escape in the command
    # text (e.g. a probe's printf '%s\n') is sent verbatim rather than splitting
    # the command; Enter is delivered separately via fm_target_send_key.
    text=${text//\\/\\\\}
    cmux send --workspace "$ws" -- "$text"
  else
    tmux send-keys -t "$target" -l "$text"
  fi
}

fm_target_send_key() {  # <target> <key>
  local target=$1 key=$2 ws
  if fm_target_is_cmux "$target"; then
    ws=$(fm_target_cmux_workspace "$target") || return 1
    case "$key" in
      Enter|enter) key=enter ;;
      Escape|Esc|escape) key=escape ;;
      C-*) key="ctrl+$(printf '%s' "${key#C-}" | tr '[:upper:]' '[:lower:]')" ;;
    esac
    cmux send-key --workspace "$ws" "$key"
  else
    tmux send-keys -t "$target" "$key"
  fi
}

fm_target_capture_tail() {  # <target> <lines>
  local target=$1 lines=${2:-40} ws
  if fm_target_is_cmux "$target"; then
    ws=$(fm_target_cmux_workspace "$target") || return 1
    cmux read-screen --workspace "$ws" --lines "$lines"
  else
    tmux capture-pane -p -t "$target" -S "-$lines"
  fi
}

fm_target_readable() {  # <target>
  local target=$1 ws
  if fm_target_is_cmux "$target"; then
    ws=$(fm_target_cmux_workspace "$target") || return 1
    cmux read-screen --workspace "$ws" --lines 1 >/dev/null 2>&1
  else
    tmux display-message -p -t "$target" '#{pane_id}' >/dev/null 2>&1
  fi
}

fm_target_is_busy() {  # <target> [busy-regex]
  local target=$1 regex=${2:-${FM_BUSY_REGEX:-${FM_TMUX_BUSY_REGEX_DEFAULT:-'esc (to )?interrupt|Working\.\.\.|Ctrl\+c:cancel'}}} tail40
  tail40=$(fm_target_capture_tail "$target" 40 2>/dev/null) || return 1
  printf '%s' "$tail40" | grep -v '^[[:space:]]*$' | tail -6 | grep -qiE "$regex"
}

fm_target_close() {  # <target>
  local target=$1 ws
  [ -n "$target" ] || return 0
  if fm_target_is_cmux "$target"; then
    ws=$(fm_target_cmux_workspace "$target") || return 0
    cmux close-workspace --workspace "$ws" 2>/dev/null || true
  else
    tmux kill-window -t "$target" 2>/dev/null || true
  fi
}
