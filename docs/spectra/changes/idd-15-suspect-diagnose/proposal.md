## Why

A monitor such as mac-resource-monitor lists programs that look left behind, or that run twice, by name or pid. Nothing in this plugin says what such a program is, who started it and whether it is still needed: the eight skills start from a resource that is short, not from a program. On 2026-12-28 seven such findings were looked up by hand on one Mac, and six of them were still in use. Ending programs from that list alone would have stopped running computations.

## What Changes

- `res-diag.sh find NAME` lists the processes whose program name or command contains NAME, because the monitor names a program that runs twice without its pids.
- `res-diag.sh process PID...` prints what is known about each process and one of four verdicts with its reason: `in-use`, `duplicate`, `no-longer-used`, `cannot-tell`. Both only read.
- A new skill, `suspect-diagnose`, runs them and explains the result. It ends nothing and carries no command that would.
- The rules on the knowledge base in `skill-boundaries` apply to the eight skills that use it. The new skill does not.

In scope: programs of the current user, sessions of Claude Code. Out of scope: ending programs, sessions of other agents, memory that was swapped out, and a change to the monitor.

## Capabilities

### New Capabilities

- `suspect-process-diagnosis`: the two subcommands, the verdict rules, what is hidden from the output, and what the skill does with them.

### Modified Capabilities

- `skill-boundaries`: nine skills instead of eight; which requirements hold for the skills that use the knowledge base.

## Impact

- Affected specs: `suspect-process-diagnosis` (new), `skill-boundaries` (modified)
- Affected code:
  - New: plugin/scripts/process.js, plugin/skills/suspect-diagnose/SKILL.md, tests/test_process.sh
  - Modified: plugin/scripts/res-diag.sh, plugin/skills/resource-diagnose/SKILL.md, plugin/.claude-plugin/plugin.json, tests/test_skills.sh, README.md, CLAUDE.md, CHANGELOG.md
  - Removed: (none)
