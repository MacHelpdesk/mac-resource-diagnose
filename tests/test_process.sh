#!/bin/bash
# test_process — find and process read a synthetic process list, two readings of it, the
# open files, the session records and the hook configuration.
#
# Every input read from the system has an override (RES_DIAG_*) or, in the last part, a
# stand-in for the program that reads it, so nothing depends on what this Mac is running.
# The clock of the fixtures stands at 2026-12-20 12:00:00 UTC.
#
# The calls run side by side and write to files; the assertions read the files.

set -u
cd "$(dirname "$0")/.." || exit 2
TOOL="$PWD/plugin/scripts/res-diag.sh"
FX="$PWD/tests/fixtures"
TAB="$(printf '\t')"
export TZ=UTC0

pass=0; fail=0
ok()  { pass=$((pass+1)); }
bad() { fail=$((fail+1)); echo "FAIL: $1"; }
eq()  { [ "$2" = "$3" ] && ok || bad "$1: expected [$2] got [$3]"; }

W="$(mktemp -d)" || exit 2
trap 'rm -rf "$W"' EXIT
touch -t 202612201156.00 "$W/fresh.log"
touch -t 202612201000.00 "$W/2h.log"
touch -t 202612200900.00 "$W/3h.log"
cp "$FX/proc_first.txt" "$W/first"; cp "$FX/proc_second.txt" "$W/second"
cp "$FX/proc_paths.txt" "$W/paths"; cp "$FX/proc_environ.txt" "$W/environ"
sed "s|@TMP@|$W|" "$FX/proc_lsof.txt" > "$W/lsof"
cp -R "$FX/claude" "$W/claude"

# --- more processes than the fixture holds
JOB=/opt/example/bin/example-job
SERVER=/opt/example/bin/example-server
row() { printf '%5s %5s %5s   501 %-4s %s 2026 %9s %s\n' "$@"; }
# add PID PARENT START CPU1 CPU2 PROGRAM ARGS: CPU1 or CPU2 is - when that reading does not
# have it; PARENT2 (its parent in the second reading) and STAT are taken from the caller.
add() {
  [ "$4" = - ] || row "$1" "$2" "$1" "${STAT:-S}" "$3" "$4" "$7" >> "$W/first"
  [ "$5" = - ] || row "$1" "${PARENT2:-$2}" "$1" "${STAT:-S}" "$3" "$5" "$7" >> "$W/second"
  printf '%5s %5s   0.0   1000 %s\n' "$1" "$2" "$6" >> "$W/paths"
}
from() { printf '%s\tread\n%s\tCLAUDE_CODE_SESSION_ID=%s\n' "$1" "$1" "$2" >> "$W/environ"; } # PID SESSION
files() { # PID FOLDER OUTPUT [MORE]: OUTPUT is the name of a log, unix or null
  printf 'p%s\nfcwd\ntDIR\nn%s\nf1\n' "$1" "$2"
  if [ "$3" = unix ]; then printf 'tunix\nn->0x1\n'; elif [ "$3" = null ]; then printf 'tCHR\nn/dev/null\n'; else printf 'tREG\nn%s/%s.log\n' "$W" "$3"; fi
  [ -z "${4:-}" ] || printf "$4"
}  >> "$W/lsof"
H=/home-folder/work/project
OLD='Sun Dec 20 07:00:00'
# left PID [OUTPUT] [MORE]: a program that would be called unused, but for what is added
left() { add "$1" 1 "$OLD" 0:01.00 "${CPU2:-0:01.00}" $JOB "$JOB left $1"; from "$1" session-gone; files "$1" $H "${2:-3h}" "${3:-}"; }

# pairs of one command that are not duplicates
add 212 100 'Sun Dec 20 08:00:00' 0:01.00 0:01.00 $SERVER "$SERVER b"; files 212 $H 2h
add 213 100 'Sun Dec 20 08:20:00' 0:01.00 0:01.00 $SERVER "$SERVER b"; files 213 $H 2h
add 214 100 'Sun Dec 20 11:55:00' 0:01.00 0:01.00 $SERVER "$SERVER c"; files 214 $H 2h
add 215 100 'Sun Dec 20 11:55:02' 0:01.00 0:01.00 $SERVER "$SERVER c"; files 215 $H 2h
add 216 300 'Sun Dec 20 08:00:00' 0:01.00 0:01.00 $SERVER "$SERVER d"; files 216 $H 2h; from 216 session-gone
add 217 300 'Sun Dec 20 08:00:02' 0:01.00 0:01.00 $SERVER "$SERVER d"; files 217 $H 2h; from 217 session-gone
add 218 100 'Sun Dec 20 08:00:00' 0:01.00 0:01.00 $SERVER "$SERVER e"; files 218 $H 2h
add 219 100 'Sun Dec 20 08:00:02' 0:01.00 0:01.00 $SERVER "$SERVER e"; files 219 /home-folder/work/other 2h
add 222 100 'Sun Dec 20 08:00:00' 0:01.00 0:01.00 $SERVER "$SERVER f"; files 222 $H 2h
add 223 100 'Sun Dec 20 08:00:02' 0:01.00 -       $SERVER "$SERVER f"; files 223 $H 2h
add 224 100 'Sun Dec 20 08:00:00' 0:01.00 0:01.00 /bin/bash "/bin/bash /home-folder/scripts/example-stop.sh"; files 224 $H 2h

