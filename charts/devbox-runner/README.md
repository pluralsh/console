# devbox-runner

Renders one `DevboxRunner` (`deployments.plural.sh/v1alpha1`) for the deployment operator. The operator turns it
into a Substrate WorkerPool and registers the runner in Console.

`plural devbox up` and `plural devbox runner add` deploy it as a cluster service on a device cluster, one release
per runner, next to the `agent-substrate` chart. Use it anywhere else you want a runner managed as a Helm release.

## Values

| Value | Default | Notes |
|---|---|---|
| `name` | release name | The DevboxRunner's name. It's cluster-scoped, so one name per cluster. |
| `labels`, `annotations` | `{}` | Added to the DevboxRunner. Labels override the chart's own on a clash. |
| `spec` | see `values.yaml` | Rendered as the DevboxRunner spec. Maps merge with the defaults and lists replace them. |

The defaults suit a single-node device:

- `home.storage: Snapshot` keeps homes on the node's disk, in the instance's snapshots.
- `workerPool.sandboxClass: gvisor`. For `microvm`, the node needs `/dev/kvm`, and each instance also costs
  4Mi plus 72Mi per GiB of memory on the host: set `workerPool.resources` memory to at least `4516Mi` for the
  default `4Gi` instance. The sandbox class can't be changed later.
- `workerPool.replicas: 1` with `resources` limits of 2 CPU / 4224Mi, which fits one default instance (the
  operator keeps 128Mi of the worker's memory limit for itself). Instances share the worker's limits, so raise
  them to run more at once; `plural devbox` sets them from the node.
  Autoscaling also needs these limits, and with `spareInstances` it keeps at least one worker up anyway.
- `agents` needs exactly one agent with `default: true`.

Every other `DevboxRunner` field (`image`, `scmConnections`, `httpAllowlist`, `autonomy`, `idlePolicy`, ...) can
be set under `spec`. The CRD validates them when the runner is applied.

## Tests

```sh
helm lint charts/devbox-runner
helm unittest charts/devbox-runner
```
