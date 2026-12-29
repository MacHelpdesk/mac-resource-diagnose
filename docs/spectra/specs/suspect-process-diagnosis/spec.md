# suspect-process-diagnosis Specification

## Purpose

A program that a monitor calls suspicious is not always one that nobody needs. This capability fixes how one process is looked up, what is reported about it, and when it may be called no longer used, so that a person can decide without ending work that is still wanted.

## Requirements

### Requirement: find lists the processes that carry a name

`res-diag.sh find NAME` SHALL print one line per process whose program name or command contains NAME as literal text: pid, parent pid, start time and program name, tab separated. It SHALL leave out itself, the processes it started and the processes above it, because their commands contain NAME as well. It SHALL exit 3 when no process is left, exit 5 when the process list cannot be read, and exit 64 with nothing on stdout when NAME is missing, empty or contains a control character, or when there is a second argument. It SHALL NOT print the command. A program that gave itself a title instead of a path is shown by that title, treated like a command below.

#### Scenario: a program that runs twice

- **WHEN** `find example-server` runs against the fixture
- **THEN** both copies are listed

##### Example: names that find looks up

| Arguments | Lines | Exit |
| --- | --- | --- |
| `example-server` | the pids 210 and 211 | 0 |
| `[e]xample-server` | none, because the text is literal | 3 |
| `no-such-program` | none | 3 |
| `''` | none | 64 |
| `a b` as two arguments | none | 64 |

##### Example: find leaves out its own command

`find NAME` with a NAME that only the command of the call itself contains prints nothing and exits 3.

---
### Requirement: process prints what is known about each pid

`res-diag.sh process PID...` SHALL take one to twenty pids and print one block per pid, in the order given, separated by an empty line. A block SHALL start with `pid=` and `found=`. When the process does not exist, or was replaced by another one while it was measured, `found` SHALL be `no` and the block SHALL end there. Otherwise the block SHALL hold these keys, each once: `name`, `kind`, `own`, `started`, `age_s`, `parent`, `group_leader`, `folder`, `command`, `session`, `session_folder`, `session_name`, `session_status`, `halted`, `below`, `below_list`, `below_changed`, `cpu_pct`, `output`, `output_age_s`, `connection`, `same_command`, `hook_name`, `launchd`, `verdict`, `reason`. A value that cannot be read SHALL be `unknown`, never a number. It SHALL exit 64 with nothing on stdout for no pid, for more than twenty and for an argument that is not a positive number, and exit 5 when the process list cannot be read.

In what follows, "the tree" is the process and all processes below it.

- `halted` SHALL be `stopped` when a process of the tree is stopped in one of the readings, `stuck` when one of them waits for the system without being interruptible in both, and `no` otherwise.
- `cpu_pct` SHALL be the processor time that the tree used between two readings, in percent of one core with one decimal. A process that is in the tree in only one of the readings counts with what it used between them, as far as it can be read.
- `below` SHALL be the number of processes below it, `below_list` the pid and name of the first five, and `below_changed` whether one of them started, ended or got another parent between the readings.
- `output_age_s` SHALL be the number of seconds since the last change of a regular file that a process of the tree has as its standard output or standard error or has open for writing, the most recent one.
- `connection` SHALL be `yes` when a process of the tree has an internet socket, a pipe, or a local socket, except a local socket whose other end is gone, and `unknown` when the open files of one of them could not be read.
- `same_command` SHALL count the processes with the same parent and the same command that are in both readings, this one included.
- `hook_name` SHALL be `yes` when the program is named in the hooks of the user settings, of the settings in the folder of a running session, or of a cached plugin, and `unknown` when it is not and one of those files, or a file that a plugin manifest names for its hooks, is missing where it is named or cannot be understood.
- `kind` SHALL be one of the four values of `top`, except that a program inside a framework is not an `app`: the interpreter of Python is stored in one.

`session` SHALL be:

- `running` when the process is that of a running session of Claude Code or below one, when its environment names a running session, or when the process that its environment names as that of the session runs and is not younger than this one.
- `none` when the environment can be read and names no session.
- `not-running` when the environment names a session, every session record of a running process could be compared, at least one of them belongs to a running session, and every record of a background session can be understood and none with that id is still open.
- `unknown` otherwise.

A session record SHALL count only when a process with its pid runs and started at the recorded time. A record SHALL count as one that could not be compared when it has no session id or no readable start, when its start is at most 60 seconds from that of the process, when it differs by whole quarters of an hour up to 14 hours, or when its file is not named by a pid. macOS hides the environment of the programs that come with it, the shells included; for such a process the environment of a process directly below it SHALL be used, because that one inherited it.