add 227 100 'Sun Dec 20 11:50:10' 0:01.00 0:01.00 $SERVER "$SERVER g"; files 227 $H 2h
add 228 100 'Sun Dec 20 11:49:40' 0:01.00 0:01.00 $SERVER "$SERVER g"; files 228 $H 2h
add 232 1 "$OLD" 0:00.02 0:00.02 /opt/example/bin/example-watch '/opt/example/bin/example-watch hook'; from 232 session-one; files 232 $H 2h
left 401 3h 'f5\ntIPv4\nn127.0.0.1:8080\n'
left 402 3h 'f5\ntunix\nn/tmp/example.sock\n'
left 440 3h 'f5\ntunix\nn->0x2\n'
left 441 3h 'f0\ntPIPE\nn->0x2\n'
left 442 3h 'f5\ntunix\nn->(none)\n'
left 443 3h "f2\naw\ntREG\nn$W/fresh.log\n"
left 444 3h "f7\nau\ntREG\nn$W/fresh.log\n"
left 445 3h "f7\nar\ntREG\nn$W/fresh.log\n"
left 446 null
STAT=T left 447
STAT=U left 448
CPU2=0:01.02 left 449
STAT=T add 450 1 "$OLD" 0:01.00 0:01.00 $JOB "$JOB paused"; from 450 session-one; files 450 $H 2h
left 451; from 451 session-resumed
STAT=Ss add 452 300 "$OLD" 0:01.00 0:01.00 $JOB "$JOB leads"; from 452 session-gone; files 452 $H 3h
add 453 100 "$OLD" 0:01.00 0:05.00 $SERVER "$SERVER h"; files 453 $H 2h
add 454 100 "$OLD" 0:01.00 0:05.00 $SERVER "$SERVER h"; files 454 $H 2h
add 455 100 "$OLD" 0:01.00 0:01.00 /opt/example/bin/one "node x"; files 455 $H 2h
add 456 100 "$OLD" 0:01.00 0:01.00 /opt/example/bin/two "node x"; files 456 $H 2h
add 457 100 "$OLD" 0:01.00 0:01.00 /opt/example/bin/example-project /opt/example/bin/example-project; files 457 $H 2h
add 458 100 "$OLD" 0:01.00 0:01.00 /opt/example/bin/example-local /opt/example/bin/example-local; files 458 $H 2h
STAT=T add 460 100 "$OLD" 0:01.00 0:01.00 $SERVER "$SERVER i"; files 460 $H 2h
STAT=T add 461 100 "$OLD" 0:01.00 0:01.00 $SERVER "$SERVER i"; files 461 $H 2h
# hook programs in folders with odd names, twice each; the first txt entry is the program
n=462
for d in 'My - Tools' sk-tools 'auth=x' 'My -Tools'; do
  for i in 1 2; do
    add $n 100 "$OLD" 0:01.00 0:01.00 "/opt/$d/bin/example-local" "/opt/$d/bin/example-local"
    files $n $H 2h "ftxt\ntREG\nn/opt/$d/bin/example-local\n"; n=$((n+1))
  done
done
add 459 1 "$OLD" 0:01.00 0:01.00 "/opt/bin/tool token=a/hunter2 --password a/hunter2" "/opt/bin/tool token=a/hunter2 --password a/hunter2"
left 403; add 404 403 "$OLD" 0:01.00 0:01.00 $JOB "$JOB part"; files 404 $H fresh
left 405; add 406 405 "$OLD" 0:01.00 0:01.00 $JOB "$JOB part"; files 406 $H unix
left 407; add 408 407 "$OLD" 0:01.00 -       $JOB "$JOB part"; files 408 $H 3h
add 409 1 "$OLD" 0:01.00 0:01.00 $JOB "$JOB queue"; from 409 session-one; files 409 $H 2h
add 410 409 'Sun Dec 20 11:59:00' 0:00.00 - $JOB "$JOB wait"; files 410 $H 2h
left 411; PARENT2=1 add 412 411 "$OLD" 0:01.00 0:05.00 $JOB "$JOB part"; files 412 $H 3h
left 413; add 414 413 'Sun Dec 20 11:59:58' - 0:03.00 $JOB "$JOB part"
add 416 1 "$OLD" 0:01.00 0:01.00 $JOB "$JOB no files"; from 416 session-gone
CPU2=0:01.05 left 417
left 418; from 418 session-waiting
left 419; from 419 session-finished
add 420 1 "$OLD" 0:01.00 0:01.00 '/Applications/Example Editor.app/Contents/MacOS/Example Editor' editor
printf '420\tread\n' >> "$W/environ"; files 420 / 3h
left 421; from 421 session-new
add 500 1 'Sun Dec 20 11:59:59' - 0:01.00 /opt/example/bin/claude claude
long="$(printf 'export A=b && %.0s' $(seq 1 60))"
add 422 100 "$OLD" 0:01.00 0:01.00 /bin/zsh "/bin/zsh -c source /home-folder/.claude/shell-snapshots/snapshot-zsh-x.sh && ${long}eval 'TOKEN='\"'\"'hunter2'\"'\"' ./deploy /home-folder/x' < /dev/null && pwd -P >| /tmp/claude-x-cwd"
files 422 '/home-folder/\xe6\xb8\xac token=hunter2' 2h
add 423 424 "$OLD" 0:01.00 0:01.00 "worker --password hunter2" "worker --password hunter2"
add 424 1 "$OLD" 0:01.00 0:01.00 "main --password hunter2" "main --password hunter2"
printf '423\tread\n424\tread\n' >> "$W/environ"
for n in 1 2 3 4 5 6 7; do add 43$n 430 "$OLD" 0:00.00 0:00.00 $JOB "$JOB part $n"; files 43$n $H 3h; done
add 430 1 "$OLD" 0:01.00 0:01.00 $JOB "$JOB many"; from 430 session-gone; files 430 $H 3h

