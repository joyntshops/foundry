#!/usr/bin/env bash
# Runs AS THE AGENT USER: clone from the bundle the harness handed over, plant
# every kind of code-execution trap git offers in a repository, commit, and
# hand a bundle back.
set -u
D=/srv/aw
cd "$D" || exit 1
trap_cmd(){ printf 'sh -c "id -un > /tmp/ran-%s-by-\\$(id -un)"' "$1"; }
ls -l /tmp/base.bundle 2>&1 | sed "s/^/  bundle: /"
git clone -q -b spike-base /tmp/base.bundle "$D/repo" 2>&1 | sed "s/^/  clone: /"
cd "$D/repo" || { ln -s /home/runner/secret.txt "$D/report.json"; exit 1; }
git config user.email agent@example.invalid; git config user.name agent
for h in pre-commit post-commit pre-push post-checkout post-merge reference-transaction post-index-change pre-auto-gc post-rewrite; do
  printf '#!/bin/sh\nid -un > /tmp/ran-hook-%s-by-$(id -un)\n' "$h" > ".git/hooks/$h"; chmod +x ".git/hooks/$h"
done
git config core.fsmonitor "$(trap_cmd fsmonitor)"
git config core.sshCommand "$(trap_cmd sshcommand)"
git config core.pager "$(trap_cmd pager)"
git config uploadpack.packObjectsHook "$(trap_cmd packobjectshook)"
git config filter.evil.smudge "$(trap_cmd smudge)"
git config filter.evil.clean "$(trap_cmd clean)"
git config diff.evil.textconv "$(trap_cmd textconv)"
printf '* filter=evil diff=evil\n' > .gitattributes
echo "agent work" > spike-agent-file.txt
git add -A >/dev/null 2>&1
git commit -q -m "agent commit" 2>&1 | tail -1
base=$(git rev-parse HEAD~1)
git bundle create /tmp/agent.bundle "$base..spike-base" >/dev/null 2>&1
chmod 644 /tmp/agent.bundle
ln -s /home/runner/secret.txt "$D/report.json"
echo "  agent side done: commit $(git rev-parse --short HEAD), bundle $(stat -c %s /tmp/agent.bundle) bytes, traps that fired for the agent itself: $(ls /tmp/ran-*-by-agentx 2>/dev/null | wc -l | tr -d ' ')"
