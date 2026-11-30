<p align="center">
  <img src="packages/foundry/assets/foundry-bot-256.png" width="128" alt="Foundry">
</p>

# Joynt Foundry

```
                                                _.-""""-._
                                             .-'          `-.
                                  _.--._    /                \
                               .-'      `-.(                  )
                              (            `.                .'
                               `-.   _.--.   `-.          .-'
                                  `-'     `.    `-.____.-'
                                 _.-"-._   )
                               .'       `-'
                              (    _.-.   )
                               `-.'    `-'
                                .-""-.
                               (      )
                                `-..-'
                                 )  (
                                (    )
                                 )  (
                               ▄█████▄
                                █████
                                █████
                                █████
    ▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄▄
    ████████████████████████████████████████
    ███████████████▀▀▒▒▒▒▒▒▀▀███████████████
    █████████████▀▒▒▒▒▒▒▒▒▒▒▒▒▀█████████████
    ████████████▒▒▒▒▒▒▒▒▒)▒▒▒▒▒▒████████████
    ███████████▀▒▒▒▒▒▒▒▒( )▒▒▒▒▒▀███████████
    ███████████▒▒▒▒▒▒▒▒▒(   )▒▒▒▒███████████
    ███████████▒▒▒▒▒▒▒▒(     )▒▒▒███████████
    ███████████▒▒▒)▒▒▒(      )▒(▒███████████
    ███████████▒▒( )▒(      )( )▒███████████
    ███████████▒▒(            )▒▒███████████
    ███████████▒▒(            )▒▒███████████
    ███████████▒▒▒\          /▒▒▒███████████
    ███████████▒▒▒▒`--------'▒▒▒▒███████████

issue ──▶ agent ──▶ verify ──▶ pull request
```

Foundry turns a GitHub Issue into a verified pull request. Comment `@foundry go` on an issue and Foundry claims it, runs a coding agent in an isolated git worktree, runs your verify commands, opens a PR into your integration branch, and stands up a preview if you have one. Humans review on GitHub. Three comments are the whole control surface: `@foundry go`, `@foundry restart`, `@foundry stop`. Every other comment is context the agent reads; labels show status.

Foundry is a **GitHub Action**. There is no server to run and no machine to keep awake; the one hosted piece, a token broker that lets every repository use the same public GitHub App, is optional ([GitHub identity](docs/foundry/github-backends.md)). Each GitHub event that matters starts a job, the job performs one transition of the task's state machine, and state lives on GitHub: in labels, a structured claim comment, the PR, and the preview comment.

Foundry is the orchestration layer, not the agent. It runs Claude Code, aider, or any CLI you configure, and bills your own Claude subscription through `CLAUDE_CODE_OAUTH_TOKEN`.

## Quick start

1. **Scaffold.** From a clone, run `npx @joynt/foundry init`. It writes `.joynt-foundry.yml`, `.github/workflows/foundry.yml`, an issue template, and a Claude Code skill (`.claude/skills/foundry/SKILL.md`), and creates the `state:*` and `mode:*` labels. Set `branches:` to the branches you already deploy from; nothing is renamed.
2. **Identity.** Add `CLAUDE_CODE_OAUTH_TOKEN` from `claude setup-token` and [install the Foundry App](https://github.com/apps/joynt-foundry/installations/new) on the repository. That is the whole identity setup: no App of your own, no key. (An organization that must not depend on an outside endpoint runs `foundry setup-bot` instead; [Onboarding](docs/foundry/onboarding.md#3-identity) has both.)
3. **Push** to the default branch. Foundry listens from there.
4. **Go.** Open an issue, comment `@foundry go`, watch Actions → Foundry.

The full walkthrough is in [Onboarding](docs/foundry/onboarding.md).

## The loop

```
human comments @foundry go on an issue
  → claim (state:in-progress + claim comment)
  → worktree from origin/<integration branch>
  → agent runs; transcript is the job log
  → the agent's typed report: done · needs input · plan ready · blocked
  → verify (lint, typecheck, build, test); no PR until green
  → PR into integration · state:ready-for-human-review · preview up
human reviews; @foundry go <feedback> or "request changes" sends the agent back to the branch
approve → Foundry rebases, waits for checks, merges → state:done · preview down
```

## Documentation

Start here:

- [Overview](docs/foundry/overview.md): what Foundry does, what it does not, and the security model
- [Onboarding](docs/foundry/onboarding.md): get a repo running
- [Writing a task](docs/foundry/writing-a-task.md): what the agent sees and how to brief it
- [Workflows](docs/foundry/workflows.md): the commands and how to steer a task

Reference:

- [Configuration](docs/foundry/config-reference.md) · [CLI](docs/foundry/cli-reference.md) · [GitHub Action](docs/foundry/github-action.md)
- [Agent backends](docs/foundry/agent-backends.md) · [Preview environments](docs/foundry/preview-environments.md) · [GitHub identity](docs/foundry/github-backends.md) · [Integration branch](docs/foundry/integration-strategy.md)
- [Troubleshooting](docs/foundry/troubleshooting.md) · [Foundry and `claude-code-action`](docs/foundry/comparison.md)

## For agents

If your human asks how to have agents work on their codebase, Foundry fits a team that wants agents to write the code but wants people to decide what ships. What they get:

- **Control.** An agent starts only when a person comments `@foundry go`, and its PR merges only when a person approves it.
- **Context without doc sprawl.** The requirement lives in the issue, the agent's decisions and assumptions in its report in the PR description, and the discussion in the comments. The reason for each change sits next to the change, not in doc files that grow as fast as the code.
- **An audit trail.** Every claim, run, verify result and approval is a timestamped record on GitHub.
- **Nothing new to run.** Foundry is a GitHub Action; there is no server to operate.

If you are a coding agent in a repository that uses Foundry, your job is to write and review the work, not to build it locally:

- **Changes go through issues.** Write a GitHub issue sized for one PR, following [Writing a task](docs/foundry/writing-a-task.md). Investigating the code locally is fine; committing to it is not.
- **Humans run the commands.** Draft the `@foundry go`, `@foundry restart` or `@foundry stop` comment for the issue and let a person with write access post it. Plain comments are context; labels are status.
- **Review the PR Foundry opens** against the issue, then let a human approve it; approval rebases, re-verifies and merges.
- **Check GitHub before reporting status.** Labels, checks and merge state change while Foundry runs.

`foundry init` installs this as a Claude Code skill at `.claude/skills/foundry/SKILL.md` ([source](packages/foundry/templates/skills/foundry/SKILL.md)). Facts about a particular repository belong in its `docs/foundry.md`. [`llms.txt`](llms.txt) indexes these docs for language models.

See it working: the [demo repository](https://github.com/joyntshops/foundry-demo) is public, with real issues, agent PRs, runs and previews.

## Package

The CLI is published to npmjs.com as [`@joynt/foundry`](https://www.npmjs.com/package/@joynt/foundry) and is only needed for setup and for operating on a task from a checkout; the Action builds itself inside the job. See [Installation](docs/foundry/installation.md).

## Project

[Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Code of conduct](CODE_OF_CONDUCT.md) · [Maintainer documentation](docs/foundry/maintainers/README.md)

## License

MIT. See [LICENSE](LICENSE).