#### Scenario: a process whose parent is gone

- **WHEN** the parent of a process is gone and its environment names a session that is running
- **THEN** the block names the folder and the state of that session

##### Example: facts about one process

Process 230 is a shell whose parent is gone. Its environment names the session in `~/work/project`. Process 231 below it uses 2.5 seconds of processor time in the 5 seconds between the readings.

| Key | Value |
| --- | --- |
| parent | `1 launchd` |
| session | `running` |
| session_folder | `~/work/project` |
| below | `1` |
| below_list | `231 example-job` |
| cpu_pct | `50` |

##### Example: a session record with a pid that was used again

Process 270 is a child of process 300. There is a session record for pid 300, but process 300 started at another time. `session` is not `running`.

##### Example: arguments of process

| Arguments | Stdout | Exit |
| --- | --- | --- |
| none | empty | 64 |
| `0` | empty | 64 |
| `12x` | empty | 64 |
| 21 pids | empty | 64 |
| `999999`, not running | `pid=999999` and `found=no` | 0 |

#### Scenario: a session record that cannot be compared

- **WHEN** a process names a session that is not among the running ones, and a session record could not be compared
- **THEN** `session` is `unknown` and the verdict is not `no-longer-used`

##### Example: records that leave the session unknown

Process 260 names a session that has no record. Each row changes one thing about the record of another session, which is running.

| Change | session of 260 |
| --- | --- |
| no start in the record | unknown |
| start written in another time zone | unknown |
| start one second off | unknown |
| no session id in the record | unknown |
| the record is not JSON | unknown |
| start 59 seconds off | unknown |
| the record of a background session cannot be read, or has no session id | unknown |
| the file is named after the session, not after the pid | unknown |
| no records at all | unknown |

---
### Requirement: a verdict is the first rule that holds

`verdict` SHALL be the first of these that holds:

1. `in-use`: `session` is `running` and one of these holds, in this order: `cpu_pct` is at least 1 (`using-cpu`), `below_changed` is `yes` (`below-changed`), `output_age_s` is below 600 (`output-changed`), or the parent is the process of a running session and `hook_name` is `yes` (`waiting-hook`).
2. `duplicate` (`same-command-twice`): the parent is the process of a running session; another process with this parent has the same program file, the same command and the same folder, is in both readings and started within 60 seconds of this one; both started at least 600 seconds ago; the command is not one that the Bash tool runs; `halted` is `no`; and `hook_name` is `no`.
3. `cannot-tell`, when one of these holds, in this order:
   - `not-yours`: the process does not belong to the current user.
   - `stays-by-design`: it is part of an app, is run by launchd, or leads a terminal session of its own and has no parent.
   - `stopped-or-stuck`: `halted` is not `no`.
   - `idle-in-running-session`: `session` is `running`.
   - `no-session-known`: `session` is `none`.
   - `not-enough-known`: `session` is `unknown`.
   - `working-without-session`: the tree used any processor time that can be measured, `below_changed` is `yes`, or `output_age_s` is below 600.
   - `parent-still-running`: its parent is not launchd.
   - `too-young`: it started less than 600 seconds ago.
   - `has-connection`: `connection` is `yes`.
   - `not-enough-known`: the start, `kind`, `cpu_pct`, `connection` or `launchd` is `unknown`, or a process of the tree does not write its output to a file.
4. `no-longer-used` (`session-gone-and-idle`): none of the above.

The words in parentheses and those before the colons are the closed list for `reason`. A fact that is `unknown` SHALL NOT lead to `duplicate` or `no-longer-used`.

#### Scenario: a computation that is still wanted

- **WHEN** a process without a parent does nothing itself while a process below it computes, and its session is running
- **THEN** the verdict is `in-use`

##### Example: verdicts and reasons

