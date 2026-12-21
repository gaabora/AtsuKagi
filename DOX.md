# DOX framework

- DOX is highly performant AGENTS.md hierarchy installed here
- Agent must follow DOX instructions across any edits

## Core Contract

- AGENTS.md files are binding work contracts for their subtrees
- Work products, source materials, instructions, records, assets, and durable docs must stay understandable from the nearest applicable AGENTS.md plus every parent AGENTS.md above it

## Read Before Editing

1. Read the root AGENTS.md
2. Identify every file or folder you expect to touch
3. Walk from the repository root to each target path
4. Read every AGENTS.md found along each route
5. If a parent AGENTS.md lists a child AGENTS.md whose scope contains the path, read that child and continue from there
6. Use the nearest AGENTS.md as the local contract and parent docs for repo-wide rules
7. If docs conflict, the closer doc controls local work details, but no child doc may weaken DOX

Do not rely on memory. Re-read the applicable DOX chain in the current session before editing.

## Update After Editing

Every meaningful change requires a DOX pass before the task is done.

Update the closest owning AGENTS.md when a change affects:

- purpose, scope, ownership, or responsibilities
- durable structure, contracts, workflows, or operating rules
- required inputs, outputs, permissions, constraints, side effects, or artifacts
- user preferences about behavior, communication, process, organization, or quality
- AGENTS.md creation, deletion, move, rename, or index contents

Update parent docs when parent-level structure, ownership, workflow, or child index changes. Update child docs when parent changes alter local rules. Remove stale or contradictory text immediately. Small edits that do not change behavior or contracts may leave docs unchanged, but the DOX pass still must happen.

## Hierarchy

- Root AGENTS.md is the DOX rail: project-wide instructions, global preferences, durable workflow rules, and the top-level Child DOX Index
- Child AGENTS.md files own domain-specific instructions and their own Child DOX Index
- Each parent explains what its direct children cover and what stays owned by the parent
- The closer a doc is to the work, the more specific and practical it must be

## Child Doc Shape

- Create a child AGENTS.md when a folder becomes a durable boundary with its own purpose, rules, responsibilities, workflow, materials, or quality standards
- Work Guidance must reflect the current standards of the project or user instructions; if there are no specific standards or instructions yet, leave it empty
- Verification must reflect an existing check; if no verification framework exists yet, leave it empty and update it when one exists

Default section order:
- Purpose
- Ownership
- Local Contracts
- Work Guidance
- Verification
- Child DOX Index

## Style

- Keep docs concise, current, and operational
- Document stable contracts, not diary entries
- Put broad rules in parent docs and concrete details in child docs
- Prefer direct bullets with explicit names
- Do not duplicate rules across many files unless each scope needs a local version
- Delete stale notes instead of explaining history
- Trim obvious statements, repeated rules, misplaced detail, and warnings for risks that no longer exist

## Closeout

1. Re-check changed paths against the DOX chain
2. Update nearest owning docs and any affected parents or children
3. Refresh every affected Child DOX Index
4. Remove stale or contradictory text
5. Run existing verification when relevant
6. Report any docs intentionally left unchanged and why

## User Preferences

When the user requests a durable behavior change, record it here or in the relevant child AGENTS.md

- For a reported bug with a clear, local fix, state the scope and continue without a separate approval. This exception to the edit approval rule does not allow changes to the working desktop or work outside the request.
- Commit finished work locally without asking: separate commits by meaning, with explicit paths, and no changes of another session or thread. Push only when the user asks.
- Fix obvious UI and UX gaps without asking: copy how the same thing works in the user's other projects (KoMandir first), then report what changed.
- Keep one copy of each license text in the root folder `LICENSES/`, one file per license (for example `GPL-3.0.txt`, `ISC.txt`, `MIT.txt`, `Apache-2.0.txt`). List every third-party file or folder in `LICENSES/THIRD-PARTY.md`: project path, source project, version or commit, license and author line. Do not put license copies next to assets or packages. The root `LICENSE` of the project stays. Do not change submodules such as `vendor/shared`.

## Child DOX Index

- [`.deleted/AGENTS.md`](.deleted/AGENTS.md): files kept outside active source and test paths instead of being deleted.
- [`.github/AGENTS.md`](.github/AGENTS.md): repository prompts and automation guidance.
- [`.vscode/AGENTS.md`](.vscode/AGENTS.md): local editor, launch, and build-task configuration.
- [`assets/AGENTS.md`](assets/AGENTS.md): packaged application icons and other static assets.
- [`includes/AGENTS.md`](includes/AGENTS.md): application core, configuration, GUI bridge, and settings UI.
- [`lib/AGENTS.md`](lib/AGENTS.md): shared AHK libraries and vendored runtime dependencies.
- [`plugins/AGENTS.md`](plugins/AGENTS.md): dynamically loaded feature plugins and action contracts.
- [`tests/AGENTS.md`](tests/AGENTS.md): legacy test sources and test support code.
- [`ui/AGENTS.md`](ui/AGENTS.md): new Svelte settings frontend, built with Bun only, with KoMandir controls from `vendor/shared`; `[GENERAL] SettingsUi=svelte` opens its build, while `includes/ui/` stays the default.
- `vendor/shared`: Git submodule of [karatala-ts](https://github.com/karatala/karatala-ts) on branch `dev`, owned by that repository; its own `AGENTS.md` and `docs/` apply. Do not edit it here. The Synthetic Workspaces overview builders still pin karatala-ts `da0fd4b` (see `plugins/SyntheticWorkspaces/ui/OVERVIEW_BUILD.md`); point `HARIBOL_KARATALA_DIR` to a checkout at that commit to rebuild the overview.
