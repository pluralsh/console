package acp

// AIR async task updates (claude-agent-acp with the `asyncTasks` capability): the lifecycle of work an agent runs in
// the background, such as a backgrounded Bash command or a Monitor. A turn can end while such a task runs, and the
// agent starts a turn of its own when it ends, so the box must stay awake for it.
const (
	AsyncTaskSpawned     = "async_task_spawned"
	AsyncTaskProgress    = "async_task_progress"
	AsyncTaskStateUpdate = "async_task_state_update"
)

// StateAsyncTask is the ChangeState kind of an async task's spawn or state update. Its payload is the agent's update.
const StateAsyncTask = "async_task"

// AsyncTaskEnded reports whether an async task state is terminal.
func AsyncTaskEnded(state string) bool {
	switch state {
	case StatusCompleted, StatusFailed, "stopped":
		return true
	}
	return false
}

// asyncTask normalizes an async task update. Progress carries display fields only, so it's dropped.
func asyncTask(target string, lineage *Lineage, update Object) []Change {
	if Str(update, "sessionUpdate") == AsyncTaskProgress || Str(update, "asyncTaskId") == "" {
		return nil
	}
	return []Change{{Kind: ChangeState, SessionID: target, Subagent: lineage, StateKind: StateAsyncTask, Payload: copyObject(update)}}
}
