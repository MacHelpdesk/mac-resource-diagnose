## Purpose

A program that a monitor calls suspicious is not always one that nobody needs. This capability fixes how one process is looked up, what is reported about it, and when it may be called no longer used, so that a person can decide without ending work that is still wanted.

## ADDED Requirements

### Requirement: find lists the processes that carry a name

`res-diag.sh find NAME` SHALL print one line per process whose program name or command contains NAME as literal text: pid, parent pid, start time and program name, tab separated. It SHALL leave out itself, the processes it started and the processes above it, because their commands contain NAME as well. It SHALL exit 3 when no process is left, exit 5 when the process list cannot be read, and exit 64 with nothing on stdout when NAME is missing, empty or contains a control character, or when there is a second argument. It SHALL NOT print the command.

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

`res-diag.sh process PID...` SHALL take one to twenty pids and print one block per pid, in the order given, separated by an empty line. A block SHALL start with `pid=` and `found=`. When the process does not exist, or was replaced by another one while it was measured, `found` SHALL be `no` and the block SHALL end there. Otherwise the block SHALL hold these keys, each once: `name`, `kind`, `own`, `started`, `age_s`, `parent`, `group_leader`, `folder`, `command`, `session`, `session_folder`, `session_name`, `session_status`, `below`, `cpu_pct`, `output`, `output_age_s`, `same_command`, `hook_name`, `verdict`, `reason`. A value that cannot be read SHALL be `unknown`, never a number. It SHALL exit 64 with nothing on stdout for no pid, for more than twenty and for an argument that is not a positive number, and exit 5 when the process list cannot be read.

`cpu_pct` SHALL be the processor time that the process and all processes below it used between two readings, in percent of one core. `kind` SHALL be one of the four values of `top`, except that a program inside a framework is not an `app`: the interpreter of Python is stored in one. `session` SHALL be `running` when a session of Claude Code that is running started it or it is the process of that session, `not-running` when it names a session that is not running, `none` when nothing points to a session, and `unknown` when that cannot be read. A process belongs to a session when it is below the process of that session, or when its environment names it. macOS hides the environment of the programs that come with it, the shells included; for such a process the environment of a process directly below it SHALL be used, because that one inherited it. A session record SHALL count only when a process with its pid runs and started at the recorded time.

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

---
### Requirement: a verdict is the first rule that holds

`verdict` SHALL be the first of these that holds:

1. `duplicate`: the parent is the process of a running session, at least two processes with this parent have the same command, another of them started within 60 seconds of this one, both started at least 600 seconds ago, the command is not one that the Bash tool runs, and the program is not named in a hook configuration.
2. `in-use`: `session` is `running`, and `cpu_pct` is at least 1, or the output file changed in the last 600 seconds, or the parent is the process of that session and the program is named in a hook configuration.
3. `no-longer-used`: `session` is `not-running`, the parent is gone, the process belongs to the current user, it started at least 600 seconds ago, `cpu_pct` is below 1, its output is a file that has not changed for at least 600 seconds, and it is not one that stays by design: part of an app, run by launchd, or the leader of a terminal session of its own.
4. `cannot-tell`: everything else.

A fact that is `unknown` SHALL NOT make `no-longer-used` hold. `reason` SHALL be one word from this closed list: `same-command-twice`, `using-cpu`, `output-changed`, `waiting-hook`, `session-gone-and-idle`, `idle-in-running-session`, `working-without-session`, `stays-by-design`, `parent-still-running`, `not-yours`, `no-session-known`, `too-young`, `not-enough-known`.

#### Scenario: a computation that is still wanted

- **WHEN** a process without a parent does nothing itself while a process below it computes, and its session is running
- **THEN** the verdict is `in-use`

##### Example: verdicts and reasons

