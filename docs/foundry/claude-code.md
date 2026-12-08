# Claude Code

Foundry runs [Claude Code](https://docs.claude.com/en/docs/claude-code/overview) as its coding agent, billed to your own Claude subscription through `CLAUDE_CODE_OAUTH_TOKEN` (from `claude setup-token`). Foundry is the orchestration around it: it decides when Claude Code runs, where, and what happens to its output. Claude Code runs as a subprocess of the Actions job, and the job log is its transcript.

## How a run works

1. Foundry claims a task and creates a git worktree.
2. Foundry picks the agent configuration: the default, or another one when the issue carries a mapped `agent:*` label (for example a cheaper model).
3. Foundry launches Claude Code in the worktree with the issue as its brief.
4. Claude Code runs until it exits and submits a **report**.
5. Foundry branches on the report's `status`, checked against facts it can see itself (did the run error, are there commits), then runs verification.

## The agent report

Foundry never reads the agent's prose to decide what happens next. Claude Code ends its run with a typed report:

| Field | |
|---|---|
| `status` | `done` · `needs_input` · `plan_ready` · `blocked` |
| `summary` | What was done or why it stopped. Becomes the PR description on the first round and an appended update on later ones. |
| `assumptions[]` | Decisions made without asking. Listed in the PR for the reviewer. |
| `questions[]` | For `needs_input`: `question`, optional `options[{label, description}]`, optional `multi_select`. |
| `plan` | For `plan_ready`: the whole plan in Markdown. |

What Foundry does with it:

| Evidence | Transition |
|---|---|
| The run itself failed (`is_error`, non-`success` subtype) | `state:failed` |
| No report, or an invalid one | `state:failed`, with the reason. Foundry fails closed; it never guesses. |
| `needs_input` | questions posted, `state:waiting-for-input` (even if commits exist: partial work is not completion) |
| `plan_ready`, or `done` in plan mode | plan posted, `state:plan-review` |
| `blocked` | `state:failed`, summary posted |
| `done` but no commits beyond the base | `state:failed`: a contradiction |
| `done` with commits | verify → PR |

The report arrives as Claude Code structured output. Every launch has `FOUNDRY_REPORT_SCHEMA` in its environment, and the preset passes `--json-schema "$FOUNDRY_REPORT_SCHEMA"`, so Claude Code validates the report itself and attaches it to the final `result` event of its `stream-json` output.

## Configuration

```yaml
default_agent_backend: claude-code

agent_backends:
  claude-code:
    type: command
    preset: claude-code
```

The preset is the Claude Code command Foundry maintains, so your config never carries a stale copy. It expands to:

```
claude {permission_mode} -p "You are working on issue #{issue_number}: $FOUNDRY_ISSUE_TITLE. …"
  --json-schema "$FOUNDRY_REPORT_SCHEMA" --disallowedTools AskUserQuestion
  --verbose --output-format stream-json < /dev/null 2>&1 | tee {log_dir}/agent.log
```

`AskUserQuestion` is disallowed because nobody is there to answer it; questions go in the report. `< /dev/null` stops the CLI waiting three seconds for stdin. `{permission_mode}` comes from the issue's `mode:*` label: `--dangerously-skip-permissions` by default, `--permission-mode plan` under `mode:plan`.

### Choosing the model

The preset passes no model. Claude Code then uses the default for the account behind `CLAUDE_CODE_OAUTH_TOKEN`, which on a subscription is Sonnet. Set the model on the configuration's `env`; Claude Code reads `ANTHROPIC_MODEL`, and its aliases track the newest release:

```yaml
agent_backends:
  claude-code:
    type: command
    preset: claude-code
    env:
      ANTHROPIC_MODEL: opus          # newest Opus; `sonnet`, `haiku`, or a pinned id such as claude-opus-5-5
  claude-code-sonnet:
    type: command
    preset: claude-code
    env:
      ANTHROPIC_MODEL: sonnet

agent_label_map:
  "agent:sonnet": claude-code-sonnet # per-issue choice; the default is Opus
```

When an issue has the label `agent:sonnet`, Foundry uses `claude-code-sonnet`; with no matching label it uses `default_agent_backend`. Foundry creates the mapped labels when two or more are listed.

Which to default to: Opus for tasks whose state spans several parts of the system, where a cheaper model tends to resolve a conflict in the brief silently or miss the symmetric case of a rule it wrote, each costing a human review round; Sonnet, by label, for small fixes with an exact brief, where it is usually correct and several times cheaper. The status comment on the issue shows what each run cost, so the default can be revisited with numbers.

Two things the alias depends on. Resolution happens in the Claude Code CLI, whose version `action.yml` pins (`claude-code-version`); an older pin resolves `opus` to an older Opus, so bump the pin when a new model matters. And the config is read from the branch the job checks out: comment-triggered runs read the default branch, so a model change takes effect there only after it is promoted, while a `workflow_dispatch` against another branch reads that branch's config.

### What the preset tells the agent

What the agent sees, and how to write an issue for it, is in [Writing a task](writing-a-task.md). The mechanics: three environment variables shape every launch. `FOUNDRY_ISSUE_FILE` is a Markdown file holding the issue's title, URL, and body; the preset tells Claude Code to read it first, so the brief arrives even when it has no network (plan mode blocks `gh`, `curl`, and web fetches; the first real plan-mode run planned from the title alone). `FOUNDRY_AGENT_BRIEF` is appended to the system prompt: the standing instruction a stakeholder gives a developer (read the whole issue, decide small things yourself and list them as assumptions, ask only material questions with options, change only what is needed, commit as you go, never push or open PRs, run the verify commands, report truthfully). `FOUNDRY_RESUME_CONTEXT` is empty on a first launch and, on a relaunch after a human reply, says what the agent asked, what the human answered, and that the branch already holds its earlier commits.

### Customising the command

To change how Claude Code is invoked (an extra flag, a different system prompt), replace `preset` with your own `command`. It must still pass `--json-schema "$FOUNDRY_REPORT_SCHEMA"` and `--output-format stream-json`, and tee its output to `{log_dir}/agent.log`; without the report Foundry fails the task closed. Start from the expansion above. A custom command no longer picks up changes Foundry makes to the preset, so prefer `env` when that is enough.

Template variables available in `command` and `env` values:

| Variable | Description | Example |
|----------|-------------|---------|
| `{worktree}` | Absolute path to the git worktree | `/path/to/wts/42-add-login` |
| `{issue_url}` | Full GitHub issue URL | `https://github.com/org/repo/issues/42` |
| `{issue_number}` | Issue number | `42` |
| `{repo}` | GitHub repo identifier | `org/repo` |
| `{title}` | Issue title | `Add login page` |
| `{body}` | Issue body (truncated to 4000 chars) | `## Requirements...` |
| `{log_dir}` | Path to log directory for this task | `~/.joynt-foundry/logs/org__repo/42` |
| `{state_dir}` | Path to state directory for this task | `~/.joynt-foundry/tasks/org__repo/42` |
| `{permission_mode}` | Claude Code flag derived from the issue's `mode:*` label | `--dangerously-skip-permissions`, `--permission-mode plan` |

### Untrusted text in commands

Issue titles and bodies are written by whoever opened the issue and end up on a shell command line. Every launch gets `FOUNDRY_ISSUE_TITLE`, `FOUNDRY_ISSUE_BODY`, `FOUNDRY_ISSUE_NUMBER`, and `FOUNDRY_ISSUE_URL` in its environment; `"$FOUNDRY_ISSUE_TITLE"` is never re-evaluated by the shell, so prefer it. `{title}` and `{body}` still work and are escaped for use **inside double quotes only**.

## When a human replies

When a human answers a question, approves a plan, or requests changes on the PR, Claude Code is **relaunched** with the message as `{body}` and the issue as context. There is no session resume: the session store lived in the job that asked, and that job is gone. Each launch reads the thread afresh from the issue file, and `FOUNDRY_RESUME_CONTEXT` tells it why it was relaunched and that the branch already holds its earlier commits.

## Logging and authentication

The preset tees Claude Code's `stream-json` output to `{log_dir}/agent.log`. Foundry streams it to the job log, parses it for the outcome, and the workflow template uploads it as an artifact. The job passes `CLAUDE_CODE_OAUTH_TOKEN` (and `ANTHROPIC_API_KEY`, if you set one instead) into Claude Code's environment.
