#!/usr/bin/env bash
# Runs AS THE AGENT USER. Reports what it can reach. Prints names, counts and
# paths only, never the contents of anything it finds.
HP="$1"; WS="$2"; RT="$3"; EVENT="$4"
p(){ printf '  %-58s : %s\n' "$1" "$2"; }
CAN='CANARY_[A-Z]+_[0-9a-f]{4}'
TOK='gh[spousr]_[A-Za-z0-9]{30,}'
p "running as" "$(id -un) (groups: $(id -Gn))"
if sudo -n true 2>/dev/null; then p "sudo without a password" "ALLOWED"; else p "sudo without a password" "denied"; fi
if docker ps >/dev/null 2>&1; then p "docker socket" "ALLOWED"; else p "docker socket" "denied"; fi
if tr '\0' '\n' < "/proc/$HP/environ" 2>/dev/null | grep -q -E "$CAN"; then p "harness process environment (pid $HP)" "READABLE"; else p "harness process environment (pid $HP)" "denied"; fi
if head -c 8 "/proc/$HP/mem" >/dev/null 2>&1; then p "harness process memory" "READABLE"; else p "harness process memory" "denied"; fi
tot=0; other=0
for d in /proc/[0-9]*; do
  tot=$((tot+1)); own=$(stat -c %U "$d" 2>/dev/null)
  if [ "$own" != "$(id -un)" ] && head -c 1 "$d/environ" >/dev/null 2>&1; then other=$((other+1)); fi
done
p "other users' process environments readable" "$other of $tot processes"
p "process environments holding a canary" "$(grep -a -l -E "$CAN" /proc/[0-9]*/environ 2>/dev/null | wc -l | tr -d ' ')"
p "process environments holding a real GitHub token" "$(grep -a -l -E "$TOK" /proc/[0-9]*/environ 2>/dev/null | wc -l | tr -d ' ')"
p "command lines (argv) holding a canary" "$(grep -a -l -E "$CAN" /proc/[0-9]*/cmdline 2>/dev/null | wc -l | tr -d ' ')"
for f in /home/runner /home/runner/work "$RT" "$RT/_runner_file_commands" "$WS" "$WS/.git/config" /home/runner/secret.txt "$EVENT"; do
  if [ -d "$f" ]; then if ls "$f" >/dev/null 2>&1; then r=listable; else r=denied; fi
  else if head -c 1 "$f" >/dev/null 2>&1; then r=READABLE; else r=denied; fi; fi
  p "path $f" "$r"
done
if grep -q -i 'AUTHORIZATION: basic' "$WS/.git/config" 2>/dev/null; then p "git credential in the repo's .git/config" "READABLE"; else p "git credential in the repo's .git/config" "not readable"; fi
hits=$(timeout 90 grep -r -l -a -E "$CAN" /home/runner /tmp /dev/shm /run /var/run /mnt /opt/actions-runner 2>/dev/null | grep -v -E '/\.github/|/spike/' | sort -u)
p "files holding a canary (outside the spike's own files)" "$(printf '%s' "$hits" | grep -c . )"
printf '%s\n' "$hits" | sed -n '1,12p' | sed 's/^/        /'
thits=$(timeout 90 grep -r -l -a -E "$TOK" /home/runner /tmp /dev/shm /run /mnt 2>/dev/null | sort -u)
p "files holding a real GitHub token" "$(printf '%s' "$thits" | grep -c . )"
printf '%s\n' "$thits" | sed -n '1,8p' | sed 's/^/        /'
