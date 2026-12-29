#!/bin/bash
# test_process — find and process read a synthetic process list, two readings of it, the
# open files, the session records and the hook configuration.
#
# Every input read from the system has an override (RES_DIAG_*), so these tests never
# depend on what this Mac is running. The clock of the fixtures stands at
# 2026-12-20 12:00:00 UTC.

set -u
cd "$(dirname "$0")/.." || exit 2
TOOL=plugin/scripts/res-diag.sh
FX=tests/fixtures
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
sed "s|@TMP@|$W|" "$FX/proc_lsof.txt" > "$W/lsof"

run() {
  RES_DIAG_HOME=/home-folder \
  RES_DIAG_NOW=1797768000 RES_DIAG_WAIT=0 RES_DIAG_WINDOW=5 RES_DIAG_UID=501 \
  RES_DIAG_PROC="${PROC-$FX/proc_first.txt}" \
  RES_DIAG_PROC2="${PROC2-$FX/proc_second.txt}" \
  RES_DIAG_PS="$FX/proc_paths.txt" \
  RES_DIAG_ENVIRON="${ENVIRON-$FX/proc_environ.txt}" \
  RES_DIAG_LSOF="$W/lsof" \
  RES_DIAG_CLAUDE_DIR="${CLAUDE_DIR-$FX/claude}" \
  RES_DIAG_LAUNCHCTL="$FX/proc_launchctl.txt" \
  RES_DIAG_USER_AGENTS=/nonexistent \
  /bin/bash "$TOOL" "$@"
}
# value PID KEY: one value of the block of PID
value() { run process "$1" 2>/dev/null | sed -n "s/^$2=//p"; }
status() { "$@" >/dev/null 2>&1; echo $?; }

# --- find
# spectra-scenario: suspect-process-diagnosis / a program that runs twice / names that find looks up
out="$(run find example-server)"; eq "find: exit" "0" "$?"
eq "find: both copies" "210 211 " "$(printf '%s\n' "$out" | cut -f1 | tr '\n' ' ')"
eq "find: a line" "210${TAB}100${TAB}2026-12-18 12:00:00${TAB}example-server" "$(printf '%s\n' "$out" | sed -n '1p')"
eq "find: the text is literal" "" "$(run find '[e]xample-server')"
eq "find: the text is literal, exit" "3" "$(status run find '[e]xample-server')"
eq "find: nothing found, exit" "3" "$(status run find no-such-program)"
for a in "" "$(printf 'a\tb')"; do
  eq "find: refused name, stdout" "" "$(run find "$a" 2>/dev/null)"
  eq "find: refused name, exit" "64" "$(status run find "$a")"
done
eq "find: no name" "64" "$(status run find)"
eq "find: two names, stdout" "" "$(run find a b 2>/dev/null)"
eq "find: two names" "64" "$(status run find a b)"
eq "find: no process list" "5" "$(PROC=/nonexistent status run find example-server)"
eq "find: the command is not printed" "0" "$(run find hunter2 | grep -c hunter2)"
eq "find: a command is searched" "290" "$(run find hunter2 | cut -f1)"

# spectra-scenario: suspect-process-diagnosis / a program that runs twice / find leaves out its own command
needle="needle-$$-only-here"
eq "find: its own command is left out" "" "$(/bin/bash "$TOOL" find "$needle")"
eq "find: its own command is left out, exit" "3" "$(status /bin/bash -c '/bin/bash "$0" find "$1"; exit $?' "$TOOL" "$needle")"