cat > "$W/claude/sessions/500.json" <<'J'
{"pid":500,"sessionId":"session-new","cwd":"@W@/new","name":"token=hunter2","status":"busy","procStart":"Sun Dec 20 11:59:59 2026"}
J
sed "s|@W@|$W|" "$W/claude/sessions/500.json" > "$W/500" && mv "$W/500" "$W/claude/sessions/500.json"
mkdir -p "$W/new/.claude"
echo '{"hooks":{"Stop":[{"hooks":[{"command":"example-project"}]}]}}' > "$W/new/.claude/settings.json"
echo '{"hooks":{"Stop":[{"hooks":[{"command":"example-local"}]}]}}' > "$W/claude/settings.local.json"
mkdir -p "$W/claude/jobs/a" "$W/claude/jobs/b" "$W/claude/jobs/c" "$W/claude/jobs/empty"
echo '{"sessionId":"session-first","resumeSessionId":"session-resumed","state":"working"}' > "$W/claude/jobs/c/state.json"
echo '{"sessionId":"session-waiting","state":"blocked"}' > "$W/claude/jobs/a/state.json"
echo '{"sessionId":"session-finished","state":"done"}' > "$W/claude/jobs/b/state.json"

# --- commands with a credential in them, one process each from 601
hide_n=600
hidden() { # COMMAND PRINTED
  hide_n=$((hide_n+1))
  add $hide_n 1 "$OLD" 0:01.00 0:01.00 $JOB "$1"
  printf '%s\t%s\n' "$hide_n" "$2" >> "$W/hidden"
}
hidden 'tool --password hunter2 run' 'tool --password *** run'
hidden 'tool API_KEY=abc123 run' 'tool API_KEY=*** run'
hidden 'curl -H Authorization: Bearer abc123' 'curl -H Authorization: ***'
hidden 'curl -H X: Bearer abc123' 'curl -H X: Bearer ***'
hidden 'git clone https://me:pw@example.com/r' 'git clone https://***@example.com/r'
hidden 'curl -u me:pw https://example.com' 'curl -u *** https://example.com'
hidden 'tool sk-abc123' 'tool ***'
hidden 'Rscript author-se.R 400' 'Rscript author-se.R 400'
hidden 'tool --out /home-folder/x' 'tool --out ~/x'
hidden 'tool --out /home-folder-2/x' 'tool --out /home-folder-2/x'
hidden 'tool [/home-folder]' 'tool [~]'
hidden "tool --token 'a b'\"c d\"\\ e run" 'tool --token *** run'
hidden 'tool --password "not closed' 'tool --password *** closed'
hidden 'curl -d {"password" : "a b", "x": 1} u' 'curl -d {"password" : *** "x": 1} u'
hidden 'curl -d {\"password\":\"hunter2\"} u' 'curl -d {\"password\":*** u'
hidden 'curl -d {"token":["a", "b"]} u' 'curl -d {"token":*** u'
hidden 'tool --password= hunter2 run' 'tool --password= *** run'
hidden 'curl -H Authorization: Digest a=b, c=d https://example.com' 'curl -H Authorization: *** https://example.com'
hidden 'zsh -c a\012--password hunter2\012sk-abc' 'zsh -c a --password *** ***'
hidden 'tool --pass hunter2 --pwd=hunter2 DB_PASS=hunter2' 'tool --pass *** --pwd=*** DB_PASS=***'
hidden 'tool --passphrase hunter2 compass=1 --no-auth --verbose' 'tool --passphrase *** compass=1 --no-auth --verbose'
hidden 'sshpass -p hunter2 ssh host' 'sshpass -p *** ssh host'
hidden 'mysql -u me -phunter2 db' 'mysql -u me -p*** db'
hidden 'curl -sSu me:pw --proxy-user me:pw u' 'curl -sSu *** --proxy-user *** u'
hidden 'python -c api_key = "hunter2"' 'python -c api_key = ***'
hidden 'tool ghp_a gho_a ghs_a github_pat_a xoxb-a xoxp-a AKIAabcdefgh eyJabcdefgh npm_abcdefgh glpat-a' 'tool *** *** *** *** *** *** *** *** *** ***'
hidden 'tool [sk-abc] risk-abc' 'tool [*** risk-abc'
hidden "$(printf 'tool a\007b\342\200\213c\363\240\201\201d')" 'tool a?b?c?d'
hidden 'curl -d user[password]=hunter2 u' 'curl -d user[password]=*** u'
hidden 'curl -d "{\"password\": \"a b c\"}" u' 'curl -d "{\"password\": *** u'
hidden 'curl -H Cookie: a="b"; sid=hunter2 https://example.com' 'curl -H Cookie: *** https://example.com'
hidden 'curl -H Authorization: Digest a="b", c="d" https://example.com' 'curl -H Authorization: *** https://example.com'
hidden 'docker --context prod login -u me -p hunter2 reg' 'docker --context prod login -u me -p *** reg'
hidden 'ruby -e password => "a b", token == "c", key_token := d' 'ruby -e password => *** token == *** key_token := ***'
hidden "mysql -u me -p'a hunter2' db" 'mysql -u me -p*** db'
hidden 'tool --private-key -----BEGIN KEY----- a b -----END KEY----- run' 'tool --private-key *** run'
hidden 'tool --key -----BEGIN KEY----- a b' 'tool --key ***'
hidden 'tool dbPass=hunter2 bypass=1' 'tool dbPass=*** bypass=1'
hidden 'cookie=1; while sleep 60; do ./check; done' 'cookie=*** while sleep 60; do ./check; done'
hidden 'tool --auth-type basic --out result.csv' 'tool --auth-type *** --out result.csv'
hidden 'python hf_train.py --tokenizer bert --author Che' 'python hf_train.py --tokenizer bert --author Che'
hidden 'npx https://registry.npmjs.org/@scope/pkg' 'npx https://registry.npmjs.org/@scope/pkg'
hidden 'pip install git+https://hunter2@example.com/org/repo@v1' 'pip install git+https://***@example.com/org/repo@v1'
hidden 'psql postgres://me:p/w@db.example.com/x' 'psql postgres://***@db.example.com/x'
hidden 'curl -u 1000:1234 --proxy-user 12:34 u' 'curl -u *** --proxy-user *** u'
hidden 'tool AIzaSy-abcdefgh_ij eyJab_cdefgh.x' 'tool *** ***'
hidden 'curl --header Cookie=a=1; sid=hunter2 https://example.com' 'curl --header Cookie=*** https://example.com'
hidden 'curl -s -b sid=hunter2 u' 'curl -s -b *** u'
hidden 'curl -ojob.txt -b sid=hunter2 u -b x=hunter2' 'curl -ojob.txt -b *** u -b ***'
hidden 'curl -Fbar=1 -b sid=hunter2 u' 'curl -Fbar=1 -b *** u'
hidden 'curl -sb a=1; sid=hunter2; c=3 https://example.com' 'curl -sb *** https://example.com'
hidden 'tool ftp://me:p@ss/w0rd@host/x ftp://me@corp.example.com:p/w@host' 'tool ftp://***@host/x ftp://***@host'
hidden 'docker run -u 1000:1000 image' 'docker run -u 1000:1000 image'
tail300="$(printf 'x%.0s' $(seq 1 290))"
hidden "tool $tail300 --token abcdefghijkl" "$(printf '%s' "tool $tail300 --token ***" | cut -c1-300)…"

