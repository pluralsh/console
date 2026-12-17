package agents

import (
	"os"
	"path/filepath"
	"strings"
	"time"
)

// TaskRef is an async task the agent reports running: its id and, when the agent says, its output file.
type TaskRef struct {
	ID         string
	OutputFile string
}

// TaskProcesses reports which of the tasks some process still runs, and whether it could tell at all: a task with
// no process left has ended whatever the agent says.
type TaskProcesses func(tasks []TaskRef) (held map[string]bool, ok bool)

// taskScanInterval is how often the daemon looks for the processes of async tasks.
const taskScanInterval = 5 * time.Second

// claudeTaskOutputDir is the directory Claude Code writes every command's output into, one <task id>.output file per
// command, which the command's shell and everything it starts hold open until they exit.
const claudeTaskOutputDir = "/tasks/"

// ScanTaskProcesses finds the tasks' processes by their open output files in /proc: Claude Code runs a background
// command or Monitor with its output going to <session dir>/tasks/<task id>.output, which the command's shell and
// its children hold open while they run.
func ScanTaskProcesses(tasks []TaskRef) (map[string]bool, bool) {
	byPath := make(map[string]string, len(tasks))
	byID := make(map[string]bool, len(tasks))
	for _, t := range tasks {
		byID[t.ID] = true
		if t.OutputFile != "" {
			byPath[filepath.Clean(t.OutputFile)] = t.ID
		}
	}
	procs, err := os.ReadDir("/proc")
	if err != nil {
		return nil, false
	}
	held := map[string]bool{}
	for _, p := range procs {
		if !isPID(p.Name()) {
			continue
		}
		dir := filepath.Join("/proc", p.Name(), "fd")
		fds, err := os.ReadDir(dir)
		if err != nil {
			// gone, or not ours to read: a task's processes run as the daemon's user
			continue
		}
		for _, fd := range fds {
			target, err := os.Readlink(filepath.Join(dir, fd.Name()))
			if err != nil {
				continue
			}
			target = strings.TrimSuffix(target, " (deleted)")
			if id, ok := byPath[target]; ok {
				held[id] = true
				continue
			}
			if id := taskIDOfOutput(target); id != "" && byID[id] {
				held[id] = true
			}
		}
	}
	return held, true
}

// taskIDOfOutput is the task id of a Claude Code task output path, or "".
func taskIDOfOutput(path string) string {
	i := strings.LastIndex(path, claudeTaskOutputDir)
	if i < 0 || !strings.HasSuffix(path, ".output") {
		return ""
	}
	id := strings.TrimSuffix(path[i+len(claudeTaskOutputDir):], ".output")
	if id == "" || strings.Contains(id, "/") {
		return ""
	}
	return id
}

func isPID(name string) bool {
	if name == "" {
		return false
	}
	for _, r := range name {
		if r < '0' || r > '9' {
			return false
		}
	}
	return true
}

// verifyTasksDue runs verifyTasks at most every taskScanInterval.
func (m *Manager) verifyTasksDue() {
	m.mu.Lock()
	now := m.clock.Now()
	due := now.Sub(m.lastTaskScan) >= taskScanInterval
	if due {
		m.lastTaskScan = now
	}
	m.mu.Unlock()
	if due {
		m.verifyTasks()
	}
}

// verifyTasks checks the agents' async tasks against their processes. A task whose process was found is verified;
// once no process holds it any more it has ended, and is dropped even though the agent never said so (Claude Code
// reports no end for a Monitor that expires). A task whose process was never found is left to the agent's word and
// asyncTaskMax: not finding a process is no proof it ended. The scan runs outside the lock.
func (m *Manager) verifyTasks() {
	if m.opts.TaskProcesses == nil {
		return
	}
	type ref struct{ session, id string }
	var refs []ref
	var tasks []TaskRef
	m.mu.Lock()
	for _, s := range m.sessions {
		if !s.attached {
			continue
		}
		for id, task := range s.tasks {
			// v2 background items are relisted in full by every state_update: the agent's word is current
			if strings.HasPrefix(id, v2BackgroundPrefix) {
				continue
			}
			refs = append(refs, ref{session: s.id, id: id})
			tasks = append(tasks, TaskRef{ID: id, OutputFile: task.outputFile})
		}
	}
	m.mu.Unlock()
	if len(tasks) == 0 {
		return
	}
	held, ok := m.opts.TaskProcesses(tasks)
	if !ok {
		return
	}

	m.mu.Lock()
	defer m.mu.Unlock()
	for _, r := range refs {
		s := m.sessions[r.session]
		if s == nil || !s.attached {
			continue
		}
		task, live := s.tasks[r.id]
		if !live {
			continue
		}
		switch {
		case held[r.id] && !task.verified:
			task.verified = true
			s.tasks[r.id] = task
		case !held[r.id] && task.verified:
			m.log.Info("background task's processes exited without an end from the agent; dropping it", "session", s.id, "task", r.id, "label", task.label)
			delete(s.tasks, r.id)
			delete(s.taskSeen, r.id)
			m.markDirtyLocked(s)
			m.busyChanged()
		}
	}
}
