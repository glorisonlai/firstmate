#!/usr/bin/env bash
# OMP process identity helpers.
#
# OMP's installed launcher is commonly a Bun script (observed: comm=bun,
# args="bun ~/.bun/bin/omp"), so basename-only process checks miss it. Keep the
# exact wrapper rule here so harness detection, session-lock ancestry, and tmux
# liveness classify the same process shape.

fm_omp_path_is_omp() {  # <path>
  local path=${1:-} base
  [ -n "$path" ] || return 1
  base=${path##*/}
  base=${base#-}
  [ "$base" = omp ]
}

fm_omp_env_matches() {
  # OMP tool subprocesses carry a session file and bridge endpoint. Requiring both
  # keeps ordinary PI_* configuration variables from claiming OMP identity.
  [ -n "${PI_SESSION_FILE:-}" ] || return 1
  [ -n "${PI_TOOL_BRIDGE_SESSION:-}" ] || return 1
  [ -n "${PI_TOOL_BRIDGE_URL:-}" ] || return 1
}

fm_omp_interpreter_args_match() {  # <args>
  local args=${1:-} word glob_was_off=0
  [ -n "$args" ] || return 1
  case $- in *f*) glob_was_off=1 ;; esac
  set -f
  # shellcheck disable=SC2086 # process args are intentionally tokenized to inspect the interpreter script path
  set -- $args
  [ "$glob_was_off" -eq 1 ] || set +f
  [ "$#" -gt 0 ] || return 1
  shift
  while [ "$#" -gt 0 ]; do
    word=$1
    case "$word" in
      --) shift; break ;;
      -*) shift; continue ;;
    esac
    fm_omp_path_is_omp "$word"
    return $?
  done
  return 1
}

fm_omp_process_matches() {  # <comm> <args> [interpreter-script-path]
  local comm=${1:-} args=${2:-} interpreter_script=${3:-} base
  base=${comm##*/}
  base=${base#-}
  [ "$base" = omp ] && return 0
  case "$base" in
    bun|node|nodejs)
      fm_omp_path_is_omp "$interpreter_script" && return 0
      fm_omp_interpreter_args_match "$args" && return 0
      ;;
  esac
  return 1
}