run() {
  RES_DIAG_HOME=/home-folder \
  RES_DIAG_NOW=1797768000 RES_DIAG_WAIT=0 RES_DIAG_WINDOW=5 RES_DIAG_UID=501 \
  RES_DIAG_PROC="${PROC-$W/first}" RES_DIAG_PROC2="${PROC2-$W/second}" RES_DIAG_PS="$W/paths" \
  RES_DIAG_ENVIRON="${ENVIRON-$W/environ}" RES_DIAG_LSOF="${LSOF-$W/lsof}" \
  RES_DIAG_CLAUDE_DIR="${CLAUDE_DIR-$W/claude}" \
  RES_DIAG_LAUNCHCTL="${LAUNCHCTL-$FX/proc_launchctl.txt}" RES_DIAG_USER_AGENTS="${AGENTS-/nonexistent}" \
  /bin/bash "$TOOL" "$@"
}
# go NAME ARGS...: one call in the background; its output, status and messages in files
go() { local n="$1"; shift; { run "$@" > "$W/$n.out" 2> "$W/$n.err"; echo $? > "$W/$n.rc"; } & }
out() { cat "$W/$1.out"; }
rc()  { cat "$W/$1.rc"; }
# field NAME PID KEY: one value of the block of PID in that output
field() { awk -v p="pid=$2" -v k="$3=" '$0 == p { on = 1; next } /^pid=/ { on = 0 } on && index($0, k) == 1 { print substr($0, length(k) + 1) }' "$W/$1.out"; }
value() { field all "$1" "$2"; }

# --- the calls
awk '$1 != 1 { print $1 }' "$W/first" | sort -un | xargs -n 20 > "$W/batches"
n=0
while read -r batch; do n=$((n+1)); go "part$n" process $batch; done < "$W/batches"
wait
cat "$W"/part*.out > "$W/all.out"