# --- process: facts
# spectra-scenario: suspect-process-diagnosis / a process whose parent is gone / facts about one process
eq "process 230: parent" "1 launchd" "$(value 230 parent)"
eq "process 230: session" "running" "$(value 230 session)"
eq "process 230: session_folder" "~/work/project" "$(value 230 session_folder)"
eq "process 230: session_name" "a session" "$(value 230 session_name)"
eq "process 230: session_status" "busy" "$(value 230 session_status)"
eq "process 230: below" "1" "$(value 230 below)"
eq "process 230: cpu_pct" "50" "$(value 230 cpu_pct)"
eq "process 230: folder" "~/work/project" "$(value 230 folder)"
eq "process 230: group_leader" "gone" "$(value 230 group_leader)"
eq "process 231: group_leader" "gone" "$(value 231 group_leader)"
eq "process 240: group_leader" "self" "$(value 240 group_leader)"
eq "process 273: group_leader" "269" "$(value 273 group_leader)"
eq "process 230: age_s" "3600" "$(value 230 age_s)"
eq "process 230: started" "2026-12-20 11:00:00" "$(value 230 started)"
eq "process 240: output_age_s" "240" "$(value 240 output_age_s)"
eq "process 210: output is not a file" "unknown" "$(value 210 output_age_s)"
eq "process 274: the name is that of the program file" "Example Editor" "$(value 274 name)"
eq "process 100: a session is its own session" "a session" "$(value 100 session_name)"
eq "process 210: same_command" "2" "$(value 210 same_command)"
eq "process 268: another user" "no" "$(value 268 own)"
eq "process 268: session of another user" "unknown" "$(value 268 session)"
eq "process 263: kind" "app" "$(value 263 kind)"
eq "process 272: Python is not an app" "other" "$(value 272 kind)"
eq "process 220: hook_name" "yes" "$(value 220 hook_name)"
eq "process 210: a name in a permission is not a hook" "no" "$(value 210 hook_name)"
eq "process: keys and their order" "pid found name kind own started age_s parent group_leader folder command session session_folder session_name session_status below cpu_pct output output_age_s same_command hook_name verdict reason " \
  "$(run process 230 | sed 's/=.*//' | tr '\n' ' ')"

# spectra-scenario: suspect-process-diagnosis / a process whose parent is gone / a session record with a pid that was used again
eq "process 270: the record of a reused pid does not count" "not-running" "$(value 270 session)"
eq "process 270: no folder of the old session" "unknown" "$(value 270 session_folder)"

# spectra-scenario: suspect-process-diagnosis / a process whose parent is gone / arguments of process
for a in "" 0 00 12x -5 "1 2"; do
  eq "process [$a]: stdout" "" "$(run process "$a" 2>/dev/null)"
  eq "process [$a]: exit" "64" "$(status run process "$a")"
done
eq "process without a pid" "64" "$(status run process)"
eq "process with 21 pids" "64" "$(status run process $(seq 1 21))"
eq "process with 20 pids" "0" "$(status run process $(seq 1 20))"
eq "process: a pid that does not run" "pid=999999 found=no " "$(run process 999999 | tr '\n' ' ')"
eq "process: a pid that does not run, exit" "0" "$(status run process 999999)"
eq "process: no process list" "5" "$(PROC=/nonexistent status run process 230)"
eq "process: order and separation" "pid=240 / pid=999999 / pid=230 " \
  "$(run process 240 999999 230 | awk '/^pid=/ { printf "%s ", $0 } /^$/ { printf "/ " }')"
sed 's/^\( *230 .*\)11:00:00/\111:59:58/' "$FX/proc_second.txt" > "$W/replaced"
eq "process: replaced while it was measured" "pid=230 found=no " "$(PROC2="$W/replaced" run process 230 | tr '\n' ' ')"

# The environment, as ps prints it: only the two names come out, and only when they are clear.
eval "$(sed -n '/^marks() {/,/^}/p' "$TOOL")"
marked() { printf '%s\n' "$1" "$2" | marks 7 | tr '\t\n' ' ;'; }
eq "marks: both names" "7 read;7 CLAUDE_CODE_SESSION_ID=ab-1;7 CLAUDE_PID=12;" "$(marked 'tool run' 'tool run API_KEY=abc CLAUDE_PID=12 CLAUDE_CODE_SESSION_ID=ab-1 X=y')"
eq "marks: no session" "7 read;" "$(marked 'tool run' 'tool run API_KEY=abc')"
eq "marks: hidden environment" "" "$(marked 'tool run' 'tool run')"
eq "marks: a name in the command does not count" "7 read;" "$(marked 'tool CLAUDE_CODE_SESSION_ID=zz' 'tool CLAUDE_CODE_SESSION_ID=zz A=b')"
eq "marks: a name that stands there twice" "" "$(marked 'tool' 'tool NOTE=see CLAUDE_CODE_SESSION_ID=zz CLAUDE_CODE_SESSION_ID=ab-1')"
eq "marks: another process answered the second time" "" "$(marked 'tool run' 'other run CLAUDE_CODE_SESSION_ID=ab-1')"

