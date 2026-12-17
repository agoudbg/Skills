---
name: update-all-deps
description: Upgrade every dependency of a project to its latest version with a fixed commit granularity. Use when the user asks to update all dependencies, upgrade all dependencies, or move every dependency to the latest version. In-range patch and minor bumps go into one commit, majors that need no code change go into one commit, and each breaking major is confirmed with the user and then migrated in its own commit. Every commit is verified in an isolated copy (lockfile install, type check, startup smoke test) before it is created, and the run ends with a report of commits, behavior changes, and open decisions.
metadata:
  version: "0.1.0"
---

# Update All Dependencies

Goal: move every direct dependency to its latest version with a fixed commit granularity, so that each commit verifies on its own.

When the user states a different granularity for a run (for example "one single commit"), follow that instruction for the run.

## Commit granularity

| Category | Test | Commits |
|---|---|---|
| In-range patch and minor | `outdated` reports a newer Wanted version with the same major (still inside the `^`/`~` range) | All in one commit |
| Major without code changes | After reading the official upgrade guide, no breaking change touches an API, option, or runtime this project uses, and the upgrade needs no change to source or configuration | All in one commit |
| Major that needs migration | A breaking change reaches this project and requires changes to source, configuration, or deployment scripts | One commit per major, migrated individually |
| Prerequisite fix | Configuration required to make later steps verifiable (for example a missing tsconfig.json that prevents type checking) | Its own commit, before any upgrade commit |

"Without code changes" is decided by the verification result, not by reading a changelog.

## Breaking changes are confirmed first

Research comes before any major upgrade. Summarize every major in one table and ask the user before touching a major version:

| Package | Version | Breaking changes that reach this project | Expected changes | New runtime requirements |
|---|---|---|---|---|

Include majors without code changes too, with "none" under Expected changes and the runtime requirement stated plainly (for example redis 6 requires Node.js 20 and times commands out after 5 seconds).

Offer three choices per row:

- **Continue**: majors that need migration are migrated one by one; majors without code changes go into the merged commit.
- **Skip**: the package stays on its current version. Leave it untouched in `package.json` and list it under "Skipped majors" in the report.
- **Continue with all, do not ask again**: for the rest of this run, migrate newly discovered breaking changes without confirmation and say so in the report.

Do not start any major upgrade before the answer arrives. If a major judged "without code changes" turns out to need code changes during migration, confirm it the same way, unless the user already chose not to be asked. When a skipped major is required by another upgrade (a peer dependency on the new version), say so at confirmation time.

"Do not ask again" lasts for the current run. When the user wants it to persist across sessions, they add a line to their global or project `AGENTS.md`, for example `For dependency upgrades, accept breaking changes without confirmation.` Preferences never live inside this skill: the skills CLI tracks the directory by content hash, and an update would overwrite the edit.

## Procedure

### 0. Survey

- Keep the package manager and lockfile the repository already uses (`package-lock.json`, `pnpm-lock.yaml`, `yarn.lock`, `bun.lockb`).
- `git status` must be clean. Stop and ask when the user has uncommitted changes; never mix them into upgrade commits.
- List outdated packages: `npm outdated --long` (`pnpm outdated`, `yarn outdated`).
- Find the project's existing checks: typecheck, lint, test, build, start. When type checking is not configured, make the prerequisite fix commit first.
- Read `git log` for the commit style and reuse the existing scope (`deps` is common).

### 1. Baseline

Before upgrading, install the current lockfile in an isolated copy, run the type check and the startup smoke test, and record the responses and the startup log as the baseline. Record problems the baseline already has (for example a type check that fails before any upgrade) and name them in the report.

### 2. In-range batch commit

- Raise each range in `package.json` to the new `^x.y.z` and regenerate the lockfile with the package manager.
- Message: `chore(deps): bump in-range minor and patch versions`, with one line per package and version in the body.

### 3. Research the majors

For each major, read the official upgrade guide or the Breaking changes section of the changelog (official docs, release notes, migration guides in the repository) and answer two questions:

1. Does a breaking change touch an API, configuration, or runtime this project uses (Node.js version, database driver)?
2. Will source and configuration stay untouched after the upgrade?

Majors that pass both go to the merged commit; the others need migration. Note the new minimum runtime (for example Node.js) for the `BREAKING CHANGE` footer.

### 4. Confirm breaking changes

Present the table described above and wait for the user's choice.

### 5. Merged commit for majors without code changes

- Include only majors the user did not skip. Change `package.json` once, regenerate the lockfile, verify, commit.
- Message: `chore(deps)!: bump majors that need no code changes`. The body lists each package with its version and why no breaking change reaches this project; the `BREAKING CHANGE:` footer states the new runtime requirements.

### 6. One commit per migrated major

- Order by dependency: upgrade what others depend on first. Prisma requiring TypeScript 5.4 means TypeScript goes first.
- Migrate only the majors the user chose to continue.
- Each commit contains `package.json`, the regenerated lockfile, the source and configuration migration, and matching documentation (README, `.env.example`, deployment config such as `ecosystem.config.js`).
- Message: `type(scope)!: description`. The body explains how each breaking change was handled in this project; the `BREAKING CHANGE:` footer describes the deployment impact.
- When the runtime changes (for example ts-node replaced by tsx), update the `package.json` scripts and the deployment config, and remove dependencies that only the old runtime referenced.

### 7. Verify every commit

Run the full sequence in an isolated copy for each commit, from that commit's state:

1. `npm ci` (or the equivalent) installs from the lockfile. This also proves the lockfile matches `package.json`.
2. Generation steps (for example `npx prisma generate`).
3. Type check (for example `npm run typecheck`).
4. Startup smoke test: start the service, call the main endpoints, compare the responses with the baseline. Start a temporary instance for external services when the binary is available (for example a local `redis-server` on a separate port, shut down afterwards; never point the run at the user's own instance). When a service cannot be provided (for example no MySQL), record how far verification reached and state it in the report.
5. When behavior changes, measure it: the same request before and after (for example time to failure when the database is down).

### 8. Final verification

From HEAD, install cleanly and run the whole sequence again. `npm outdated` should list only packages pinned by peer dependencies. Record `npm audit`.

## Lockfile rules

- Update only the lockfile in the main checkout and never create `node_modules` there: `npm install --package-lock-only`, `pnpm install --lockfile-only`, `yarn install --mode=update-lockfile`.
- The package manager generates the lockfile. After a rebase or cherry-pick, a lockfile that git merged by itself must be regenerated on that commit and checked with `npm ci`.
- Keep the lockfile format the repository already has (npm keeps lockfileVersion 2); do not upgrade the format along the way.

## Commit rules

- Conventional Commits with the scope the repository already uses. Breaking changes carry `!` and a `BREAKING CHANGE:` footer.
- Create local commits proactively: commit as soon as a commit passes verification. Never push.
- Write the message body to a temporary file and commit with `git commit -F`; quotes inside `-m` arguments truncate shell arguments.
- Sign with GPG using the user's git configuration. Run git with the real `HOME`: pointing `HOME` at a temporary directory hides `~/.gitconfig`, and both the signature and the author identity are lost.
- After restructuring commits (squashing, reordering), verify every commit again and check signatures and authors.

## Never

- Push, or merge remote PRs.
- Run `npm audit fix --force` or downgrade automatically to silence audit findings; record and report them.
- Run an install command that creates `node_modules` in the main checkout.
- Edit or merge lockfiles by hand.
- Fix bugs unrelated to the upgrade; note them in the report.
- Leave temporary processes running (test servers, database instances) or temporary directories behind.

## Final report

Write it in the user's language, in this order:

1. Outcome: number of commits, whether every verification passed.
2. Commit table: hash and content.
3. What to know before deploying: runtime requirements (Node.js version), deployment changes, behavior changes with measured numbers.
4. Verification: what ran, what it showed, which paths could not be verified.
5. Open items: skipped majors with the reason, audit findings, packages pinned by peer dependencies, decisions for the user (ask directly).

## Reference

- Isolated verification harness and environment notes: `references/verify-harness.md`
