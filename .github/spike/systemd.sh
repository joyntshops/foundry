#!/usr/bin/env bash
# Runs AS THE RUNNER USER. Question: can one systemd-run command give the agent
# a read-only view of the machine, with no permission changes to any file?
set -u
AG=agentx
hdr(){ echo; echo "================ $1"; }
p(){ printf '  %-62s : %s\n' "$1" "$2"; }
sudo useradd -m -s /bin/bash "$AG"
sudo mkdir -p /opt/spike && sudo cp "$GITHUB_WORKSPACE/.github/spike/boxprobe.sh" /opt/spike/ && sudo chmod 755 /opt/spike/boxprobe.sh
npm install -g --no-audit --no-fund @anthropic-ai/claude-code@2.1.312 >/dev/null 2>&1
HARNESS_ENV_SECRET=CANARY_PROCENV_55aa sleep 900 &
python3 -c 'import time; time.sleep(900)' CANARY_ARGV_aa11 &
python3 -m http.server 8899 --bind 127.0.0.1 --directory /usr/share/doc >/dev/null 2>&1 &
sleep 1

hdr "0. Facts"
p "image / systemd" "${ImageOS:-?} ${ImageVersion:-?} / $(systemctl --version | head -1)"

plain(){ sudo -u "$AG" -H env -i PATH="$PATH" HOME="/home/$AG" "$@"; }
box(){ sudo systemd-run --pipe --wait --collect --quiet --uid="$AG" --gid="$AG" \
  -p ProtectSystem=strict -p ReadWritePaths="/home/$AG" -p PrivateTmp=yes \
  -p NoNewPrivileges=yes -p ProtectProc=invisible \
  -p WorkingDirectory="/home/$AG" -E HOME="/home/$AG" -E PATH="$PATH" "${BOXOPTS[@]}" "$@"; }
BOXOPTS=()

hdr "1. Baseline: separate user, nothing else (the result that needed the sweep)"
plain bash /opt/spike/boxprobe.sh "$PATH" quick
sudo rm -f /usr/local/bin/git; sudo pkill -KILL -u "$AG"; hash -r

hdr "2. Same user inside one systemd-run sandbox; no file permissions changed"
t0=$(date +%s%N); box true; p "overhead of starting the sandbox" "$(( ($(date +%s%N)-t0)/1000000 )) ms (exit $?)"
box bash -c 'exit 7'; p "exit code comes back to the harness" "$? (expected 7)"
p "output comes back to the harness" "$(box bash -c 'echo out; echo err >&2' 2>&1 | tr '\n' ' ')"
box bash /opt/spike/boxprobe.sh "$PATH" full
p "agent processes left after the sandbox ended (no pkill)" "$(pgrep -u "$AG" | wc -l | tr -d ' ')"
p "harness: /usr/local/bin/git exists" "$([ -e /usr/local/bin/git ] && echo YES || echo no)"
p "harness: world-writable directories still on its own PATH" "$(n=0; IFS=: read -ra parts <<< "$PATH"; for d in "${parts[@]}"; do [ -d "$d" ] && [ -n "$(find "$d" -maxdepth 0 -perm -0002)" ] && n=$((n+1)); done; echo $n) (untouched, and it no longer matters)"

hdr "3. Add a per-sandbox network rule: only loopback"
BOXOPTS=(-p IPAddressDeny=any -p IPAddressAllow=localhost)
p "agent reaches https://example.com" "$(box bash -c "curl -sS -m 8 -o /dev/null -w '%{http_code}' https://example.com 2>/dev/null || echo failed")"
p "agent reaches https://1.1.1.1" "$(box bash -c "curl -sS -m 8 -o /dev/null -w '%{http_code}' https://1.1.1.1 2>/dev/null || echo failed")"
p "agent reaches the harness on 127.0.0.1:8899" "$(box bash -c "curl -sS -m 5 -o /dev/null -w '%{http_code}' http://127.0.0.1:8899/ 2>/dev/null || echo failed")"
p "agent can resolve names" "$(box bash -c 'getent hosts example.com >/dev/null 2>&1 && echo yes || echo no')"
p "harness reaches https://example.com" "$(curl -sS -m 8 -o /dev/null -w '%{http_code}' https://example.com 2>/dev/null || echo failed)"
echo; echo "spike finished"; exit 0
