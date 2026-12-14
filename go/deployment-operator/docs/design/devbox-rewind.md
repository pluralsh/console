# Devbox: edit a prior message and redrive the thread

Status: proposal. Follows the optimistic prompt work (#4875), which gives every prompt a client `promptId` that the
box stamps on the user message entity.

## Goal

Click a prior user message, edit it, and have the thread continue from there as if the later history never
happened: the transcript after that message is gone, the workspace (files and commits) is back to how it was when
that prompt was sent, and the edited text runs as a new prompt. New devboxes only; a box without the capability
reports `UNSUPPORTED` and the UI hides the edit affordance.

## What the box can and can't do today

- ACP has `session/new`, `session/load`, `session/fork` and `session/cancel`, but nothing that truncates a session
  or forks it at a point. `session/fork` copies the whole session.
- The agents keep their own stores in different shapes: JSONL for Claude, Codex and Pi, chat files for Gemini,
  SQLite for OpenCode (see `agents/sessionseed.go`). Cutting each one at a turn boundary would be five
  agent-specific, version-fragile implementations that tests here can't exercise.
- The transcript store (`transcript.Store`) is keyed by (session, position) and already supports `Copy`, so
  history up to a position can be reproduced under another session.
- Prompts already have stable ids, and each turn starts in `agents/prompts.go`, which is the natural place for a
  checkpoint.

## Design

### 1. Per-turn checkpoint (daemon)

When a prompt's turn starts, record a checkpoint keyed by `(thread, promptId)` for each repository the thread works
in (its worktrees, or its cwd checkout):

- `head`: the commit `HEAD` pointed at (and the branch name, if any).
- `snapshot`: a commit of the whole working tree including untracked files, made without touching the user's index
  or branch (`GIT_INDEX_FILE=<tmp> git add -A && git write-tree && git commit-tree -p HEAD`), and pinned at
  `refs/devbox/checkpoints/<thread>/<promptId>` so gc keeps it.
- the transcript position of the prompt's user message.

The records live in the daemon's state database next to the transcript. Pinned refs are deleted with the thread, and
checkpoints older than the thread's newest N (default 50) are pruned. Ignored files are not captured.

### 2. Rewind RPC

`Control.RewindThread(thread, prompt_id, text, attachments?)`, forwarded gateway to daemon like `ForkThread`.
Capability `rewind`, advertised on the box's agents, so older boxes answer `UNSUPPORTED`.

The daemon, holding the manager lock for the thread:

1. Cancels the running turn and drops the thread's queued prompts.
2. For each repo in the checkpoint: `git reset --hard <head>`, `git clean -fd`, then
   `git checkout <snapshot> -- .` to put the working-tree changes back. Fails the whole rewind, leaving the thread
   untouched, if a repo has been moved off its branch in a way that can't be reset, or the checkpoint is missing.
3. Replaces the thread's agent session with a fresh `session/new` in the same cwd (config options, model and
   autonomy carried over), since ACP can't cut the old one.
4. Copies the transcript entities **before** the target user message from the old session to the new one
   (`transcript.Copy` bounded by position), and deletes the old session's transcript.
5. Starts the edited text as a new prompt on the new session, with a first-turn preamble holding the conversation
   so far (user and agent messages, tool calls reduced to name and outcome), so the agent has the context. This is
   the one lossy step: the agent sees a faithful summary of the earlier turns, not its own native tool-result
   history.

The thread keeps its id, so the UI, links and subscriptions are unchanged. Its `sessionId` changes, and console
treats that like a resumed session: reload the timeline.

### 3. Console

- `rewindDevboxThread(id: ID!, promptId: String!, prompt: String, content: [...], attachments: [Upload],
  newPromptId: String)`: `Threads.rewind_thread/…`, gated on `:prompt` like sending, calls `Control.rewind_thread`.
  The thread's stored `entity_count`, queue and error are reset from the box's reply, and a `:update` notify goes
  out as for other thread changes.
- The box's reply and a `capabilities` flag on the agent (`rewind`) reach the UI the same way `fork` does.

### 4. UI

- Hovering a user message shows an edit affordance (only when the agent supports rewind and the message has a
  checkpoint); clicking turns the message into an inline composer, as in Cursor.
- A confirmation states what's lost: "Messages after this one are removed and files go back to how they were
  then". Saving calls the mutation, optimistically trims the transcript at that message and shows the edited text
  as a pending prompt (the machinery from #4875).
- Messages sent before checkpoints existed have none, so can't be edited.

## Order of work

1. Proto: `RewindThreadRequest/Response`, the `rewind` capability and `UNSUPPORTED` handling, in `control.proto`,
   `gateway.proto` and `daemon.proto`; regenerate Go, Elixir and KAS bindings (needs `protoc` plus the plugins).
2. Daemon: checkpoint recording, `gitutil` snapshot/restore, `Manager.RewindThread`, tests with the fake ACP agent
   and a temp git repo.
3. Gateway and KAS: forward the RPC.
4. Console: `Control.rewind_thread`, `Threads.rewind_thread`, GraphQL.
5. UI.

## Open questions

- Replay preamble vs. exact context: exactness would need agent-specific session truncation (Claude, Codex and Pi
  are append-only JSONL, so a byte offset recorded per turn would work for those three). Worth adding later behind
  the same RPC for the agents where it's safe, with the preamble as the fallback.
- Repos outside the thread's worktrees (changes made elsewhere on the box) are not rewound.