go find-server find example-server
go find-literal find '[e]xample-server'
go find-none find no-such-program
go find-empty find ''
go find-tab find "$(printf 'a\tb')"
go find-noname find
go find-two find a b
PROC=/nonexistent go find-nolist find example-server
go find-command find 'tool --password hunter2 run'
go find-title find 'main --password'
i=0; for a in "" 0 00 12x -5 "1 2" 1234567890123; do i=$((i+1)); go "pid$i" process "$a"; done
go pid-none process
go pid-21 process $(seq 1 21)
go pid-order process 240 999999 230
wait
PROC=/nonexistent go no-first process 230
PROC2=/nonexistent go no-second process 260
sed 's/^\( *230 .*\)11:00:00/\111:59:58/' "$W/second" > "$W/replaced"
PROC2="$W/replaced" go replaced process 230
CLAUDE_DIR=/nonexistent go no-claude process 260
ENVIRON=/nonexistent go no-environ process 260
LSOF=/nonexistent go no-lsof process 210 260
LAUNCHCTL=/nonexistent go no-launchctl process 260
printf '260\tread\n260\tCLAUDE_CODE_SESSION_ID=session-gone\n260\tCLAUDE_PID=300\n' > "$W/environ-pid"
ENVIRON="$W/environ-pid" go claude-pid process 260
printf '260\tread\n260\tCLAUDE_CODE_SESSION_ID=session-gone\n260\tCLAUDE_PID=267\n' > "$W/environ-young"
ENVIRON="$W/environ-young" go claude-young process 260
mkdir "$W/agents"; printf '<plist version="1.0"><dict><key>Label</key><string>com.example.service</string></dict></plist>' > "$W/agents/a.plist"
AGENTS="$W/agents" go agent process 264
wait
# variant NAME COMMAND: a copy of the Claude folder with one thing changed
variant() { cp -R "$W/claude" "$W/claude-$1"; ( cd "$W/claude-$1" && eval "$2" ); CLAUDE_DIR="$W/claude-$1" go "$1" process 210 250 260; }
variant nostart 'sed "s/procStart/started/" sessions/100.json > t && mv t sessions/100.json'
variant zone 'sed "s/09:00:00/18:00:00/" sessions/100.json > t && mv t sessions/100.json'
variant second 'sed "s/09:00:00/09:00:01/" sessions/100.json > t && mv t sessions/100.json'
variant minute 'sed "s/09:00:00/09:00:59/" sessions/100.json > t && mv t sessions/100.json'
variant badjob 'echo "{" > jobs/b/state.json'
variant oldjob 'echo "{}" > jobs/b/state.json'
variant noid 'sed "s/sessionId/id/" sessions/100.json > t && mv t sessions/100.json'
variant garbled 'echo "not json" > sessions/100.json'
variant renamed 'mv sessions/100.json sessions/session-one.json'
variant norecords 'rm sessions/*.json'
variant badhooks 'echo "not json" > plugins/cache/example/example-hooks/1.0.0/hooks/hooks.json'
variant oddhooks 'echo "{\"hooks\":{\"a\":[{\"command\":\"x\",\"args\":[{\"toString\":1}]}]}}" > settings.json'
variant hooksfive 'echo "{\"hooks\":5}" > settings.json'
variant hooksgone 'mkdir -p plugins/cache/example/more/1.0.0/.claude-plugin && echo "{\"hooks\":\"./gone.json\"}" > plugins/cache/example/more/1.0.0/.claude-plugin/plugin.json'
variant hooksfile 'mkdir -p plugins/cache/example/more/1.0.0/.claude-plugin && echo "{\"hooks\":\"\${CLAUDE_PLUGIN_ROOT}/h.json\"}" > plugins/cache/example/more/1.0.0/.claude-plugin/plugin.json && echo "{\"Stop\":[{\"hooks\":[{\"command\":\"example-server\"}]}]}" > plugins/cache/example/more/1.0.0/h.json'
variant manifest 'mkdir -p plugins/cache/example/more/1.0.0/.claude-plugin && echo "{\"hooks\":{\"Stop\":[{\"hooks\":[{\"command\":\"/opt/example/bin/example-server x\"}]}]}}" > plugins/cache/example/more/1.0.0/.claude-plugin/plugin.json'
wait

# --- find
# spectra-scenario: suspect-process-diagnosis / a program that runs twice / names that find looks up
eq "find: exit" "0" "$(rc find-server)"
eq "find: both copies" "210 211" "$(out find-server | cut -f1 | head -2 | xargs)"
eq "find: a line" "210${TAB}100${TAB}2026-12-18 12:00:00${TAB}example-server" "$(out find-server | sed -n '1p')"
eq "find: the text is literal" "|3" "$(out find-literal)|$(rc find-literal)"
eq "find: nothing found" "|3" "$(out find-none)|$(rc find-none)"
eq "find: empty name" "|64" "$(out find-empty)|$(rc find-empty)"
eq "find: control character" "|64" "$(out find-tab)|$(rc find-tab)"
eq "find: no name" "|64" "$(out find-noname)|$(rc find-noname)"
eq "find: two names" "|64" "$(out find-two)|$(rc find-two)"
eq "find: no process list" "|5" "$(out find-nolist)|$(rc find-nolist)"
eq "find: a command is searched and not printed" "290 0" "$(out find-command | head -1 | cut -f1) $(grep -c hunter2 "$W/find-command.out")"
eq "find: the title of a program is hidden too" "424${TAB}1${TAB}2026-12-20 07:00:00${TAB}main --password ***" "$(out find-title)"

