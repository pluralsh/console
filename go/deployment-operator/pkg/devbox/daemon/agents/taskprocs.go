package agents

import (
	"bytes"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"
)

// ProcID identifies a process across PID reuse: its PID and its start time (clock ticks since boot).
type ProcID struct {
	PID   int
	Start uint64
}

// TaskRef is an async task the agent reports running: its id, when the agent says its output file, and the
// processes an earlier scan found running it.
type TaskRef struct {
	ID         string
	OutputFile string
	Procs      []ProcID
}

// TaskProcesses reports the processes each task still runs (none: it has ended, whatever the agent says), and
// whether it could tell at all.
type TaskProcesses func(tasks []TaskRef) (live map[string][]ProcID, ok bool)

// taskScanInterval is how often the daemon looks for the processes of async tasks.
const taskScanInterval = 5 * time.Second

// claudeTaskOutputDir is the directory Claude Code writes every command's output into, one <task id>.output file per
// command, which the command's shell and everything it starts hold open.
const claudeTaskOutputDir = "/tasks/"

// ScanTaskProcesses finds the tasks' processes in /proc. Claude Code runs a background command or Monitor with its
// output going to <session dir>/tasks/<task id>.output, so the processes holding that file open run the task. A
// command can stop holding it and run on (`exec cmd >build.log`), so the processes found once stay the task's while
// they live (by PID and start time), as do the processes they start.
func ScanTaskProcesses(tasks []TaskRef) (map[string][]ProcID, bool) {
	byPath := make(map[string]string, len(tasks))
	byID := make(map[string]bool, len(tasks))
	for _, t := range tasks {
		byID[t.ID] = true
		if t.OutputFile != "" {
			byPath[filepath.Clean(t.OutputFile)] = t.ID
		}
	}
	entries, err := os.ReadDir("/proc")
	if err != nil {
		return nil, false
	}
	type proc struct {
		id   ProcID
		ppid int
	}
	procs := map[int]proc{}
	holders := map[string]map[int]bool{}
	for _, e := range entries {
		pid, err := strconv.Atoi(e.Name())
		if err != nil {
			continue
		}
		ppid, start, ok := procStat(pid)
		if !ok {
			// gone, or exited and waiting to be reaped
			continue
		}
		procs[pid] = proc{id: ProcID{PID: pid, Start: start}, ppid: ppid}
		dir := filepath.Join("/proc", e.Name(), "fd")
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
			id, ok := byPath[target]
			if !ok {
				if id = taskIDOfOutput(target); id == "" || !byID[id] {
					continue
				}
			}
			if holders[id] == nil {
				holders[id] = map[int]bool{}
			}
			holders[id][pid] = true
		}
	}
	children := map[int][]int{}
	for pid, p := range procs {
		children[p.ppid] = append(children[p.ppid], pid)
	}

	live := map[string][]ProcID{}
	for _, t := range tasks {
		set := map[int]bool{}
		for pid := range holders[t.ID] {
			set[pid] = true
		}
		for _, known := range t.Procs {
			if p, ok := procs[known.PID]; ok && p.id.Start == known.Start {
				set[known.PID] = true
			}
		}
		queue := make([]int, 0, len(set))
		for pid := range set {
			queue = append(queue, pid)
		}
		for len(queue) > 0 {
			pid := queue[0]
			queue = queue[1:]
			for _, child := range children[pid] {
				if !set[child] {
					set[child] = true
					queue = append(queue, child)
				}
			}
		}
		if len(set) == 0 {
			continue
		}
		ids := make([]ProcID, 0, len(set))
		for pid := range set {
			ids = append(ids, procs[pid].id)
		}
		sort.Slice(ids, func(i, j int) bool { return ids[i].PID < ids[j].PID })
		live[t.ID] = ids
	}
	return live, true
}

// procStat reads a live process's parent and start time from /proc/<pid>/stat. A process that has exited (a zombie
// its parent hasn't reaped yet, or one being torn down) isn't live.
func procStat(pid int) (ppid int, start uint64, ok bool) {
	data, err := os.ReadFile(filepath.Join("/proc", strconv.Itoa(pid), "stat"))
	if err != nil {
		return 0, 0, false
	}
	// the command name (field 2) is in parentheses and may hold spaces or parentheses itself
	i := bytes.LastIndexByte(data, ')')
	if i < 0 {
		return 0, 0, false
	}
	fields := strings.Fields(string(data[i+1:]))
	// fields[0] is field 3 (state): ppid is field 4, starttime field 22
	if len(fields) < 20 || fields[0] == "Z" || fields[0] == "X" || fields[0] == "x" {
		return 0, 0, false
	}
	ppid, err1 := strconv.Atoi(fields[1])
	start, err2 := strconv.ParseUint(fields[19], 10, 64)
	if err1 != nil || err2 != nil {
		return 0, 0, false
	}
	return ppid, start, true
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

// verifyTasks checks the agents' async tasks against their processes. A task whose processes were found is verified;
// once none of them (or any process they started) is left it has ended, and is dropped even though the agent never
// said so (Claude Code reports no end for a Monitor that expires). A task whose process was never found is left to the agent's word and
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
			tasks = append(tasks, TaskRef{ID: id, OutputFile: task.outputFile, Procs: task.procs})
		}
	}
	m.mu.Unlock()
	if len(tasks) == 0 {
		return
	}
	live, ok := m.opts.TaskProcesses(tasks)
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
		task, known := s.tasks[r.id]
		if !known {
			continue
		}
		switch procs := live[r.id]; {
		case len(procs) > 0:
			task.verified, task.procs = true, procs
			s.tasks[r.id] = task
		case task.verified:
			m.log.Info("background task's processes exited without an end from the agent; dropping it", "session", s.id, "task", r.id, "label", task.label)
			delete(s.tasks, r.id)
			delete(s.taskSeen, r.id)
			m.markDirtyLocked(s)
			m.busyChanged()
		}
	}
}
