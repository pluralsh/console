---
name: console-cron-jobs
description: Scrutinize any new or more frequent scheduled job in the Console repo, because each one is standing load on the central database. Use when adding or changing an entry in the `Console.Cron.Scheduler` jobs list (config/prod.exs), a `*.Cron` module, a `Process.send_after`/`:timer` loop that queries the database, or a frontend `pollInterval`; or when a design needs something to "happen later", "retry periodically" or "advance every N minutes".
---

# Console Cron Jobs

Console's database is shared by every cluster, agent and user of an install. Work that scales with the fleet belongs
where the fleet is, not in a central poller. A cron job runs whether or not there's anything to do, on every install,
forever. A query that is cheap on a dev database can become a full scan on a large install. So **don't add a cron job
unless no alternative below fits**, and when you do add one, justify it.

## How the scheduler works (and why that matters)

- Jobs are `{crontab, {module, function, args}}` entries in `config :console, Console.Cron.Scheduler, jobs: [...]` in
  `config/prod.exs`. Most call a `Console.<Area>.Cron` module.
- `Console.Cron.Scheduler` ticks once a minute. Each job runs on one node (`Console.ClusterRing`), in a task under
  `Console.Cron.TaskSupervisor`.
- **Nothing stops a run from overlapping the next one.** A slow job on a `* * * * *` schedule piles up concurrent runs,
  each holding database connections.
- A job that "finds nothing to do" still costs its query on every tick.

## Prefer, in order

1. **Don't schedule at all: compute on read.** If a value is derived from state you already have, derive it when it's
   read (a schema function, a query fragment or a dataloader) instead of keeping it fresh in the background. Example:
   `DevboxInstance.outdated?/1` compares an instance's revision with its box's at read time.
2. **React to the event that changes the state.** Do the follow-up in the service function, ingest handler or
   GraphQL mutation that made the change (in its transaction or right after), or through PubSub. A status report
   arriving, a run finishing or a record being created is the trigger, not a timer that notices it later.
3. **Push the work to the edge.** If the state lives in a cluster (agents, the deployment operator, the
   devbox-gateway), let that component decide and act on its local state, and report results back on calls it
   already makes. Example: devbox instance updates are driven by the devbox-gateway from the runner's
   `spec.instanceUpdatePolicy`, not by Console. An earlier design used update campaigns advanced by a per-minute cron
   and was rejected for exactly this reason.
4. **A one-off delay for one record.** If something must happen at a known time (a deadline, an expiry), prefer
   storing that time on the row and acting on it when the row is next read or written. If it truly must fire
   unprompted, see the checklist below for the scheduled sweep that handles it.

## If a cron job is still the answer

Say why in the PR description: which of the alternatives above don't fit, and what the job costs on a large install.
Then:

- **Run it as rarely as correctness allows.** Hourly or daily beats every minute; every minute needs a strong reason.
  Don't tighten an existing schedule without the same scrutiny.
- **Make the idle case one cheap indexed query.** For example, `where: c.status in ^@active and c.starts_at <= ^now`
  over an index on those columns, not a load of every row to filter in Elixir.
- **Bound every run.** Select only the rows and columns you need, push filtering, ordering and `limit` into SQL (in
  the schema module, per AGENTS.md), and page through big sets. Never `Repo.all` an unbounded table.
- **Never hold a transaction or row lock across a network call** (gRPC to a cluster, an HTTP request, a KAS
  tunnel). It ties database connections to remote latency. Claim the work in a short transaction, commit, then call
  out, then record the result.
- **Be idempotent and overlap-safe.** A run can start while the previous one is still going, and a node can die mid
  run. Use guarded updates (`UPDATE ... WHERE state = 'pending'`) or claim columns so two runs never do the same work.
- **Put the logic in a module with tests**, and keep the `Cron` function a one-line delegation to it.

## Polling from the frontend is the same problem

A `pollInterval` on an Apollo query is a cron job per open tab. Prefer subscriptions (the PubSub events the backend
already broadcasts), refetching after a mutation, or `cache-and-network` on mount. If a poll is unavoidable, keep the
query cheap and the interval long, and stop it when the view isn't visible.

## Check before you finish

```bash
git diff origin/master -- config/prod.exs config/config.exs | grep -E '^\+.*\{"'
git diff origin/master -- js/console/src | grep -E '^\+.*pollInterval'
git diff --name-only origin/master -- lib | xargs -r grep -nE "send_after|:timer\.(send_interval|apply_interval)"
```

Every hit needs the justification above.
