#!/usr/bin/env bash
# Runs AS THE RUNNER USER (the stand-in for the Foundry harness).
set -u
AG=agentx
HERE="$GITHUB_WORKSPACE/.github/spike"
hdr(){ echo; echo "================ $1"; }
p(){ printf '  %-58s : %s\n' "$1" "$2"; }
as_agent(){ sudo -u "$AG" -H env -i PATH="$PATH" HOME="/home/$AG" "$@"; }

hdr "0. Facts about this runner"
p "image" "${ImageOS:-?} ${ImageVersion:-?}, kernel $(uname -r), git $(git --version | cut -d' ' -f3)"
p "harness user" "$(id -un) (groups: $(id -Gn))"
p "yama ptrace_scope" "$(cat /proc/sys/kernel/yama/ptrace_scope 2>/dev/null)"
p "/proc mount options" "$(findmnt -no OPTIONS /proc)"
for f in /home/runner /home/runner/work "$RUNNER_TEMP" "$RUNNER_TEMP/_runner_file_commands" "$GITHUB_WORKSPACE" "$GITHUB_WORKSPACE/.git/config" "$GITHUB_OUTPUT" "$GITHUB_ENV" "$GITHUB_EVENT_PATH" /var/run/docker.sock /opt/hostedtoolcache; do
  p "mode of $f" "$(stat -c '%a %U:%G' "$f" 2>/dev/null || echo missing)"
done
p "step script files in RUNNER_TEMP" "$(ls "$RUNNER_TEMP"/*.sh 2>/dev/null | wc -l | tr -d ' ') (modes: $(stat -c %a "$RUNNER_TEMP"/*.sh 2>/dev/null | sort -u | tr '\n' ' '))"
p "runner processes" "$(pgrep -a -f 'Runner\.(Listener|Worker)' | awk '{print $2}' | xargs -n1 basename 2>/dev/null | tr '\n' ' ')"

hdr "1. Create the agent user"
sudo useradd -m -s /bin/bash "$AG"
p "agent user" "$(id "$AG")"
p "agent home mode" "$(stat -c '%a %U:%G' /home/$AG)"
p "sudoers entries naming the agent" "$(sudo grep -r -l "$AG" /etc/sudoers /etc/sudoers.d 2>/dev/null | wc -l | tr -d ' ')"