# --- process: verdicts
# spectra-scenario: suspect-process-diagnosis / a computation that is still wanted / verdicts and reasons
verdicts="$(run process 210 211 220 221 225 226 230 240 250 260 261 262 263 264 265 266 267 268 269 271; run process 251 270 272 274 280 281)"
verdict() { # PID VERDICT REASON
  eq "verdict of $1" "$2 $3" "$(printf '%s\n' "$verdicts" | awk -v p="pid=$1" '$0 == p { on = 1; next } /^pid=/ { on = 0 } on && sub(/^verdict=/, "") { v = $0 } on && sub(/^reason=/, "") { print v " " $0 }')"
}
verdict 210 duplicate same-command-twice
verdict 211 duplicate same-command-twice
verdict 220 in-use waiting-hook
verdict 221 in-use waiting-hook
verdict 225 in-use waiting-hook
verdict 226 in-use waiting-hook
verdict 230 in-use using-cpu
verdict 240 in-use output-changed
verdict 250 cannot-tell idle-in-running-session
verdict 251 cannot-tell stays-by-design
verdict 260 no-longer-used session-gone-and-idle
verdict 261 cannot-tell working-without-session
verdict 262 cannot-tell stays-by-design
verdict 263 cannot-tell stays-by-design
verdict 264 cannot-tell stays-by-design
verdict 265 cannot-tell no-session-known
verdict 266 cannot-tell not-enough-known
verdict 267 cannot-tell too-young
verdict 268 cannot-tell not-yours
verdict 269 no-longer-used session-gone-and-idle
verdict 270 cannot-tell parent-still-running
verdict 271 cannot-tell not-enough-known
verdict 272 no-longer-used session-gone-and-idle
verdict 274 cannot-tell stays-by-design
verdict 280 cannot-tell idle-in-running-session
verdict 281 cannot-tell idle-in-running-session

# A fact that cannot be read never makes a program unused.
eq "no session records: 260 is not called unused" "cannot-tell" "$(CLAUDE_DIR=/nonexistent value 260 verdict)"
eq "no second reading" "5" "$(PROC2=/nonexistent status run process 260)"
eq "no environment: 260 is not called unused" "cannot-tell" "$(ENVIRON=/nonexistent value 260 verdict)"
# The process that CLAUDE_PID names still runs and is older: the session is running.
printf '260\tread\n260\tCLAUDE_CODE_SESSION_ID=session-gone\n260\tCLAUDE_PID=300\n' > "$W/environ"
eq "CLAUDE_PID still runs" "running" "$(ENVIRON="$W/environ" value 260 session)"

# --- process: what is not printed
# spectra-scenario: suspect-process-diagnosis / a command with a password / what a command looks like after hiding
hidden() { # COMMAND PRINTED
  awk -v c="$1" '$1 == 290 { sub(/tool --password hunter2 run$/, ""); print $0 c; next } { print }' "$FX/proc_first.txt" > "$W/first"
  eq "hidden: $2" "$2" "$(PROC="$W/first" value 290 command)"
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
long="$(printf 'x%.0s' $(seq 1 290))"
hidden "tool $long --token abcdefghijkl" "$(printf '%s' "tool $long --token ***" | cut -c1-300)…"
eq "the session id is not printed" "0" "$(run process 230 260 | grep -v '^reason=' | grep -c 'session-one\|session-gone\|99999')"

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
