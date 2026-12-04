import { describe, it, expect } from 'vitest';
import type { GitHubComment } from '../types.js';
import {
  GITHUB_COMMENT_LIMIT, MAX_PARTS, PART_BUDGET, PLAN_MARKER,
  currentPlan, formatPlanComments, markSuperseded, nextRevision, parsePlanComments, splitText,
} from './plan-comment.js';

let nextId = 1;
function asComments(bodies: string[], start = '2026-12-01T00:00:00Z'): GitHubComment[] {
  const t0 = Date.parse(start);
  return bodies.map((body, i) => ({
    id: nextId++,
    body,
    user: { login: 'joynt-foundry[bot]' },
    created_at: new Date(t0 + i * 1000).toISOString(),
  }));
}

/** A plan of `n` characters in lines of 79 plus a newline, so it splits at line breaks. */
function planOf(n: number): string {
  const line = 'x'.repeat(79);
  let s = '';
  let i = 0;
  while (s.length < n) s += (s ? '\n' : '') + `${i++} ${line}`;
  return s.slice(0, n);
}

describe('formatPlanComments', () => {
  it('posts a short plan whole, in one comment, with the commands', () => {
    const [body, ...rest] = formatPlanComments('1. Add the field\n2. Test it', { revision: 1, summary: 'Two steps.' });
    expect(rest).toEqual([]);
    expect(body).toContain(PLAN_MARKER);
    expect(body).toContain('1. Add the field\n2. Test it');
    expect(body).not.toContain('<details>');
    expect(body).toContain('`@foundry go` with no message approves this plan');
    expect(body).not.toMatch(/\/home\/runner|\.claude\/plans/);
  });

  it('collapses a long plan under its summary', () => {
    const plan = planOf(5_000);
    const [body] = formatPlanComments(plan, { revision: 1, summary: 'Six steps, mostly in the cart.' });
    const summaryAt = body.indexOf('Six steps, mostly in the cart.');
    const detailsAt = body.indexOf('<details><summary>Full plan</summary>');
    expect(summaryAt).toBeGreaterThan(-1);
    expect(detailsAt).toBeGreaterThan(summaryAt);
    expect(body).toContain(plan);
  });

  it('splits a plan just over the comment limit into parts that each fit, and reads them back whole', () => {
    const plan = planOf(GITHUB_COMMENT_LIMIT + 100);
    const bodies = formatPlanComments(plan, { revision: 1, summary: 'Big.' });
    expect(bodies.length).toBe(2);
    for (const b of bodies) expect(b.length).toBeLessThan(GITHUB_COMMENT_LIMIT);
    expect(bodies[0]).toContain('part 1 of 2');
    expect(bodies[0]).not.toContain('approves this plan');
    expect(bodies[1]).toContain('approves this plan');
    const back = currentPlan(asComments(bodies));
    expect(back).toEqual({ revision: 1, text: plan, complete: true });
  });

  it('cuts a plan longer than the part limit, saying so and how much', () => {
    const plan = planOf(PART_BUDGET * (MAX_PARTS + 1) + 10);
    const bodies = formatPlanComments(plan, { revision: 1 });
    expect(bodies.length).toBe(MAX_PARTS);
    for (const b of bodies) expect(b.length).toBeLessThan(GITHUB_COMMENT_LIMIT);
    expect(bodies.at(-1)).toMatch(/The plan was cut here\..*[\d,]+ more characters are not shown/);
  });

  it('numbers revisions after the first', () => {
    const [body] = formatPlanComments('Plan', { revision: 3 });
    expect(body).toContain('Plan for Review** (revision 3)');
  });
});

describe('splitText', () => {
  it('keeps every character, at line breaks where it can and mid-line where it must', () => {
    const text = `short\n${'y'.repeat(25)}\nend`;
    const chunks = splitText(text, 10);
    expect(chunks.every(c => c.length <= 10)).toBe(true);
    expect(chunks.join('').replace(/\n/g, '')).toBe(text.replace(/\n/g, ''));
  });
});

describe('revisions on the issue', () => {
  it('a revision leaves exactly one plan current, and that is the one read back', () => {
    const first = asComments(formatPlanComments('Plan A', { revision: 1 }), '2026-12-01T00:00:00Z');
    const plans1 = parsePlanComments(first);
    expect(nextRevision(plans1)).toBe(2);

    const second = asComments(formatPlanComments('Plan B', { revision: 2 }), '2026-12-01T01:00:00Z');
    const link = `https://github.com/o/r/issues/1#issuecomment-${second[0].id}`;
    const updated = first.map(c => ({ ...c, body: markSuperseded(c.body, 2, link) }));
    const all = [...updated, ...second];

    const current = parsePlanComments(all).filter(p => !p.superseded);
    expect(current.map(p => p.revision)).toEqual([2]);
    expect(currentPlan(all)).toEqual({ revision: 2, text: 'Plan B', complete: true });
    expect(updated[0].body).toContain(`Superseded** by [revision 2](${link})`);
    expect(updated[0].body).not.toContain('approves this plan');
    // Marking twice changes nothing.
    expect(markSuperseded(updated[0].body, 3)).toBe(updated[0].body);
  });

  it('reads plan comments written before revision markers', () => {
    const legacy = [
      PLAN_MARKER,
      '**Foundry Agent — Plan for Review**',
      '',
      '1. Old step',
      '',
      '---',
      'Comment `@foundry go` to approve the plan, or `@foundry go <feedback>` to have it revised.',
    ].join('\n');
    const comments = asComments([legacy]);
    expect(currentPlan(comments)).toEqual({ revision: 1, text: '1. Old step', complete: true });
    expect(nextRevision(parsePlanComments(comments))).toBe(2);
  });

  it('reports a plan with a missing part as incomplete', () => {
    const bodies = formatPlanComments(planOf(GITHUB_COMMENT_LIMIT + 100), { revision: 1 });
    const back = currentPlan(asComments([bodies[1]]));
    expect(back?.complete).toBe(false);
  });

  it('is null when the issue has no plan', () => {
    expect(currentPlan(asComments(['just a comment']))).toBeNull();
  });
});