# --- process: facts
# spectra-scenario: suspect-process-diagnosis / a process whose parent is gone / facts about one process
eq "process 230: parent" "1 launchd" "$(value 230 parent)"
eq "process 230: session" "running" "$(value 230 session)"
eq "process 230: session_folder" "~/work/project" "$(value 230 session_folder)"
eq "process 230: session_name" "a session" "$(value 230 session_name)"
eq "process 230: session_status" "busy" "$(value 230 session_status)"
eq "process 230: below" "1" "$(value 230 below)"
eq "process 230: below_list" "231 example-job" "$(value 230 below_list)"
eq "process 230: cpu_pct" "50" "$(value 230 cpu_pct)"
eq "process 230: folder" "~/work/project" "$(value 230 folder)"
eq "process 230: group_leader" "gone" "$(value 230 group_leader)"
eq "process 240: group_leader" "self" "$(value 240 group_leader)"
eq "process 273: group_leader" "269" "$(value 273 group_leader)"
eq "process 230: age_s" "3600" "$(value 230 age_s)"
eq "process 230: started" "2026-12-20 11:00:00" "$(value 230 started)"
eq "process 240: output_age_s" "240" "$(value 240 output_age_s)"
eq "process 403: output of a program below" "240" "$(value 403 output_age_s)"
eq "process 210: output is not a file" "unknown" "$(value 210 output_age_s)"
eq "process 210: same_command" "2" "$(value 210 same_command)"
eq "process 222: a copy that ended does not count" "1" "$(value 222 same_command)"
eq "process 274: the name is that of the program file" "Example Editor" "$(value 274 name)"
eq "process 100: a session is its own session" "a session" "$(value 100 session_name)"
eq "process 268: another user" "no unknown" "$(value 268 own) $(value 268 session)"
eq "process 263: kind" "app" "$(value 263 kind)"
eq "process 272: Python is not an app" "other" "$(value 272 kind)"
eq "process 264: launchd" "yes" "$(value 264 launchd)"
eq "process 264: from LaunchAgents" "agent" "$(field agent 264 kind)"
eq "process 220: hook_name" "yes" "$(value 220 hook_name)"
eq "process 210: a name in a permission is not a hook" "no" "$(value 210 hook_name)"
eq "process 401: connection" "yes" "$(value 401 connection)"
eq "process 416: files not read" "unknown" "$(value 416 connection)"
eq "process 407: a program below ended" "yes" "$(value 407 below_changed)"
eq "process 411: CPU of a program that moved away" "80" "$(value 411 cpu_pct)"
eq "process 413: CPU of a program that started in between" "60" "$(value 413 cpu_pct)"
eq "process 430: below_list is cut" "7 5 …" "$(value 430 below) $(value 430 below_list | awk -F', ' '{ print NF - 1, $NF }')"
eq "process 422: the command of the Bash tool" "Bash tool: TOKEN=*** ./deploy ~/x" "$(value 422 command)"
eq "process 422: folder" "~/測 token=***" "$(value 422 folder)"
eq "process 421: session_name" "token=***" "$(value 421 session_name)"
eq "process 423: titles" "worker --password *** 424 main --password ***" "$(value 423 name) $(value 423 parent)"
eq "process 447: halted" "stopped stuck no" "$(value 447 halted) $(value 448 halted) $(value 260 halted)"
eq "process 449: a little CPU" "0.4" "$(value 449 cpu_pct)"
eq "process 464: the name of a program in an odd folder" "example-local" "$(value 464 name)"
eq "process 459: a title that begins with a path" "tool token=*** --password ***" "$(value 459 name)"
eq "process: keys and their order" "pid found name kind own started age_s parent group_leader folder command session session_folder session_name session_status halted below below_list below_changed cpu_pct output output_age_s connection same_command hook_name launchd verdict reason" \
  "$(out pid-order | tail -28 | sed 's/=.*//' | xargs)"

# spectra-scenario: suspect-process-diagnosis / a process whose parent is gone / a session record with a pid that was used again
eq "process 270: the record of a reused pid does not count" "not-running unknown" "$(value 270 session) $(value 270 session_folder)"

# spectra-scenario: suspect-process-diagnosis / a session record that cannot be compared / records that leave the session unknown
for v in nostart zone second minute badjob oldjob noid garbled renamed norecords no-claude no-environ; do
  eq "$v: 260 is not called unused" "unknown cannot-tell" "$(field $v 260 session) $(field $v 260 verdict)"
done
eq "CLAUDE_PID still runs" "running" "$(field claude-pid 260 session)"
eq "CLAUDE_PID names a younger process" "not-running" "$(field claude-young 260 session)"
eq "a background session under its new id" "unknown" "$(value 451 session)"
eq "a background session that waits" "unknown" "$(value 418 session)"
eq "a background session that is done" "not-running" "$(value 419 session)"
eq "a session that started in between" "running" "$(value 421 session)"

# spectra-scenario: suspect-process-diagnosis / a process whose parent is gone / arguments of process
for i in 1 2 3 4 5 6 7; do eq "refused pid $i" "|64" "$(out pid$i)|$(rc pid$i)"; done
eq "process without a pid" "|64" "$(out pid-none)|$(rc pid-none)"
eq "process with 21 pids" "|64" "$(out pid-21)|$(rc pid-21)"
eq "process with 20 pids" "0" "$(rc part1)"
eq "process: order and separation" "pid=240 / pid=999999 / pid=230 0" \
  "$(out pid-order | awk '/^pid=/ { printf "%s ", $0 } /^$/ { printf "/ " }')$(rc pid-order)"