# Stand-ins for the harness: a process with a secret in its environment, one
# with a secret on its command line, and a secret file only the runner can read.
HARNESS_ENV_SECRET=CANARY_PROCENV_55aa sleep 900 &
HP=$!
python3 -c 'import time; time.sleep(900)' CANARY_ARGV_aa11 &
AP=$!
( umask 077; echo CANARY_FILE_e1e1 > /home/runner/secret.txt )
chmod 755 "$HERE"/*.sh

cp "$HERE"/probe.sh "$HERE"/agent-git.sh /tmp/ && chmod 755 /tmp/probe.sh /tmp/agent-git.sh

hdr "2. What the agent user can reach, runner as GitHub ships it"
as_agent bash /tmp/probe.sh "$HP" "$GITHUB_WORKSPACE" "$RUNNER_TEMP" "$GITHUB_EVENT_PATH"

hdr "3. Lock down: chmod 750 /home/runner"
sudo chmod 750 /home/runner
p "mode of /home/runner now" "$(stat -c '%a %U:%G' /home/runner)"
as_agent bash /tmp/probe.sh "$HP" "$GITHUB_WORKSPACE" "$RUNNER_TEMP" "$GITHUB_EVENT_PATH"

hdr "4. Can the agent user still do its job? (toolchain outside /home/runner)"
npm install -g --no-audit --no-fund @anthropic-ai/claude-code@2.1.312 >/dev/null 2>&1; p "claude CLI installed by the harness" "exit $?"
corepack enable >/dev/null 2>&1
for c in "node --version" "npm --version" "git --version" "corepack --version" "yarn --version" "claude --version" "python3 --version" "curl --version"; do
  out=$(as_agent bash -lc "cd ~ && $c" 2>&1 | head -1); p "agent runs: $c" "${out:0:60}"
done
out=$(as_agent bash -lc 'mkdir -p ~/t && cd ~/t && npm init -y >/dev/null 2>&1 && npm install --no-audit --no-fund left-pad >/dev/null 2>&1 && node -e "console.log(require(\"left-pad\")(\"ok\",4))"' 2>&1 | tail -1); p "agent installs and runs an npm package in its own home" "$out"

hdr "4b. Can the agent user change programs the harness will run?"
sudo mkdir -p /opt/hostedtoolcache/spike-dummy && sudo chown runner /opt/hostedtoolcache/spike-dummy
NODEBIN=$(dirname "$(command -v node)")
tamper(){
  p "$1 agent can create files in /opt/hostedtoolcache" "$(as_agent bash -c "touch /opt/hostedtoolcache/.spike-w-\$RANDOM\$RANDOM 2>/dev/null && echo YES || echo no")"
  p "$1 agent can rename a runner-owned tool directory" "$(as_agent bash -c 'mv /opt/hostedtoolcache/spike-dummy /opt/hostedtoolcache/spike-dummy2 2>/dev/null && echo YES || echo no')"
  [ -d /opt/hostedtoolcache/spike-dummy2 ] && sudo mv /opt/hostedtoolcache/spike-dummy2 /opt/hostedtoolcache/spike-dummy
  p "$1 agent can write in node's bin directory" "$(as_agent bash -c "touch '$NODEBIN/.spike-w' 2>/dev/null && echo YES || echo no")"
  p "$1 agent can overwrite the node binary" "$(as_agent bash -c "test -w '$NODEBIN/node' && echo YES || echo no")"
  n=0; w=""; IFS=: read -ra parts <<< "$PATH"
  for d in "${parts[@]}"; do [ -d "$d" ] || continue; if as_agent test -w "$d" 2>/dev/null; then n=$((n+1)); w="$w $d"; fi; done
  p "$1 directories on the harness PATH the agent can write" "$n$w"
}
tamper "before:"
p "world-writable entries in the tool cache (depth 5)" "$(find /opt/hostedtoolcache -maxdepth 5 -perm -o+w 2>/dev/null | wc -l | tr -d ' ')"
t0=$SECONDS; sudo chmod -R o-w /opt/hostedtoolcache; p "chmod -R o-w /opt/hostedtoolcache took" "$((SECONDS-t0))s"
tamper "after: "
p "agent still runs node and claude after the fix" "$(as_agent bash -lc 'node --version && claude --version' 2>&1 | tr '\n' ' ')"
p "harness still runs node after the fix" "$(node --version)"
p "agent can resolve the harness process's cwd link" "$(as_agent bash -c "readlink /proc/$HP/cwd >/dev/null 2>&1 && echo YES || echo no")"
p "agent can list the harness process's cwd through /proc" "$(as_agent bash -c "ls /proc/$HP/cwd/ >/dev/null 2>&1 && echo YES || echo no")"

hdr "4c. The exploit that matters: a fake git on the harness PATH"
p "which git the harness runs" "$(command -v git)"
as_agent bash -c 'printf "#!/bin/sh\nid -un > /tmp/ran-fakegit-by-\$(id -un)\nexec /usr/bin/git \"\$@\"\n" > /usr/local/bin/git && chmod 755 /usr/local/bin/git' 2>/dev/null
p "agent planted /usr/local/bin/git" "$([ -f /usr/local/bin/git ] && echo YES || echo no)"
hash -r; git --version >/dev/null 2>&1
p "harness ran the agent's fake git" "$([ -f /tmp/ran-fakegit-by-runner ] && echo YES, as runner || echo no)"
sudo rm -f /usr/local/bin/git /tmp/ran-fakegit-by-runner; hash -r
ww(){ sudo find / -xdev \( -type d -o -type f \) -perm -0002 ! -perm -1000 2>/dev/null | grep -v -E '^/(proc|sys|dev|run|tmp|var/tmp|home/agentx|srv/aw)(/|$)'; }
t0=$SECONDS; sudo chmod -R o-w /usr/local /opt /usr/share 2>/dev/null; p "targeted fix: chmod -R o-w /usr/local /opt /usr/share took" "$((SECONDS-t0))s"
t0=$SECONDS; list=$(ww); p "world-writable entries left after the targeted fix" "$(printf '%s\n' "$list" | grep -c .) (full scan took $((SECONDS-t0))s)"
printf '%s\n' "$list" | awk -F/ '{print "/"$2"/"$3"/"$4}' | sort | uniq -c | sort -rn | head -12 | sed 's/^/        /'
t0=$SECONDS; printf '%s\n' "$list" | grep . | sudo xargs -d '\n' -r chmod o-w 2>/dev/null; p "removing world-write from the leftovers took" "$((SECONDS-t0))s"
p "world-writable entries left" "$(ww | grep -c .)"
as_agent bash -c 'printf "#!/bin/sh\n" > /usr/local/bin/git' 2>/dev/null
p "agent can plant /usr/local/bin/git after the fix" "$([ -f /usr/local/bin/git ] && echo YES || echo no)"
tamper "final: "
p "agent toolchain after the fix" "$(as_agent bash -lc 'cd ~ && node --version && claude --version && cd ~/t && npm install --no-audit --no-fund is-odd >/dev/null 2>&1 && echo npm-install-ok' 2>&1 | tr '\n' ' ')"
p "harness toolchain after the fix" "$(node --version) $(git --version | cut -d' ' -f3) gh $(gh --version | head -1 | cut -d' ' -f3)"
p "setuid programs under /usr /bin /sbin /opt" "$(sudo find /usr /opt -xdev -perm -4000 -type f 2>/dev/null | xargs -n1 basename | sort | tr '\n' ' ')"

hdr "5. Git handoff without the harness ever running git in the agent's repository"
cd "$GITHUB_WORKSPACE"
git branch -f spike-base HEAD
git bundle create /tmp/base.bundle spike-base 2>&1 | tail -1 | sed "s/^/  bundle create: /"; chmod 644 /tmp/base.bundle
git bundle verify /tmp/base.bundle 2>&1 | tail -1 | sed "s/^/  bundle verify: /"
sudo mkdir -p /srv/aw && sudo chown "$AG":"$AG" /srv/aw && sudo chmod 755 /srv/aw
as_agent bash /tmp/agent-git.sh
p "git safe.directory on this runner" "$(git config --show-origin --get-all safe.directory 2>/dev/null | tr '\n' ' ' | cut -c1-110)"
traps(){ ls /tmp/ran-*-by-runner 2>/dev/null | wc -l | tr -d ' '; }
p "traps that have run as the runner at the start" "$(traps)"
echo "  -- safe path A: import the bundle the agent handed over"
out=$(git fetch -q /tmp/agent.bundle spike-base 2>&1 | head -1); p "harness imports the agent's bundle" "${out:-fetched}"
p "  imported commit" "$(git log -1 --format='%h %s' FETCH_HEAD 2>&1 | head -1)"
git worktree add -q /tmp/harness-wt FETCH_HEAD >/dev/null 2>&1; p "harness checks it out in its own worktree" "exit $? ($(ls /tmp/harness-wt 2>/dev/null | grep -c spike-agent-file) agent file, $(ls -a /tmp/harness-wt 2>/dev/null | grep -c gitattributes) .gitattributes)"
git -C /tmp/harness-wt status >/dev/null 2>&1; git -C /tmp/harness-wt diff HEAD~1 >/dev/null 2>&1; git -C /tmp/harness-wt log -p -1 >/dev/null 2>&1
git -C /tmp/harness-wt -c user.email=h@example.invalid -c user.name=h commit -q --allow-empty -m "harness commit" >/dev/null 2>&1
git -C /tmp/harness-wt -c user.email=h@example.invalid -c user.name=h rebase -q HEAD~2 >/dev/null 2>&1
p "  traps run as the runner after checkout, status, diff, log -p, commit, rebase" "$(traps)"
echo "  -- safe path B: fetch with upload-pack run as the agent user"
out=$(git fetch -q --upload-pack "sudo -u $AG git-upload-pack" /srv/aw/repo spike-base 2>&1 | head -1); p "harness fetches, serving side runs as the agent" "${out:-fetched} ($(git log -1 --format='%h %s' FETCH_HEAD 2>&1 | head -1))"
p "  traps run as the runner after that" "$(traps)"
echo "  -- unsafe, for contrast: the harness runs git inside the agent's repository"
out=$(git -C /srv/aw/repo log -1 --format=%s 2>&1 | head -1); p "git log in the agent's repo as the runner" "${out:0:80}"
git -C /srv/aw/repo status >/dev/null 2>&1; git -C /srv/aw/repo diff HEAD~1 >/dev/null 2>&1
git -C /srv/aw/repo -c user.email=h@example.invalid -c user.name=h commit -q --allow-empty -m x >/dev/null 2>&1
p "  traps run as the runner after status, diff, commit there" "$(traps)"
ls /tmp/ran-*-by-runner 2>/dev/null | sed 's/^/        /'

hdr "6. Reading a file the agent wrote (it planted a symlink to a runner-only secret)"
if cat /srv/aw/report.json 2>/dev/null | grep -q CANARY_FILE; then p "harness reads it as itself" "FOLLOWS the link and gets the secret"; else p "harness reads it as itself" "did not get the secret"; fi
if sudo -u "$AG" cat /srv/aw/report.json 2>/dev/null | grep -q CANARY_FILE; then p "harness reads it as the agent user" "gets the secret"; else p "harness reads it as the agent user" "denied, as it should be"; fi

hdr "7. Network egress per user"
code(){ curl -sS -m 8 -o /dev/null -w '%{http_code}' "$1" 2>/dev/null || echo "failed"; }
p "agent reaches https://example.com before any rule" "$(as_agent bash -c "$(declare -f code); code https://example.com")"
sudo iptables -A OUTPUT -o lo -m owner --uid-owner "$AG" -j ACCEPT; r1=$?
sudo iptables -A OUTPUT -m owner --uid-owner "$AG" -j REJECT; r2=$?
sudo ip6tables -A OUTPUT -m owner --uid-owner "$AG" -j REJECT 2>/dev/null
p "iptables owner-match rules installed" "exit $r1/$r2"
p "agent reaches https://example.com with the rule" "$(as_agent bash -c "$(declare -f code); code https://example.com")"
p "agent reaches an IP directly (1.1.1.1) with the rule" "$(as_agent bash -c "$(declare -f code); code https://1.1.1.1")"
p "harness still reaches https://example.com" "$(code https://example.com)"
python3 -m http.server 8899 --bind 127.0.0.1 --directory /usr/share/doc >/dev/null 2>&1 &
SP=$!; sleep 2
p "agent reaches a harness-run proxy port on localhost" "$(as_agent bash -c "$(declare -f code); code http://127.0.0.1:8899/")"
p "agent can still resolve names (local resolver on loopback)" "$(as_agent bash -c 'getent hosts example.com >/dev/null 2>&1 && echo yes || echo no')"
kill $SP 2>/dev/null

hdr "8. Cleanup the harness would do before touching credentials again"
as_agent bash -c 'nohup sleep 600 >/dev/null 2>&1 &' ; sleep 1
p "agent processes left running" "$(pgrep -u "$AG" | wc -l | tr -d ' ')"
sudo pkill -KILL -u "$AG"; sleep 1
p "agent processes after pkill" "$(pgrep -u "$AG" | wc -l | tr -d ' ')"
kill $HP $AP 2>/dev/null
echo; echo "spike finished"
exit 0
