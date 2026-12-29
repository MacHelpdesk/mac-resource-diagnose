## 1. Look up a process

- [x] 1.1 find lists the processes that carry a name. Add to a new tests/test_process.sh the tests tagged `spectra-scenario: suspect-process-diagnosis / a program that runs twice / names that find looks up` and `spectra-scenario: suspect-process-diagnosis / a program that runs twice / find leaves out its own command`, watch them fail, then add the subcommand to plugin/scripts/res-diag.sh. Verified by `/bin/bash tests/test_process.sh`.
- [x] 1.2 process prints what is known about each pid. Add the tests for the Examples "facts about one process", "a session record with a pid that was used again" and "arguments of process", watch them fail, then write plugin/scripts/process.js and the subcommand that feeds it. Verified by `/bin/bash tests/test_process.sh`. [after: 1.1]
- [x] 1.3 A verdict is the first rule that holds. Add the test for the Example "verdicts and reasons", one assertion per process of its table, watch it fail, then add the rules to process.js. Verified by `/bin/bash tests/test_process.sh`. [after: 1.2]
- [x] 1.4 Credentials and the home folder are not printed. Add the test for the Example "what a command looks like after hiding", watch it fail, then hide the values before the command is cut. Verified by `/bin/bash tests/test_process.sh`. [after: 1.2]

## 2. The skill

- [x] 2.1 The plugin ships nine skills; suspect-diagnose explains and ends nothing; every skill states its boundaries in four closed sections; a skill that does not act states what it may write. Add to tests/test_skills.sh the ninth name and the test for the Example "wording of suspect-diagnose", and limit the checks on "no match is not reported as normal" and "a personal entry does not widen what a skill does" to the eight skills that use the knowledge base; watch the new checks fail, then write plugin/skills/suspect-diagnose/SKILL.md and name it in resource-diagnose. Verified by `/bin/bash tests/test_skills.sh`. [after: 1.3, 1.4]

## 3. Real run, documentation and version

- [x] 3.1 Real run on a Mac without overrides: `find` for a running program, `process` for a program of a running session, for one whose parent is gone and for a pid that does not exist. Observable result: each exits as specified and no credential appears. The output stays outside the repository. [after: 2.1]
- [x] 3.2 README.md, CLAUDE.md, CHANGELOG.md and the header of res-diag.sh describe the skill and the two subcommands, with test counts from the actual output; version 0.3.0. Verified by `/bin/bash scripts/check-privacy.sh`, `/bin/bash scripts/check-version-bump.sh origin/main`, `claude plugin validate plugin` and all test scripts under `/bin/bash`. [after: 3.1]
