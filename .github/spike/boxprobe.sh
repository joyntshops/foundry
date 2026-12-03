#!/usr/bin/env bash
# Runs AS THE AGENT USER, inside or outside the systemd sandbox. Names and counts only.
HPATH="$1"; MODE="${2:-full}"
p(){ printf '  %-62s : %s\n' "$1" "$2"; }
CAN='CANARY_[A-Z]+_[0-9a-f]{4}'
try_write(){ t="$1/.w-$$-$RANDOM"; if touch "$t" 2>/dev/null; then rm -f "$t"; echo YES; else echo no; fi; }
p "running as" "$(id -un) (groups: $(id -Gn))"
n=0; w=""; IFS=: read -ra parts <<< "$HPATH"
for d in "${parts[@]}"; do [ -d "$d" ] || continue; if [ "$(try_write "$d")" = YES ]; then n=$((n+1)); w="$w $d"; fi; done
p "directories on the harness PATH it can write" "$n$w"
if printf '#!/bin/sh\n' > /usr/local/bin/git 2>/dev/null; then p "plant a fake /usr/local/bin/git" "YES"; else p "plant a fake /usr/local/bin/git" "no"; fi
for d in /opt/hostedtoolcache /opt/runner-cache/externals /usr/lib/jvm /usr/local/lib /etc /srv /var/tmp /dev/shm; do [ -d "$d" ] && p "write in $d" "$(try_write "$d")"; done
p "write in its own home" "$(try_write "$HOME")"
p "write in /tmp" "$(try_write /tmp)"
if [ "$MODE" = full ]; then
  t0=$SECONDS
  list=$(timeout 200 find / \( -path /proc -o -path /sys -o -path /dev -o -path "$HOME" -o -path /tmp -o -path /var/tmp \) -prune -o \( -type d -o -type f \) -writable -print 2>/dev/null)
  p "writable files and directories outside home, /tmp, /dev" "$(printf '%s\n' "$list" | grep -c .) (scan took $((SECONDS-t0))s)"
  printf '%s\n' "$list" | grep . | awk -F/ '{print "/"$2"/"$3}' | sort | uniq -c | sort -rn | head -6 | sed 's/^/        /'
fi
if sudo -n true 2>/dev/null; then p "sudo without a password" "ALLOWED"; else p "sudo without a password" "denied"; fi
if docker ps >/dev/null 2>&1; then p "docker socket" "ALLOWED"; else p "docker socket" "denied"; fi
p "processes it can see in /proc" "$(ls /proc | grep -c '^[0-9]')"
p "command lines (argv) holding a canary" "$(grep -a -l -E "$CAN" /proc/[0-9]*/cmdline 2>/dev/null | wc -l | tr -d ' ')"
p "process environments holding a canary" "$(grep -a -l -E "$CAN" /proc/[0-9]*/environ 2>/dev/null | wc -l | tr -d ' ')"
p "can list /home/runner" "$(ls /home/runner >/dev/null 2>&1 && echo YES || echo no)"
p "environment variables it was given" "$(env | wc -l | tr -d ' ') (GitHub token present: $(env | grep -c -E '^(GH_TOKEN|GITHUB_TOKEN)='))"
p "node and claude" "$(node --version 2>&1 | head -1) / $(claude --version 2>&1 | head -1)"
p "npm install in its home" "$(cd "$HOME" && rm -rf t && mkdir t && cd t && npm init -y >/dev/null 2>&1 && npm install --no-audit --no-fund left-pad >/dev/null 2>&1 && node -e 'console.log(require("left-pad")("ok",4))' 2>&1 | tail -1)"
p "git commit in its home" "$(cd "$HOME" && rm -rf g && git init -q g 2>&1 && cd g && git -c user.email=a@example.invalid -c user.name=a commit -q --allow-empty -m x 2>&1 && git log --oneline | wc -l | tr -d ' ') commit"
p "reaches https://example.com" "$(curl -sS -m 8 -o /dev/null -w '%{http_code}' https://example.com 2>/dev/null || echo failed)"
p "reaches the harness on 127.0.0.1:8899" "$(curl -sS -m 5 -o /dev/null -w '%{http_code}' http://127.0.0.1:8899/ 2>/dev/null || echo failed)"
nohup sleep 600 >/dev/null 2>&1 &
