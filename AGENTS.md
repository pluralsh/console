## Broad elixir style guidance

1. Never use the standard elixir formatter, we don't use it by choice in this codebase as the default styling is goofy.
2. Prefer function head matching to internal case/cond clauses.
3. Never use a nested case when a with expression is possible.
4. Defer to ecto for input validation.  You should rarely need to use put_change, trust the builtins.
5. Avoid usage of `if` and `cond` if a more elegant case expression is possible.
6. There should never be queries outside of schema modules.
7. Use Absinthe dataloaders for batched GraphQL fields, not `batch/3`.

## Broad go guidance

The repo has a substantial amount of go code, all in a go workspace under `go/`.  Here are some broad rules for interactin with it:

* You must always format all go code, linters will validate.
* You should prefer using code generators in the Makefiles associated with whatever module you're interacting with. Never manually edit generated files, it'll be overwritten.

## Broad frontend guidance

Reusable UI belongs in `js/design-system` (`@pluralsh/design-system`), not `js/console`.

* Buttons, inputs, tables, chips, empty states, icons, and other product-agnostic primitives go in the design system and are exported from `@pluralsh/design-system`.
* `js/console` composes those primitives and owns page/feature wiring, GraphQL, and routes.
* Before adding a new component under `js/console`, search the design system and reuse or extend it.
* Exceptions: one-off page layout, GraphQL-coupled views, and console-only feature screens.

## Pull requests

When opening a pull request with the devbox `create_pull_request` tool, always follow the repo's PR template (`.github/PULL_REQUEST_TEMPLATE.md`): write the body into the template's own sections (description, `## Test Plan`, `## Checklist`, the `Plural Flow:` line) rather than a free-form body, tick only the checklist items that are true, and say what wasn't run. Read the template first, since the tool doesn't apply it for you. This holds in every repo that has one, and for each PR when you open several.