| Process | Verdict | Reason |
| --- | --- | --- |
| 210, 211: one server twice in a session, started 7 seconds apart | duplicate | same-command-twice |
| 212, 213: as 210, but started 20 minutes apart | cannot-tell | idle-in-running-session |
| 214, 215: as 210, but started 5 minutes ago | cannot-tell | idle-in-running-session |
| 227, 228: as 210, but one started 590 seconds ago and the other 620 | cannot-tell | idle-in-running-session |
| 216, 217: one command twice under a parent that is not a session | cannot-tell | parent-still-running |
| 218, 219: as 210, but in two folders | cannot-tell | idle-in-running-session |
| 222: as 210, but the other copy ended between the readings | cannot-tell | idle-in-running-session |
| 220, 221: one hook twice in a session, started 20 minutes apart | in-use | waiting-hook |
| 225, 226: one hook twice in a session, started 2 seconds apart | in-use | waiting-hook |
| 232: a program named in a hook that no longer has its parent, idle, session running | cannot-tell | idle-in-running-session |
| 230: idle, computes below it, session running | in-use | using-cpu |
| 240: idle, output changed 4 minutes ago, session running | in-use | output-changed |
| 409: idle, a process below it ended between the readings, session running | in-use | below-changed |
| 450: as 250, but it is stopped | cannot-tell | stopped-or-stuck |
| 453, 454: as 210, but both use the processor | in-use | using-cpu |
| 460, 461: as 210, but both are stopped | cannot-tell | stopped-or-stuck |
| 455, 456: as 210, but two programs that give themselves the same title | cannot-tell | idle-in-running-session |
| 250: idle, output changed 2 hours ago, session running | cannot-tell | idle-in-running-session |
| 251: as 250, but it leads a terminal session of its own and its parent is gone | cannot-tell | stays-by-design |
| 260: idle, output changed 3 hours ago, session not running | no-longer-used | session-gone-and-idle |
| 261: as 260, but using the processor | cannot-tell | working-without-session |
| 403: as 260, but the output of a process below it changed 4 minutes ago | cannot-tell | working-without-session |
| 407: as 260, but a process below it ended between the readings | cannot-tell | working-without-session |
| 411: as 260, but a process below it got another parent and used the processor | cannot-tell | working-without-session |
| 401: as 260, but it listens on a port | cannot-tell | has-connection |
| 402: as 260, but it has a named socket | cannot-tell | has-connection |
| 440: as 260, but it is connected to a local socket | cannot-tell | has-connection |
| 441: as 260, but it reads from a pipe | cannot-tell | has-connection |
| 442: as 260, with a local socket whose other end is gone | no-longer-used | session-gone-and-idle |
| 443: as 260, but its error output changed 4 minutes ago | cannot-tell | working-without-session |
| 444: as 260, but another file that it writes changed 4 minutes ago | cannot-tell | working-without-session |
| 447: as 260, but it is stopped | cannot-tell | stopped-or-stuck |
| 448: as 260, but it waits for the system in both readings | cannot-tell | stopped-or-stuck |
| 449: as 260, but it used 0.02 seconds of processor time | cannot-tell | working-without-session |
| 405: as 260, but the output of a process below it is a local socket | cannot-tell | has-connection |
| 416: as 260, but its open files cannot be read | cannot-tell | not-enough-known |
| 418: as 260, but the session is a background session that waits | cannot-tell | not-enough-known |
| 419: as 260, and the session is a background session that is done | no-longer-used | session-gone-and-idle |
| 262: as 260, but it leads a terminal session of its own | cannot-tell | stays-by-design |
| 263: as 260, but inside an app bundle | cannot-tell | stays-by-design |
| 274: as 263, but the program gives itself another name | cannot-tell | stays-by-design |
| 420: an app that no session started | cannot-tell | stays-by-design |
| 264: as 260, but run by launchd | cannot-tell | stays-by-design |
| 265: as 260, but nothing points to a session | cannot-tell | no-session-known |
| 266: as 260, but its output is a local socket | cannot-tell | has-connection |
| 446: as 260, but its output is `/dev/null` | cannot-tell | not-enough-known |
| 267: as 260, but started 5 minutes ago | cannot-tell | too-young |
| 268: as 260, but it belongs to another user | cannot-tell | not-yours |
| 269: as 260, but a shell of macOS, so only the process below it names the session | no-longer-used | session-gone-and-idle |
| 270: as 260, but its parent still runs | cannot-tell | parent-still-running |
| 271: as 269, but nothing is below it | cannot-tell | not-enough-known |
| 272: as 260, but the interpreter of Python inside a framework | no-longer-used | session-gone-and-idle |
| 280, 281: one command of the Bash tool twice, started 1 second apart | cannot-tell | idle-in-running-session |

---
### Requirement: credentials and the home folder are not printed

Before `process` and `find` print a command, a program title, a folder, an output path or the name or folder of a session, they SHALL replace these with `***`:

