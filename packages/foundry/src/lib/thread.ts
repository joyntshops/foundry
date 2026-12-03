/**
 * The human thread on an issue: what the agent is given at every launch.
 *
 * Comments never start work, but what the people directing the work write on
 * the issue is context the agent must have. At each launch Foundry collects
 * the issue's comments, drops its own (status, claim, preview, plan, and any
 * other bot comment), strips the command text off command comments, and
 * writes what is left into the issue file after the body, in order.
 *
 * Only comments from people who may command Foundry (write or admin on the
 * repository, `lib/authorize.ts`) are handed to the agent as instructions.
 * Anyone who can see an issue can comment on it, and a launch that a writer
 * started must not carry a stranger's comment in with the writer's standing.
 * Comments from everyone else are left out and counted, or, with
 * `thread.outside_comments: quote`, passed along as quoted background that
 * the issue file tells the agent not to follow.
 */
import * as github from './github.js';
import * as log from './log.js';
import { writers } from './authorize.js';
import { commandRemainder, isBotLogin } from './webhook.js';
import type { FoundryConfig, GitHubComment } from '../types.js';

export interface ThreadComment {
  author: string;
  created_at: string;
  body: string;
}

export interface HumanThread {
  /** From people with write access, oldest first. These are instructions. */
  comments: ThreadComment[];
  /** From everyone else, oldest first; filled only with `thread.outside_comments: quote`. Background, never instructions. */
  outside: ThreadComment[];
  /** Comments from people without write access that were left out altogether. */
  omitted: { count: number; authors: string[] };
}

export const EMPTY_THREAD: HumanThread = { comments: [], outside: [], omitted: { count: 0, authors: [] } };

/** Foundry's own comments all carry an HTML marker; the author check covers the rest. */
export function isFoundryComment(comment: GitHubComment): boolean {
  const login = comment.user?.login ?? '';
  return isBotLogin(login) || comment.body.includes('<!-- foundry-');
}

/** The human comments with a body left after the command text is stripped, oldest first. */
function humanComments(config: FoundryConfig, comments: GitHubComment[]): ThreadComment[] {
  const out: ThreadComment[] = [];
  const sorted = [...comments].sort((a, b) => a.created_at.localeCompare(b.created_at));
  for (const c of sorted) {
    if (isFoundryComment(c)) continue;
    const remainder = commandRemainder(c.body, config);
    const body = (remainder === null ? c.body : remainder).trim();
    if (body === '') continue;
    out.push({ author: c.user?.login ?? '', created_at: c.created_at, body });
  }
  return out;
}

/** Only the exact value turns quoting on; anything else, a typo included, leaves outside comments out. */
function quotesOutsideComments(config: FoundryConfig): boolean {
  return config.thread?.outside_comments === 'quote';
}

/**
 * Reduce raw comments to the thread. `authorized` holds the logins that may
 * command Foundry; a comment whose author is not in it never reaches
 * `comments`.
 */
export function threadFromComments(config: FoundryConfig, comments: GitHubComment[], authorized: ReadonlySet<string>): HumanThread {
  const thread: HumanThread = { comments: [], outside: [], omitted: { count: 0, authors: [] } };
  const quote = quotesOutsideComments(config);
  for (const c of humanComments(config, comments)) {
    // An authorless comment is never an instruction, whatever the set holds.
    if (c.author !== '' && authorized.has(c.author)) {
      thread.comments.push(c);
    } else if (quote) {
      thread.outside.push({ ...c, author: c.author || 'unknown' });
    } else {
      thread.omitted.count++;
      const who = c.author || 'unknown';
      if (!thread.omitted.authors.includes(who)) thread.omitted.authors.push(who);
    }
  }
  return thread;
}

/**
 * Fetch, authorize each distinct author once, and reduce. A failed permission
 * lookup counts that author as outside. Throws only when the comments
 * themselves cannot be read; the caller then launches with the body alone.
 */
export async function collectThread(config: FoundryConfig, issue: number): Promise<HumanThread> {
  const comments = await github.getComments(config.repo, issue);
  const authors = [...new Set(humanComments(config, comments).map(c => c.author))];
  const authorized = await writers(config, authors);
  const thread = threadFromComments(config, comments, authorized);
  if (thread.omitted.count > 0) {
    log.info(`#${issue}: left ${thread.omitted.count} comment(s) out of the agent's brief; their authors have no write access to ${config.repo}: ${thread.omitted.authors.join(', ')}.`);
  }
  if (thread.outside.length > 0) {
    log.info(`#${issue}: ${thread.outside.length} comment(s) from people without write access go to the agent as quoted background (thread.outside_comments: quote).`);
  }
  return thread;
}
