# Workflows

Everything on this page is driven from GitHub. Three comments start or stop work, a fourth asks for a preview, reviews send it back, approvals merge it. Each of those is an event, and each event is one Actions job.

`integration` and `main` throughout mean the branches named under `branches:` in `.joynt-foundry.yml`; a repo keeps whatever names it deploys from.

## The commands

Humans act on a task with four comments on its **issue**. Three drive the agent; the fourth asks for the pull request's preview:

| Command | What it does |
|---|---|
| `@foundry go [message]` | Start the issue if it has never been started. Otherwise proceed from the branch: this is how you answer a question, approve or revise a plan, send a PR back with feedback, or pick a failed task up again. |
| `@foundry restart` | Discard the branch and start the issue over from scratch, in the same job. |
| `@foundry stop` | Stop the agent. The branch stays, the task is marked failed, and `@foundry go` continues it. |
| `@foundry preview` | Deploy the open pull request's preview, verify it, and post the URL. `@foundry preview off` tears it down. It never changes the task's state and never starts the agent. See [On-demand previews](preview-environments.md#on-demand-previews). |

The message can be on the same line as `go` or start on the next line. Multiline messages are fine:

```
@foundry go
Use the tabbed layout.
Also add a test for the empty case.
```

### Comments are context, never triggers

Any other comment on the issue starts nothing. It is not lost: at every launch Foundry writes the issue body and **every comment so far from people with write access, in order**, to the file the agent reads first. Foundry's own comments are left out, and so are comments from people without write access ([below](#comments-from-people-without-write-access)). So a thread like this works as you would expect:

```
alice:   Also make the button blue.
bob:     And keep the old one for a week.
alice:   @foundry go
```

The agent is launched once, with all three comments in front of it.

### Labels are status and settings, never commands

Foundry owns the `state:*` labels: exactly one is on a tracked issue at a time, and only Foundry adds or removes them. Adding one by hand does nothing.

| Label | Meaning |
|---|---|
| `state:in-progress` | Agent running |
| `state:waiting-for-input` | Agent asked a question; answer with `@foundry go <answer>` |
| `state:plan-review` | Agent posted a plan on the issue; approve with `@foundry go` and no message |
| `state:ready-for-human-review` | PR is open |
| `state:failed` | Something went wrong; see the issue comments; `@foundry go` continues |
| `state:done` | PR merged, task complete |

The labels humans set are *settings*, read when the agent is launched:

| Label | Effect |
|---|---|
| `mode:plan` | The first run produces a plan for approval instead of code. Approve with `@foundry go`, revise with `@foundry go <feedback>`. See [Reviewing a plan](#reviewing-a-plan). |
| `mode:auto` | Full permissions; the default when no mode label is present. |
| `mode:default` | The agent's own step-by-step permission mode. Under the Action nobody is there to answer its prompts, so this is only useful with a backend that does not prompt. |
| `agent:*` | Selects a backend via `agent_label_map`. |

### Who may command Foundry

Anyone who can comment can type `@foundry go`, and on a public repository that is everyone. Two gates stop a stranger from starting a paid run. The workflow's `if:` admits comments only from `OWNER`, `MEMBER`, and `COLLABORATOR` authors, checked before a runner starts. Inside the job, Foundry then looks up the commenter's repository permission and requires **write** or **admin**; anything less, or a lookup failure, is logged and ignored.

Reviews go through the same two gates. A review that requests changes sends the agent back to work and an approval merges, so the reviewer must have **write** or **admin** as well. A review from anyone else stays on the pull request as a review and Foundry does nothing with it.

### Comments from people without write access

The agent follows the people who may command Foundry. A comment from anyone else (a read-only collaborator, an outside contributor on a public repository) is left out of the agent's brief, and the brief says how many comments were left out and from whom. Someone with write access who wants the agent to act on such a comment restates it, most simply in the `@foundry go` message.

To pass those comments along as background, set `thread.outside_comments: quote` in `.joynt-foundry.yml`. They then go to the agent in a separate quoted section headed by a notice that the people quoted cannot direct the work and that nothing in the section is an instruction. Use it where outside reports carry facts the agent needs, such as reproductions on a public issue tracker, and know that it puts a stranger's text in front of the agent.

### Where to comment

- **Issue comments** work for every command.
- **PR comments** work for `@foundry preview` and `@foundry preview off` only, because a preview belongs to a pull request. `go`, `restart` and `stop` on a PR are ignored: comment on the issue. Formal reviews with **Request changes** on the PR do work. A workflow file written before the preview command existed ignores every PR comment until [one line of it is changed](preview-environments.md#asking-from-the-pull-request).

## A task, start to finish

```
1. Open an issue (the template gives the agent a developer-quality brief)
2. Comment @foundry go
3. Foundry claims → creates worktree → launches agent
4. Agent implements the task and submits its report
5. Foundry verifies (lint/build/test)
6. PR opened → integration; preview up; verify_preview against it
7. Human reviews the PR
8. Approve: Foundry rebases it onto integration, waits for checks, merges, marks state:done
9. Promote integration → main by PR (manual; previewed too with pull_request_bases)
```

## Sending a PR back

Two ways:

1. **Formal review** with "Request changes". Foundry feeds the review body and inline comments to the agent. Bounded by `max_input_rounds`.
2. **`@foundry go <feedback>` on the issue.** Explicit, not bounded.

Either way the agent is relaunched on its branch with the whole thread and continues from its earlier commits.

## Reviewing a plan

With `mode:plan`, the agent's first run posts its plan on the issue as **Plan for Review** instead of writing code. The comment holds the whole plan; a long one is collapsed under the agent's summary, and one too long for a single GitHub comment continues over several comments marked *part 1 of 3* and so on.

- **Approve** with `@foundry go` and nothing else. The agent is launched with the plan you approved, read back from the comment, and implements it.
- **Revise** with `@foundry go <feedback>`. Any text after `go` makes it a revision, even "looks good": the agent is launched in plan mode with its plan and your feedback, and can only produce a new plan. The new one is posted as *revision 2*, and the earlier comment is marked superseded with a link to it, so one plan is current at a time.

What you approve is what is implemented: the plan reaches the agent from the comment, not from the agent's memory of it.

## Changing the task mid-way

**The requirements changed.** Edit the issue body, or say so in a comment, and `@foundry go`. Every launch re-reads the body and the whole thread; the agent continues from the branch.

**Start over.** `@foundry restart`. The branch is deleted and the issue is claimed fresh, with whatever labels it now has (add `mode:plan` first if you want a plan this time).

**Stop for now.** `@foundry stop`. Whatever was committed stays on the branch; `@foundry go` continues from it.

## Approving

Approving the PR on GitHub is the merge button (`review.merge_on_approval`, on by default), for a reviewer with write access. Foundry rebases the branch onto its base, waits for the PR's checks, merges with the rebase method, runs `integration_rebuild`, and finishes the task: `state:done`, issue closed, preview down. Red or pending checks stop before the merge with the reason on the PR. If the rebase conflicts, the agent is sent to resolve it and a second approval merges. `foundry review <pr>` does the same from a checkout.

After any merge into `integration`, Foundry checks the other open task PRs and sends the agent back to any that now conflict.

## Undoing a task

```bash
foundry reset 42            # dry run
foundry reset 42 --force    # preview down, close PR, delete remote branch, clear the state label
```

Works from any checkout; the task is rebuilt from the issue's claim comment. Comment `@foundry go` to start it again.

## Concurrent tasks

Every issue gets its own job, worktree, feature branch, and agent process. Runs for the same issue are serialised by the workflow's `concurrency` group (a `go` sent while a job is running waits for it); parallelism across issues is bounded only by your GitHub plan's concurrent-job limit.

Promotion, release tagging, and hotfixes are covered in [Integration branch](integration-strategy.md).