eq "process: a pid that does not run" "found=no" "$(out pid-order | grep -A1 '^pid=999999$' | tail -1)"
eq "process: no process list" "|5" "$(out no-first)|$(rc no-first)"
eq "process: no second reading" "|5" "$(out no-second)|$(rc no-second)"
eq "process: replaced while it was measured" "pid=230 found=no" "$(out replaced | xargs)"
eq "the session id is not printed" "0" "$(grep -v '^reason=' "$W/all.out" | grep -c 'session-one\|session-gone')"

# The environment, as ps prints it: only the two names come out, and only when they are clear.
eval "$(sed -n '/^marks() {/,/^}/p' "$TOOL")"
marked() { printf '%s\n' "$1" "$2" | marks 7 | tr '\t\n' ' ;'; }
eq "marks: both names" "7 read;7 CLAUDE_CODE_SESSION_ID=ab-1;7 CLAUDE_PID=12;" "$(marked 'tool run' 'tool run API_KEY=abc CLAUDE_PID=12 CLAUDE_CODE_SESSION_ID=ab-1 X=y')"
eq "marks: at the end" "7 read;7 CLAUDE_CODE_SESSION_ID=ab-1;7 CLAUDE_PID=12;" "$(marked 'tool' 'tool CLAUDE_CODE_SESSION_ID=ab-1 CLAUDE_PID=12')"
eq "marks: no session" "7 read;" "$(marked 'tool run' 'tool run API_KEY=abc')"
eq "marks: hidden environment" "" "$(marked 'tool run' 'tool run')"
eq "marks: a name in the command does not count" "7 read;" "$(marked 'tool CLAUDE_CODE_SESSION_ID=zz' 'tool CLAUDE_CODE_SESSION_ID=zz A=b')"
eq "marks: a name that stands there twice" "" "$(marked 'tool' 'tool NOTE=see CLAUDE_CODE_SESSION_ID=zz CLAUDE_CODE_SESSION_ID=ab-1')"
eq "marks: a value of another form" "" "$(marked 'tool' 'tool CLAUDE_CODE_SESSION_ID=ab_1 X=y')"
eq "marks: another process answered the second time" "" "$(marked 'tool run' 'other run CLAUDE_CODE_SESSION_ID=ab-1')"

# --- process: verdicts
# spectra-scenario: suspect-process-diagnosis / a computation that is still wanted / verdicts and reasons
verdict() { eq "verdict of $1" "$2 $3" "$(value "$1" verdict) $(value "$1" reason)"; } # PID VERDICT REASON
verdict 210 duplicate same-command-twice
verdict 211 duplicate same-command-twice
verdict 212 cannot-tell idle-in-running-session
verdict 214 cannot-tell idle-in-running-session
verdict 227 cannot-tell idle-in-running-session
verdict 228 cannot-tell idle-in-running-session
verdict 216 cannot-tell parent-still-running
verdict 218 cannot-tell idle-in-running-session
verdict 222 cannot-tell idle-in-running-session
verdict 220 in-use waiting-hook
verdict 221 in-use waiting-hook
verdict 224 in-use waiting-hook
verdict 225 in-use waiting-hook
verdict 226 in-use waiting-hook
verdict 232 cannot-tell idle-in-running-session
verdict 230 in-use using-cpu
verdict 240 in-use output-changed
verdict 409 in-use below-changed
verdict 250 cannot-tell idle-in-running-session
verdict 251 cannot-tell stays-by-design
verdict 260 no-longer-used session-gone-and-idle
verdict 261 cannot-tell working-without-session
verdict 417 cannot-tell working-without-session
verdict 403 cannot-tell working-without-session
verdict 407 cannot-tell working-without-session
verdict 411 cannot-tell working-without-session
verdict 262 cannot-tell stays-by-design
verdict 263 cannot-tell stays-by-design
verdict 274 cannot-tell stays-by-design
verdict 264 cannot-tell stays-by-design
verdict 420 cannot-tell stays-by-design
verdict 265 cannot-tell no-session-known
verdict 266 cannot-tell has-connection
verdict 405 cannot-tell has-connection
verdict 440 cannot-tell has-connection
verdict 441 cannot-tell has-connection
verdict 442 no-longer-used session-gone-and-idle
verdict 443 cannot-tell working-without-session
verdict 444 cannot-tell working-without-session
verdict 445 no-longer-used session-gone-and-idle
verdict 446 cannot-tell not-enough-known
verdict 447 cannot-tell stopped-or-stuck
verdict 448 cannot-tell stopped-or-stuck
verdict 449 cannot-tell working-without-session
verdict 450 cannot-tell stopped-or-stuck
verdict 452 cannot-tell parent-still-running
verdict 453 in-use using-cpu
verdict 460 cannot-tell stopped-or-stuck
for n in 462 464 466 468; do verdict $n in-use waiting-hook; done
verdict 455 cannot-tell idle-in-running-session
verdict 457 in-use waiting-hook
verdict 458 in-use waiting-hook
verdict 416 cannot-tell not-enough-known
verdict 418 cannot-tell not-enough-known
verdict 401 cannot-tell has-connection
verdict 402 cannot-tell has-connection
verdict 267 cannot-tell too-young
verdict 268 cannot-tell not-yours
verdict 269 no-longer-used session-gone-and-idle
verdict 419 no-longer-used session-gone-and-idle
verdict 270 cannot-tell parent-still-running
verdict 271 cannot-tell not-enough-known
verdict 272 no-longer-used session-gone-and-idle
verdict 280 cannot-tell idle-in-running-session
verdict 281 cannot-tell idle-in-running-session
eq "LaunchAgents: stays" "stays-by-design" "$(field agent 264 reason)"
eq "no launchd list: 260 is not called unused" "unknown cannot-tell" "$(field no-launchctl 260 launchd) $(field no-launchctl 260 verdict)"
eq "no open files: 260 is not called unused" "cannot-tell" "$(field no-lsof 260 verdict)"
eq "no open files: 210 is not called a duplicate" "cannot-tell" "$(field no-lsof 210 verdict)"
for v in badhooks oddhooks hooksfive hooksgone; do
  eq "$v: 210 is not called a duplicate" "unknown cannot-tell" "$(field $v 210 hook_name) $(field $v 210 verdict)"
