If tests are needed, start the dependencies from `docker-compose.yml` with `make testup`,
then run `mix test` (or a focused file, e.g. `mix test test/console/deployments/services_test.exs`)
from the repo root. Tear the dependencies down with `make testdown`.

When running type checks on the front end code, always use `yarn tsc --build` (or `yarn typecheck`) not just `tsc` or `tsc --noEmit` to get actual typecheck results.

When opening a pull request with the devbox `create_pull_request` tool, always follow the repo's PR/MR template, whichever SCM it's on (see AGENTS.md, "Pull requests").

Before branching or starting work, always `git fetch origin` and base your branch on the up to date default branch, unless there's a good reason not to (see AGENTS.md, "Starting work").

Don't add cron jobs, database-polling timers or frontend polling without scrutiny: we minimize load on the central database. Read `.cursor/skills/console-cron-jobs/SKILL.md` first (see AGENTS.md, "Broad elixir style guidance").
