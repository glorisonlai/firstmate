# OMP

Verified on 2026-08-31 with OMP CLI documentation and live process identity from an OMP-launched Firstmate session.

## Operating facts

| Fact | Value |
|---|---|
| Busy state | A Firstmate-written trusted extension listens for `agent_start` and `agent_settled`, with `ctx.isIdle()` confirmation before marking idle. |
| Exit command | `/quit`. |
| Interrupt | Single Escape. |
| Skill invocation | Normal OMP skill discovery applies; use natural language unless the exact command has been verified for that skill. |
| Model flag | `--model <model>`. |
| Effort flag | `--thinking <low\|medium\|high\|xhigh\|max>`. |
| Model discovery | `omp models`, with availability depending on the active OMP profile, config, and auth broker. |

OMP launches use `omp --yolo` plus one positional launch-brief argument.
`../../../bin/fm-spawn.sh` clears inherited Claude, Cursor, Pi, Grok, and parent OMP tool-bridge markers at the launch boundary, so a child process reports its own OMP session rather than the spawner's session.
The worker extension is written under `state/<task>.omp-ext.ts` and passed with `--trusted-extension` so a fresh worktree does not require project-local extension trust before busy-state and turn-end events can fire.

## Primary integration

OMP primary sessions use the bounded foreground checkpoint protocol in `../../../docs/supervision-protocols/omp.md`.
This matches Codex's foreground shape: OMP cannot reason while a foreground tool call is running, so the checkpoint is bounded and returns control regularly for user messages and queued notifications.

Process identity is owned by `../../../bin/fm-omp-lib.sh`.
The common live shape is `bun /path/to/omp`; session-lock ancestry and harness detection recognize that Bun launcher as `omp` without accepting unrelated Bun scripts.
OMP tool subprocesses also carry `PI_SESSION_FILE`, `PI_TOOL_BRIDGE_SESSION`, and `PI_TOOL_BRIDGE_URL`; `../../../bin/fm-harness.sh` uses those together, before inherited `CLAUDECODE`, so an OMP session launched from a Claude-marked environment still resolves to `omp`.
