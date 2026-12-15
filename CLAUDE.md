If tests are needed, run them with:

`make test-full` (override with `TEST_CMD="mix test"` if needed)

This spins up the test dependencies from `docker-compose.test.yml`, builds the
Elixir test image from `dockerfiles/Dockerfile.test`, compiles the console app,
runs the full test suite, then shuts everything down.

When running type checks on the front end code, always use `yarn tsc --build` (or `yarn typecheck`) not just `tsc` or `tsc --noEmit` to get actual typecheck results.

When opening a pull request with the devbox `create_pull_request` tool, always follow the repo's PR/MR template, whichever SCM it's on (see AGENTS.md, "Pull requests").

Before branching or starting work, always `git fetch origin` and base your branch on the up to date default branch, unless there's a good reason not to (see AGENTS.md, "Starting work").