- The value after a name that contains `token`, `secret`, `passw`, `passphrase`, `passcode`, `api-key`, `access-key`, `private-key` (each also with `_` or without the hyphen), `credential`, `auth` or `cookie`, or whose last part is `pass`, `pwd` or `pw`, in the forms `name=value`, `name: value` (also with `:=`, `==`, `=>` and with a bracket after the name) and `--name value`. A last part can also follow a small letter as `Pass` or `Pwd`. The words `author` and `tokenizer` do not count. The value is what a shell takes as one word, quoted and escaped pieces included. In a header, after `Authorization:` and `Cookie:`, and after `Cookie=` when several cookies follow, it goes on to the next option, address or quote, except a quote that follows `=`.
- A private key in the PEM form.
- The word after `Bearer`, and the user information in a URL: what stands between `://` and an `@` before the first slash, or, with a colon in it, before the last `@`.
- The value of `-u`, `-U`, `--user` or `--proxy-user` when it contains a colon (two numbers after `-u` or `--user` of a container program are user ids and stay), that of `-b` for `curl`, that of `-p` for `sshpass`, `docker login`, `podman login`, `mysql` and `mariadb`, and that of `-a` for `redis-cli`.
- A word that starts with `sk-`, `ghp_`, `gho_`, `ghu_`, `ghs_`, `ghr_`, `github_pat_`, `glpat-`, `xoxa-`, `xoxb-`, `xoxe-`, `xoxp-`, `xoxr-` or `xoxs-`, or with `npm_`, `hf_`, `AKIA`, `ASIA`, `AIza` or `eyJ` and at least eight more letters or digits.

They SHALL do this before a command is cut to 300 characters. For a command that the Bash tool runs, `command` SHALL be `Bash tool: ` and the command itself, without the lines that set up its shell. They SHALL write the home folder as `~`, and `?` for a control character and for a character that is not visible.

Of the environment `process` SHALL keep only the values of `CLAUDE_CODE_SESSION_ID` and `CLAUDE_PID`, and SHALL NOT print them from there. The environment SHALL count as one that cannot be read when one of the two names stands in it more than once or with a value of another form. The documentation SHALL say that hiding credentials is best effort, and that the command lines of all processes stand in a temporary folder while the script runs.

#### Scenario: a command with a password

- **WHEN** a command contains `--password hunter2`
- **THEN** the block shows `--password ***`

##### Example: what a command looks like after hiding

| Command | Printed |
| --- | --- |
| `tool --password hunter2 run` | `tool --password *** run` |
| `tool API_KEY=abc123 run` | `tool API_KEY=*** run` |
| `curl -H Authorization: Bearer abc123` | `curl -H Authorization: ***` |
| `tool --token 'a b'"c d" run` | `tool --token *** run` |
| `curl -d {"password" : "a b", "x": 1} u` | `curl -d {"password" : *** "x": 1} u` |
| `tool --pass hunter2 --pwd=hunter2` | `tool --pass *** --pwd=***` |
| `git clone https://me:pw@example.com/r` | `git clone https://***@example.com/r` |
| `curl -u me:pw https://example.com` | `curl -u *** https://example.com` |
| `tool sk-abc123` | `tool ***` |
| `Rscript author-se.R 400` | `Rscript author-se.R 400` |

---
### Requirement: suspect-diagnose explains and ends nothing

`plugin/skills/suspect-diagnose/SKILL.md` SHALL instruct `res-diag.sh find` and `res-diag.sh process`, SHALL take the programs from the user or from the `--print` output of mac-resource-monitor, and SHALL name the four verdicts in the words `還在用`, `重複`, `沒有用了` and `看不出來`. It SHALL state that a verdict is never raised to `沒有用了` by the reader of the skill, that `沒有用了` is not consent to end the program, and that the verdict describes one moment. It SHALL say what the user can do for `重複` and for `沒有用了`, and SHALL name the kinds of program that the script cannot tell from an unused one, and SHALL allow the reader to lower a verdict to `看不出來` but not to raise one. It SHALL NOT contain a command that ends a process. `resource-diagnose/SKILL.md` SHALL name `suspect-diagnose` for a user who asks about particular programs.

#### Scenario: a program that the tool cannot judge

- **WHEN** `process` prints `cannot-tell`
- **THEN** the skill says so and names what is missing, and does not call the program unused

##### Example: wording of suspect-diagnose

| File | Contains | Does not contain |
| --- | --- | --- |
| suspect-diagnose | `res-diag.sh find <名稱>`, `res-diag.sh process <pid>`, `還在用`, `重複`, `沒有用了`, `看不出來`, `不可以自己改成「沒有用了」`, `不等於同意結束`, `只代表量的那一刻`, `盡力而為` | `kill` as a word of its own, `pkill`, `killall`, `launchctl bootout` |
| resource-diagnose | `suspect-diagnose` | |
