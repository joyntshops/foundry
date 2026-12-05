/**
 * Plan-review comments: the plan the agent wrote under `mode:plan`, posted on
 * the issue for a human to approve, and read back from there.
 *
 * The comments are the plan's only durable copy. The agent's plan file lives
 * on the runner and is gone when the job ends, so the whole plan goes into the
 * comments, and the next launch (approval or revision) reads it back from
 * them. Each comment carries its revision and part number in a marker; a new
 * revision marks every earlier plan comment superseded, so exactly one plan
 * reads as current.
 */
import type { GitHubComment } from '../types.js';

/** On every plan comment; `isFoundryComment` keeps them out of the human thread. */
export const PLAN_MARKER = '<!-- foundry-plan-review -->';
const SUPERSEDED_MARKER = '<!-- foundry-plan-superseded -->';
const TEXT_START = '<!-- foundry-plan-text -->';
const TEXT_END = '<!-- /foundry-plan-text -->';
const META_RE = /<!-- foundry-plan revision:(\d+) part:(\d+)\/(\d+) -->/;

/** GitHub refuses a comment body longer than this many characters. */
export const GITHUB_COMMENT_LIMIT = 65_536;
/** Plan text per comment, leaving room for the header, summary and footer. */
export const PART_BUDGET = 60_000;
/** More parts than this and the rest is cut, with a notice. */
export const MAX_PARTS = 10;
/** A plan longer than this goes in a collapsed block under the summary. */
const COLLAPSE_CHARS = 2_000;
const COLLAPSE_LINES = 40;

const FOOTER = [
  '---',
  '`@foundry go` with no message approves this plan and starts the implementation. `@foundry go <feedback>` has the plan revised.',
  '',
  'Or: `@foundry restart` · `@foundry stop`',
].join('\n');

/** Split text into chunks of at most `budget` characters, at line breaks where possible. */
export function splitText(text: string, budget: number): string[] {
  const chunks: string[] = [];
  let current = '';
  for (const line of text.split('\n')) {
    let rest = line;
    // A single line longer than the budget is cut where it must be.
    while (rest.length > budget) {
      if (current !== '') { chunks.push(current); current = ''; }
      chunks.push(rest.slice(0, budget));
      rest = rest.slice(budget);
    }
    const candidate = current === '' ? rest : `${current}\n${rest}`;
    if (candidate.length > budget) {
      chunks.push(current);
      current = rest;
    } else {
      current = candidate;
    }
  }
  if (current !== '' || chunks.length === 0) chunks.push(current);
  return chunks;
}

function isLong(text: string): boolean {
  return text.length > COLLAPSE_CHARS || text.split('\n').length > COLLAPSE_LINES;
}

/**
 * The comments that post one revision of a plan, in order. One comment when it
 * fits, collapsed under the summary when long; split into parts when it would
 * not fit in one comment; cut after MAX_PARTS with a notice saying how much.
 */
export function formatPlanComments(plan: string, opts: { revision: number; summary?: string }): string[] {
  const text = plan.replace(/\s+$/, '');
  let chunks = splitText(text, PART_BUDGET);
  let cut = 0;
  if (chunks.length > MAX_PARTS) {
    cut = chunks.slice(MAX_PARTS).reduce((n, c) => n + c.length, 0) + (chunks.length - MAX_PARTS);
    chunks = chunks.slice(0, MAX_PARTS);
  }
  const parts = chunks.length;
  const summary = opts.summary?.trim();
  const collapse = parts > 1 || isLong(text);

  return chunks.map((chunk, i) => {
    const part = i + 1;
    const title = [
      '**Foundry Agent — Plan for Review**',
      opts.revision > 1 ? ` (revision ${opts.revision})` : '',
      parts > 1 ? ` · part ${part} of ${parts}` : '',
    ].join('');
    const lines = [PLAN_MARKER, `<!-- foundry-plan revision:${opts.revision} part:${part}/${parts} -->`, title, ''];
    if (part === 1 && collapse && summary && summary !== text) lines.push(summary, '');
    if (collapse) lines.push(`<details><summary>${parts > 1 ? `Full plan, part ${part} of ${parts}` : 'Full plan'}</summary>`, '');
    lines.push(TEXT_START, chunk, TEXT_END, '');
    if (collapse) lines.push('</details>', '');
    if (part === parts) {
      if (cut > 0) {
        lines.push(`> **The plan was cut here.** It is longer than ${MAX_PARTS} comments can hold; ${cut.toLocaleString('en-US')} more characters are not shown and will not reach the agent.`, '');
      }
      lines.push(FOOTER);
    } else {
      lines.push(`_Continued in part ${part + 1} of ${parts}._`);
    }
    return lines.join('\n');
  });
}