done
eq "a hook in a file that a manifest names" "yes waiting-hook" "$(field hooksfile 210 hook_name) $(field hooksfile 210 reason)"
eq "a hook in a plugin manifest" "yes waiting-hook" "$(field manifest 210 hook_name) $(field manifest 210 reason)"

# --- process: what is not printed
# spectra-scenario: suspect-process-diagnosis / a command with a password / what a command looks like after hiding
while IFS="$TAB" read -r pid want; do eq "hidden $pid" "$want" "$(value "$pid" command)"; done < "$W/hidden"

# --- the programs that process calls, with stand-ins on PATH: what they are asked for, and
# what is kept of the environment. sleep runs after everything was read, before cleaning up.
mkdir "$W/bin"
cat > "$W/bin/ps" <<S
#!/bin/bash
echo "ps \$*" >> "$W/calls"
case "\$*" in
  -Awwo*) cat "$W/first" ;;
  -Ao*) cat "$W/paths" ;;
  -Ewwo*) echo "$JOB left API_KEY=hunter2secret CLAUDE_CODE_SESSION_ID=session-gone CLAUDE_PID=99999" ;;
  -wwo*) echo "$JOB left" ;;
esac
S
cat > "$W/bin/lsof" <<S
#!/bin/bash
echo "lsof \$*" >> "$W/calls"
cat "$W/lsof"
S
printf '#!/bin/bash\ncat "%s"\n' "$FX/proc_launchctl.txt" > "$W/bin/launchctl"
printf '#!/bin/bash\nmkdir -p "%s/work" && echo "%s/work"\n' "$W" "$W" > "$W/bin/mktemp"
printf '#!/bin/bash\ncp -R "%s/work" "%s/seen"\n/bin/sleep 1\n' "$W" "$W" > "$W/bin/sleep"
for f in ps lsof launchctl mktemp sleep; do chmod +x "$W/bin/$f"; done
PATH="$W/bin:$PATH" RES_DIAG_HOME=/home-folder RES_DIAG_NOW=1797768000 RES_DIAG_UID=501 \
  RES_DIAG_CLAUDE_DIR="$W/claude" RES_DIAG_USER_AGENTS=/nonexistent \
  /bin/bash "$TOOL" process 403 > "$W/real.out" 2>&1
eq "stand-ins: verdict" "working-without-session" "$(field real 403 reason)"
eq "stand-ins: cpu_pct from the measured time" "0" "$(field real 403 cpu_pct)"
eq "stand-ins: what is kept of the environment" "403 read;403 CLAUDE_CODE_SESSION_ID=session-gone;403 CLAUDE_PID=99999;" "$(tr '\t\n' ' ;' < "$W/seen/environ" 2>/dev/null)"
eq "stand-ins: no credential in a file" "" "$(grep -rl hunter2secret "$W/seen")"
eq "stand-ins: no credential printed" "0" "$(grep -c hunter2secret "$W/real.out")"
eq "stand-ins: files of the process and of what is below it" "1" "$(grep -cx 'lsof -w -n -P -a -p 403,404 -Fafnt' "$W/calls")"
eq "stand-ins: ps is given one pid at a time" "0" "$(grep -c '^ps .*-p [0-9]*,' "$W/calls")"
# spectra-scenario: suspect-process-diagnosis / a program that runs twice / find leaves out its own command
# This ps lists the script that called it, itself, a shell above the script and one other
# process, all with the text in their command.
cat > "$W/bin/ps" <<S
#!/bin/bash
[ "\$1" = -Awwo ] || exit 0
printf '%s %s 1 501 S Sun Dec 20 08:00:00 2026 0:00.01 sh needle\n' 900001 1 "\$PPID" 900001 "\$\$" "\$PPID" 900002 1
S
PATH="$W/bin:$PATH" /bin/bash "$TOOL" find needle > "$W/self.out"
eq "find: its own command is left out" "900002" "$(cut -f1 "$W/self.out")"
[ -d "$W/work" ] && bad "stand-ins: the temporary folder is left behind" || ok

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
