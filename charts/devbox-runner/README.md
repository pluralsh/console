# devbox-runner

Renders one `DevboxRunner` (`deployments.plural.sh/v1alpha1`) for the deployment operator. The operator turns it
into a Substrate WorkerPool and registers the runner in Console.

`plural devbox up` and `plural devbox runner add` deploy it as a cluster service on a device cluster, one release
per runner, next to the `agent-substrate` chart. Use it anywhere else you want a runner managed as a Helm release.

## Values

| Value | Default | Notes |
|---|---|---|
| `name` | release name | The DevboxRunner's name. It's cluster-scoped, so one name per cluster. |
| `labels` | `{}` | Added to the DevboxRunner, overriding the chart's own on a clash. |
| `spec` | see `values.yaml` | Rendered as the DevboxRunner spec, which the CRD validates. Maps merge with the defaults and lists replace them. |

The defaults suit a single-node device: Snapshot homes on the node's disk, the gVisor sandbox (`microvm` needs
`/dev/kvm` and can't be changed later), and one worker whose limits, which its instances share, fit one default
devbox. Raise `workerPool.resources` to run more at once, or let `plural devbox` size them from the node.

Run `hack/test.sh` for lint, kubeconform and the unit tests.