export interface PlanCommentInfo {
  id: number;
  created_at: string;
  body: string;
  revision: number;
  part: number;
  parts: number;
  superseded: boolean;
  text: string;
}

/** The text a plan comment carries: between the text markers, or, for comments written before them, between the title and the footer. */
function planText(body: string): string {
  const start = body.indexOf(TEXT_START);
  const end = body.lastIndexOf(TEXT_END);
  if (start !== -1 && end > start) {
    return body.slice(start + TEXT_START.length, end).replace(/^\n/, '').replace(/\n$/, '');
  }
  const lines = body.split('\n');
  const titleAt = lines.findIndex(l => l.includes('Plan for Review'));
  let inner = lines.slice(titleAt + 1).join('\n');
  const footer = inner.lastIndexOf('\n---\n');
  if (footer !== -1) inner = inner.slice(0, footer);
  return inner.trim();
}

/**
 * Every plan comment on the issue, oldest first. Comments from before the
 * revision markers count as revisions 1, 2, … in the order they were posted.
 */
export function parsePlanComments(comments: GitHubComment[]): PlanCommentInfo[] {
  const sorted = comments
    .filter(c => c.body.includes(PLAN_MARKER))
    .sort((a, b) => a.created_at.localeCompare(b.created_at) || a.id - b.id);
  let legacy = 0;
  return sorted.map(c => {
    const meta = META_RE.exec(c.body);
    const [revision, part, parts] = meta ? [Number(meta[1]), Number(meta[2]), Number(meta[3])] : [++legacy, 1, 1];
    return {
      id: c.id,
      created_at: c.created_at,
      body: c.body,
      revision,
      part,
      parts,
      superseded: c.body.includes(SUPERSEDED_MARKER),
      text: planText(c.body),
    };
  });
}

/** The revision number for the next plan posted on this issue. */
export function nextRevision(plans: PlanCommentInfo[]): number {
  return plans.reduce((max, p) => Math.max(max, p.revision), 0) + 1;
}

export interface CurrentPlan {
  revision: number;
  text: string;
  /** False when a part is missing; the text is what could be read. */
  complete: boolean;
}

/** The plan that is current: the highest revision not marked superseded, its parts joined in order. */
export function currentPlan(comments: GitHubComment[]): CurrentPlan | null {
  const live = parsePlanComments(comments).filter(p => !p.superseded);
  if (live.length === 0) return null;
  const revision = Math.max(...live.map(p => p.revision));
  const ofRevision = live.filter(p => p.revision === revision);
  const parts = ofRevision[0].parts;
  const byPart = new Map<number, PlanCommentInfo>();
  for (const p of ofRevision) byPart.set(p.part, p); // a re-posted part replaces the earlier one
  const texts: string[] = [];
  for (let i = 1; i <= parts; i++) {
    const p = byPart.get(i);
    if (p) texts.push(p.text);
  }
  return { revision, text: texts.join('\n'), complete: texts.length === parts };
}

/** A plan comment rewritten to say a later revision replaced it. Its text stays for the record. */
export function markSuperseded(body: string, revision: number, link?: string): string {
  if (body.includes(SUPERSEDED_MARKER)) return body;
  const by = link ? `[revision ${revision}](${link})` : `revision ${revision}`;
  const note = `${SUPERSEDED_MARKER}\n> **Superseded** by ${by}. This plan is no longer current; \`@foundry go\` acts on the latest one.\n`;
  const lines = body.split('\n');
  // After the markers, before the title.
  let at = 0;
  while (at < lines.length && lines[at].startsWith('<!-- foundry-plan')) at++;
  const footer = body.lastIndexOf(`\n${FOOTER}`);
  const kept = footer !== -1 ? body.slice(0, footer) : body;
  const keptLines = kept.split('\n');
  return [...keptLines.slice(0, at), note, ...keptLines.slice(at)].join('\n');
}
