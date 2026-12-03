import { describe, it, expect, beforeEach, afterEach } from 'vitest';
import * as github from './github.js';
import { MockGitHubClient } from './__tests__/mock-github-client.js';
import { DEFAULTS } from '../config.js';
import { canCommand, writers } from './authorize.js';
import type { FoundryConfig } from '../types.js';

const config: FoundryConfig = { ...DEFAULTS, repo: 'o/r' };

describe('canCommand', () => {
  let mock: MockGitHubClient;
  let original: github.GitHubClient;
  beforeEach(() => { original = github.getClient(); mock = new MockGitHubClient(); github.setClient(mock); });
  afterEach(() => { github.setClient(original); });

  it('allows write and admin', async () => {
    mock.collaboratorPermission = 'write';
    expect(await canCommand(config, 'alice')).toBe(true);
    mock.collaboratorPermission = 'admin';
    expect(await canCommand(config, 'alice')).toBe(true);
    expect(mock.getCalls('getCollaboratorPermission')[0].args).toEqual(['o/r', 'alice']);
  });

  it('refuses read, triage, none, and an empty login', async () => {
    for (const p of ['read', 'triage', 'none']) {
      mock.collaboratorPermission = p;
      expect(await canCommand(config, 'mallory')).toBe(false);
    }
    expect(await canCommand(config, '')).toBe(false);
  });

  it('fails closed when the permission cannot be read', async () => {
    mock.errors.set('getCollaboratorPermission', new Error('403'));
    expect(await canCommand(config, 'alice')).toBe(false);
  });
});

describe('writers', () => {
  let mock: MockGitHubClient;
  let original: github.GitHubClient;
  beforeEach(() => { original = github.getClient(); mock = new MockGitHubClient(); github.setClient(mock); });
  afterEach(() => { github.setClient(original); });

  it('returns the logins with write or admin, looking each one up once', async () => {
    mock.permissions = new Map([['alice', 'admin'], ['bob', 'write'], ['carol', 'read'], ['dave', 'triage'], ['eve', 'none']]);
    const out = await writers(config, ['alice', 'bob', 'carol', 'alice', 'dave', 'eve', 'bob']);
    expect([...out].sort()).toEqual(['alice', 'bob']);
    expect(mock.getCalls('getCollaboratorPermission').map(c => c.args[1]).sort()).toEqual(['alice', 'bob', 'carol', 'dave', 'eve']);
  });

  it('fails closed for a login whose permission cannot be read, without losing the others', async () => {
    mock.permissions = new Map<string, string | Error>([['alice', 'write'], ['bob', new Error('502')]]);
    expect([...(await writers(config, ['alice', 'bob']))]).toEqual(['alice']);
  });

  it('never authorizes an empty login and makes no call for it', async () => {
    expect((await writers(config, ['', ''])).size).toBe(0);
    expect(mock.getCalls('getCollaboratorPermission')).toHaveLength(0);
  });
});
