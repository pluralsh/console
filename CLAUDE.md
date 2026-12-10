If tests are needed, run them with:

`make test-full` (override with `TEST_CMD="mix test"` if needed)

This spins up the test dependencies from `docker-compose.test.yml`, builds the
Elixir test image from `dockerfiles/Dockerfile.test`, compiles the console app,
runs the full test suite, then shuts everything down.

When running type checks on the front end code, always use `yarn tsc --build` (or `yarn typecheck`) not just `tsc` or `tsc --noEmit` to get actual typecheck results.

## Front-end design system

When building or changing UI in `js/console`, pull every visual value from the design system (`@pluralsh/design-system`) instead of hardcoding it:

- Typography: use `theme.partials.text.*` (`body1`, `body2`, `body2Bold`, `caption`, `overline`, `subtitle2`, …) or the components in `components/utils/typography/Text` (`CaptionP`, `Body1P`, `Body2P`, …). No numeric `fontSize`, `lineHeight`, `fontWeight` or `letterSpacing`.
- Colour: use semantic tokens via `theme.colors['…']` (`text`, `text-light`, `text-xlight`, `text-input-disabled`, `border`, `fill-zero`/`fill-one`/`fill-accent`, `graph-blue`/`graph-lilac`/`graph-green`/`graph-red`, …). No hex/rgb literals and no palette shades like `theme.colors.grey[800]`.
- Spacing, radii and borders: `theme.spacing.*` / `theme.spacingPx.*`, `theme.borderRadiuses.*`, `theme.borders.*`.
- Components: reuse design-system components (`Card`, `Table`, `Button`, `Select`, `ProgressBar`, `AppIcon`, `Chip`, …) and existing console patterns before writing custom markup. Find the closest existing page (e.g. the workbench views under `components/workbenches/common`) and match it.
- Fill levels: a `Card` raises the fill level by one; selected states use `<level>-selected`, so check the selection is visible against its background.

### Nothing custom without sign-off

Use design-system components as they are, with their defaults and documented props. Do not add custom wrappers, alignment, sizing or styling overrides on top of them, and do not hand-roll a component the design system already provides.

- If a design seems to need something the design system doesn't support (for example right-aligned table headers, which the DS `Table` header cells don't offer), stop and ask the user before building anything custom. Explain what the design needs, what the DS supports, and the options. Don't decide on your own.
- Before styling anything, find how existing console pages do the same thing (tables: `components/cd/clusters/ClustersColumns.tsx`; usage cards and charts: `components/workbenches/WorkbenchesUsage.tsx`) and copy that approach.
- If a custom piece is approved, keep it as small as possible, build it from DS tokens, and leave a comment saying why the DS couldn't cover it.

### Empty states

Empty, zero-data and unavailable states use the same component and wording as their neighbours. Don't write a bare line of caption text.

Only show an empty state that tells the user something the screen doesn't already show, or gives them an action. Otherwise show nothing. Leave it out when it:

- points at a control that's right next to it ("Select an instance…" under the instance picker);
- repeats what the main view already says or does (for example, "No sessions yet" while the main view shows the new-session composer);
- describes something the user can't change (a backend feature that isn't available: hide the tab instead);
- is always visible, whatever the state.

- Pick the component by where the state appears:
  - Devbox side-panel tabs (Files, Changes, Pull requests, Terminal, Browser) use `DevboxUnavailable` (DS `EmptyState`). The Files tab is the reference.
  - Whole pages and main views in workbenches use `WorkbenchEmptyState`. Render it as the direct content of the tab, with its default `inset`, so the card fills the view the same way on every tab (Monitoring is the reference). Don't put it inside a narrower wrapper, such as a form's max-width column. The card stretches to fill its parent, so it turns into a tall, narrow strip.
  - Narrow sidebars and lists use `WorkbenchEmptyText`.
- Heading: name the state in sentence case with no full stop, for example "Instance isn't running", "No pull requests yet" or "No changes yet".
- Description: one sentence that says what will appear here or what to do next, ending with a full stop. For example: "Resume the instance to browse its files."
- Action: if there is a next step, put a button for it inside the empty state. Don't point the user to a control elsewhere on the page.
- Button style follows placement: primary in the main view, where it's the page's one action, and secondary in side panels, where it sits beside the main content. The same action uses the same icon everywhere (for example, every Resume button gets the play icon).
- Keep the primary button with the message that explains it. If the same action also sits in the page header (for example, Resume next to the instance's other actions), make that copy secondary so it matches its neighbours and doesn't pull focus from the message.
- Word the state for the actual status, and never tell the user to do something they can't do from there. For example, an instance that is starting up, suspended or ended each gets its own copy, and only the suspended one gets a Resume button.
- Don't show internal or API names (query names, CRD fields, status codes). Don't show a "0" count next to the empty state, and don't show a header or group with nothing under it.
- Loading is not an empty state. Use `RectangleSkeleton` or the existing loading components instead of "Loading…" text.

When implementing a Figma design, call `get_design_context` with a screenshot and compare the result against that screenshot. Treat the returned Tailwind code as a reference: map its values to the tokens above rather than copying pixel values.

`yarn lint:tokens` (run from `js/`, also part of `yarn lint` and CI) fails when a file gains hardcoded typography or colour values. Fix the code rather than raising the baseline. For a deliberate exception (e.g. a third-party brand colour), add a `design-token-ignore` comment on or above the line. After removing violations, run `yarn lint:tokens --update` to lock in the lower baseline.
