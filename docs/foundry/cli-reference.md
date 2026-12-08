# CLI Reference

Foundry runs as a GitHub Action. The CLI exists to set a repo up, to operate on a task from any checkout, and to manage the integration branch. None of these commands is a daemon.

## Global options

```
foundry [options] [command]

Options:
  -V, --version                    Output version number
  -v, --verbose                    Enable verbose/debug output
  --github-backend <backend>       GitHub API client: gh-cli or octokit (env: FOUNDRY_GITHUB_BACKEND)
  -h, --help                       Display help
```

Every command reads `.joynt-foundry.yml` from the current directory or a parent. Commands that touch GitHub authenticate through the App credentials from `setup-bot` if present, else `GITHUB_TOKEN`, else `gh auth token`. See [GitHub Identity](github-backends.md).

---

## Setup

### `foundry init`

Scaffold `.joynt-foundry.yml`, `.github/workflows/foundry.yml`, the issue template, and the Claude Code skill; create the labels; create the configured integration branch if it is missing.

```bash
foundry init [--skip-labels] [--clean-labels]
```

| Option | Description |
|--------|-------------|
| `--skip-labels` | Skip creating GitHub labels |
| `--clean-labels` | Remove non-Foundry labels before creating Foundry labels |

- Detects the repo from the git remote
- Detects the project type and fills in `verify`, `integration_rebuild`, `version_sources`
- Writes the workflow from [the shipped template](../../packages/foundry/templates/foundry.yml) with `branches.production` in its PR filter, the `Foundry task` issue template, and the [Claude Code skill](../../packages/foundry/templates/skills/foundry/SKILL.md) at `.claude/skills/foundry/SKILL.md`. None is overwritten if present.
- Creates the `state:*` and `mode:*` labels (list in [Onboarding](onboarding.md)), plus `agent:*` labels when `agent_label_map` has two or more entries
- On a fresh scaffold, writes the file and stops: set `branches.integration` to the branch the repo already integrates on, then run `init` again. On that second run (or any run with an existing config) it creates and pushes the configured branch if it does not exist, making an initial commit first on an empty repo. This order exists because the scaffold defaults to `integration`, and a repo that integrates on `test` must say so before a branch is pushed in its name.

### `foundry setup-bot`

Create a GitHub App and install it, so Foundry acts under the App's name and the PRs it opens trigger the repo's other workflows. Treat it as part of setup; see [GitHub Identity](github-backends.md) for what the built-in token cannot do.

```bash
foundry setup-bot
```

Opens the browser to GitHub's App manifest page, then to the install page, and saves credentials to `~/.joynt-foundry/github-app-{org}.json` and `.pem`. It ends by printing the two `gh secret set` commands for `FOUNDRY_APP_ID` and `FOUNDRY_APP_PRIVATE_KEY`, the names the workflow template reads. (The `FOUNDRY_GITHUB_APP_*` environment variables are a different thing: a local override for CLI commands that applies to every org at once; see [GitHub Identity](github-backends.md).) Add **actions** and **deployments** write to the App's permissions afterwards and accept the update on the installation; the manifest does not include them.

---

## The Action entry point

### `foundry action`

Run the state machine for **one GitHub event** and exit. This is what `action.yml` invokes; you rarely run it by hand.

```bash
foundry action [--event-name <name>] [--event-path <file>]
```

| Option | Description |
|--------|-------------|
| `--event-name` | GitHub event name. Default: `$GITHUB_EVENT_NAME` |
| `--event-path` | Path to the event JSON payload. Default: `$GITHUB_EVENT_PATH` |

1. Loads `.joynt-foundry.yml` from the checkout
2. Rebuilds the referenced task from GitHub (claim comment, labels, PR, preview comment)
3. Maps the payload to Foundry events and dispatches them
4. If a handler launched an agent, waits for it as a subprocess, classifies the outcome, and continues (`@foundry restart` starts the issue again in the same job)
5. Writes `issue`, `status`, `branch`, `pr-url`, `log-dir`, `log-path` to `$GITHUB_OUTPUT`

See [GitHub Action](github-action.md) for what each event does.

### `foundry report`

Run **by the agent**, not by you, and not needed with the `claude-code` preset, which returns the report as Claude Code structured output. It is the fallback: when the run's output carries no report, Foundry reads the file this command writes. Needs no GitHub credentials.

```bash
foundry report --status done --summary "Added the greeting." --assumption "Placed it last."
foundry report --status needs_input --summary "Two layouts are possible." --question "Which layout? | Tabs; Single form"
foundry report --status plan_ready --summary "Plan attached." --plan-file plan.md
foundry report --status blocked --summary "The package registry is unreachable."
```

Validates, writes `$FOUNDRY_REPORT_FILE` (or `--file`), exits 2 with the reason on invalid input. See [The agent report](claude-code.md#the-agent-report).

---

## Operate on a task

These rebuild the task from GitHub, so they work from any checkout with no local state.

### `foundry reset <issue>`

Undo everything Foundry created for a task and clear its state label. Dry-run by default.

```bash
foundry reset 42            # show what would be removed
foundry reset 42 --force    # do it
```

In order: tear down the preview, close the PR if open, delete the remote branch, clear the state label, post a note on the issue. Comment `@foundry go` to start it again.

### `foundry preview up <issue>` / `down <issue>` / `status <issue>`

Manage a task's preview environment by hand. `up` runs the configured deploy and posts or updates the PR comment; `down` runs the teardown and marks the deployment inactive; `status` prints URL, deployment id, and state. Normally the Action does all of this on PR open and merge; these exist for debugging and one-off use. See [Preview Environments](preview-environments.md).

---

## Integration branch

`integration` and `main` below mean the branches named under `branches:` in `.joynt-foundry.yml`.

### `foundry review <target>`

Rebase a feature PR onto `integration`, merge it, and run `integration_rebuild`. Run from a checkout.

```bash
foundry review 42              # PR or issue number
foundry review https://...     # PR URL
```

1. Check mergeability
2. Rebase the feature branch onto `integration`
3. Push the rebased branch
4. Merge into `integration`
5. Run `integration_rebuild`
6. Complete the task: `state:done`, close the issue, tear the preview down

An approving review on the PR runs exactly this; the command exists for doing it from a checkout.

### `foundry release <type>`

Bump the unified version in every file listed in `version_sources`, commit on `integration`, and push.

```bash
foundry release patch | minor | major
```

Must be run on the `integration` branch. Then open a PR from `integration` to `main` and tag `main` after merge.

### `foundry sync-integration`

Merge `main` into `integration` after a hotfix landed on `main` directly. Must be run on the `integration` branch.

```bash
foundry sync-integration
```