| Process | Verdict | Reason |
| --- | --- | --- |
| 210, 211: one server twice in a session, started 7 seconds apart | duplicate | same-command-twice |
| 220, 221: one hook twice in a session, started 20 minutes apart | in-use | waiting-hook |
| 225, 226: one hook twice in a session, started 2 seconds apart | in-use | waiting-hook |
| 230: idle, computes below it, session running | in-use | using-cpu |
| 240: idle, output changed 4 minutes ago, session running | in-use | output-changed |
| 250: idle, output changed 2 hours ago, session running | cannot-tell | idle-in-running-session |
| 251: as 250, but it leads a terminal session of its own and its parent is gone | cannot-tell | stays-by-design |
| 260: idle, output changed 3 hours ago, session not running | no-longer-used | session-gone-and-idle |
| 261: as 260, but using the processor | cannot-tell | working-without-session |
| 262: as 260, but it leads a terminal session of its own | cannot-tell | stays-by-design |
| 263: as 260, but inside an app bundle | cannot-tell | stays-by-design |
| 274: as 263, but the program gives itself another name | cannot-tell | stays-by-design |
| 264: as 260, but run by launchd | cannot-tell | stays-by-design |
| 265: as 260, but nothing points to a session | cannot-tell | no-session-known |
| 266: as 260, but its output is not a file | cannot-tell | not-enough-known |
| 267: as 260, but started 5 minutes ago | cannot-tell | too-young |
| 268: as 260, but it belongs to another user | cannot-tell | not-yours |
| 269: as 260, but a shell of macOS, so only the process below it names the session | no-longer-used | session-gone-and-idle |
| 270: as 260, but its parent still runs | cannot-tell | parent-still-running |
| 271: as 269, but nothing is below it | cannot-tell | not-enough-known |
| 272: as 260, but the interpreter of Python inside a framework | no-longer-used | session-gone-and-idle |
| 280, 281: one command of the Bash tool twice, started 1 second apart | cannot-tell | idle-in-running-session |

---
### Requirement: credentials and the home folder are not printed

Before a command is printed, `process` SHALL replace with `***`: the value after a name that contains `token`, `secret`, `passw`, `api-key`, `api_key`, `apikey`, `credential` or `auth`, in the forms `name=value`, `name: value` and `--name value`; the word after `Bearer`; the user information in a URL; the value of `-u` or `--user` when it contains a colon; and a word that starts with `sk-`, `ghp_`, `gho_`, `github_pat_`, `xoxb-`, `xoxp-`, `AKIA` or `eyJ`. It SHALL do this before it cuts the command to 300 characters. It SHALL write the home folder as `~` in every value and `?` for a control character. Of the environment it SHALL read only `CLAUDE_CODE_SESSION_ID` and `CLAUDE_PID`, and SHALL NOT write the environment to a file or print either value. When one of the two names stands in it more than once, the environment SHALL count as one that cannot be read. The documentation SHALL say that hiding credentials is best effort.

#### Scenario: a command with a password

- **WHEN** a command contains `--password hunter2`
- **THEN** the block shows `--password ***`

##### Example: what a command looks like after hiding

| Command | Printed |
| --- | --- |
| `tool --password hunter2 run` | `tool --password *** run` |
| `tool API_KEY=abc123 run` | `tool API_KEY=*** run` |
| `curl -H Authorization: Bearer abc123` | `curl -H Authorization: ***` |
| `git clone https://me:pw@example.com/r` | `git clone https://***@example.com/r` |
| `curl -u me:pw https://example.com` | `curl -u *** https://example.com` |
| `tool sk-abc123` | `tool ***` |
| `Rscript author-se.R 400` | `Rscript author-se.R 400` |

---
### Requirement: suspect-diagnose explains and ends nothing

`plugin/skills/suspect-diagnose/SKILL.md` SHALL instruct `res-diag.sh find` and `res-diag.sh process`, SHALL take the programs from the user or from the `--print` output of mac-resource-monitor, and SHALL name the four verdicts in the words `還在用`, `重複`, `沒有用了` and `看不出來`. It SHALL state that a verdict is never raised to `沒有用了` by the reader of the skill, that `沒有用了` is not consent to end the program, and that the verdict describes one moment. It SHALL NOT contain a command that ends a process. `resource-diagnose/SKILL.md` SHALL name `suspect-diagnose` for a user who asks about particular programs.

#### Scenario: a program that the tool cannot judge

- **WHEN** `process` prints `cannot-tell`
- **THEN** the skill says so and names what is missing, and does not call the program unused

##### Example: wording of suspect-diagnose

| File | Contains | Does not contain |
| --- | --- | --- |
| suspect-diagnose | `res-diag.sh find <名稱>`, `res-diag.sh process <pid>`, `還在用`, `重複`, `沒有用了`, `看不出來`, `不可以自己改成「沒有用了」`, `不等於同意結束`, `只代表量的那一刻`, `盡力而為` | `kill` as a word of its own, `pkill`, `killall`, `launchctl bootout` |
| resource-diagnose | `suspect-diagnose` | |
