package devboxv1

// The gateway keeps one ConfigMap per instance in its namespace, labelled InstanceRecordLabel, with the JSON record
// under InstanceRecordKey. It writes the record before it creates the instance's actor and deletes it only once the
// instance has ended and console has seen the end, so the operator reads them to tell instances a runner drain
// waits for from actors nothing will ever suspend.
const (
	InstanceRecordLabel = "devboxes.plural.sh/instance-record"
	InstanceRecordKey   = "instance.json"
)

// TerminalInstanceStatus reports whether an instance in status s has ended.
func TerminalInstanceStatus(s InstanceStatus) bool {
	switch s {
	case InstanceStatus_INSTANCE_STATUS_COMPLETED, InstanceStatus_INSTANCE_STATUS_FAILED, InstanceStatus_INSTANCE_STATUS_CANCELLED:
		return true
	}
	return false
}
