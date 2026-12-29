// process.js — look up processes by name, and say what is known about one process.
// Used by res-diag.sh find and res-diag.sh process, which collect the input files.
//
// Runs under the JavaScript engine that ships with macOS:
//   osascript -l JavaScript process.js find DIR NAME SELF
//   osascript -l JavaScript process.js process DIR UID NOW WINDOW HOME CLAUDE_DIR PID...
//
// DIR holds what res-diag.sh read:
//   first, second   two readings of: pid ppid pgid uid stat lstart time args (UTC)
//   paths           pid, ppid, cpu, rss, path of the program; tab separated
//   environ         pid TAB "read" when the environment could be read, and
//                   pid TAB NAME=value for the two names this script uses
//   lsof            folder, standard output and program, in the field format of lsof
//   launchctl       launchctl list;   agents   pids started from ~/Library/LaunchAgents
// SELF is the pid of the calling script, or 0. WINDOW is the number of seconds between
// the two readings, or 0 to take it from the times the two files were written.
//
// The verdict rules are in verdictOf. Two things hold for all of them: a fact that could
// not be read never makes a program "no longer used", and everything that is not clearly
// one of the first three verdicts is "cannot-tell".
//
// Nothing here writes a file, ends a process or sends an Apple event.

ObjC.import('Foundation');
ObjC.import('stdlib');

var UNKNOWN = 'unknown';
var OLD_S = 600;        // how long a program or its output must be quiet or running
var TWIN_S = 60;        // two copies started this close together were started as one act
var BUSY_PCT = 1;       // of one core, with everything below it
var COMMAND_CHARS = 300;
var INTERPRETER = /^(sh|bash|zsh|dash|ksh|fish|env|exec|nohup|python[0-9.]*|node|ruby|perl|osascript|uv|uvx|npx|bun|deno)$/i;

// ---------------------------------------------------------------- reading

function out(text) {
  $.NSFileHandle.fileHandleWithStandardOutput.writeData(
    $(text + '\n').dataUsingEncoding($.NSUTF8StringEncoding));
}

function readText(path) {
  var data = $.NSData.dataWithContentsOfFile(path);
  if (data.isNil()) { return null; }
  var text = $.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding);
  if (text.isNil()) { text = $.NSString.alloc.initWithDataEncoding(data, $.NSISOLatin1StringEncoding); }
  return text.isNil() ? null : ObjC.unwrap(text);
}
function lines(path) { return (readText(path) || '').split('\n').filter(function (l) { return l !== ''; }); }

function readJSON(path) {
  var text = readText(path);
  if (text === null) { return null; }
  try { return JSON.parse(text); } catch (e) { return null; }
}

function listing(dir) { // names in a folder, or null when it cannot be read
  var names = $.NSFileManager.defaultManager.contentsOfDirectoryAtPathError(dir, null);
  return names.isNil() ? null : ObjC.unwrap(names).map(function (n) { return ObjC.unwrap(n); });
}

function modified(path) { // seconds since 1970, or null
  var a = $.NSFileManager.defaultManager.attributesOfItemAtPathError(path, null);
  if (a.isNil()) { return null; }
  var d = a.objectForKey('NSFileModificationDate');
  return d.isNil() ? null : d.timeIntervalSince1970;
}

// "Fri Dec 11 12:00:00 2026", in UTC, as seconds since 1970; or null
function utc(text) {
  var m = /^\w{3} +(\w{3}) +(\d{1,2}) +(\d\d):(\d\d):(\d\d) +(\d{4})$/.exec(String(text).trim());
  if (!m) { return null; }
  var month = 'JanFebMarAprMayJunJulAugSepOctNovDec'.indexOf(m[1]);
  if (month < 0 || month % 3 !== 0) { return null; }
  return Date.UTC(+m[6], month / 3, +m[2], +m[3], +m[4], +m[5]) / 1000;
}

function localTime(seconds) {
  var d = new Date(seconds * 1000);
  function two(n) { return (n < 10 ? '0' : '') + n; }
  return d.getFullYear() + '-' + two(d.getMonth() + 1) + '-' + two(d.getDate()) + ' ' +
    two(d.getHours()) + ':' + two(d.getMinutes()) + ':' + two(d.getSeconds());
}

// "100:02.50" or "1:02:03" as seconds
function cpuSeconds(text) {
  return text.split(':').reduce(function (sum, part) { return sum * 60 + parseFloat(part); }, 0);
}

function readProcesses(path) {
  var found = {};
  lines(path).forEach(function (line) {
    var m = /^\s*(\d+)\s+(\d+)\s+(-?\d+)\s+(-?\d+)\s+(\S+)\s+(\w{3} +\w{3} +\d+ +\d\d:\d\d:\d\d +\d{4})\s+([\d:.]+)(?:\s(.*))?$/.exec(line);
    if (!m) { return; }
    found[m[1]] = { pid: +m[1], ppid: +m[2], pgid: +m[3], uid: +m[4], stat: m[5],
                    start: utc(m[6]), cpu: cpuSeconds(m[7]), args: m[8] || '' };
  });
  return found;
}

function readPaths(path) {
  var found = {};
  lines(path).forEach(function (line) {
    var f = line.split('\t');
    if (f.length >= 5) { found[f[0]] = f.slice(4).join('\t'); }
  });
  return found;
}

function childrenOf(processes) {
  var below = {};
  Object.keys(processes).forEach(function (pid) {
    var p = processes[pid].ppid;
    if (p !== +pid) { (below[p] = below[p] || []).push(+pid); }
  });
  return below;
}

function descendants(children, pid) {
  var seen = {}, queue = [pid], all = [];
  while (queue.length > 0) {
    (children[queue.shift()] || []).forEach(function (c) {
      if (!seen[c] && c !== pid) { seen[c] = true; all.push(c); queue.push(c); }
    });
  }
  return all;
}

function ancestors(processes, pid) {
  var all = [], seen = {}, p = processes[pid] && processes[pid].ppid;
  while (p > 0 && !seen[p]) { seen[p] = true; all.push(p); p = processes[p] && processes[p].ppid; }
  return all;
}

// lsof escapes bytes it does not print: \xe5, \n, \\ and so on
function unescapeName(text) {
  if (text.indexOf('\\') < 0) { return text; }
  var bytes = text.replace(/\\(x[0-9a-fA-F]{2}|.)/g, function (all, e) {
    if (e.length === 3) { return String.fromCharCode(parseInt(e.slice(1), 16)); }
    if (e === '\\') { return '\\'; }
    return all;
  });
  try { return decodeURIComponent(escape(bytes)); } catch (e) { return text; }
}

// The first txt entry is the program itself; the later ones are what it loaded.
function readFiles(path) { // pid → { cwd, out, program: {type, name} }
  var found = {}, pid = null, slot = null;
  lines(path).forEach(function (line) {
    var key = line[0], value = line.slice(1);
    if (key === 'p') { pid = value; slot = null; found[pid] = {}; }
    else if (pid === null) { return; }
    else if (key === 'f') { slot = { cwd: 'cwd', '1': 'out', txt: 'program' }[value] || null; if (slot && found[pid][slot]) { slot = null; } if (slot) { found[pid][slot] = {}; } }
    else if (slot && key === 't') { found[pid][slot].type = value; }
    else if (slot && key === 'n') { found[pid][slot].name = unescapeName(value); }
  });
  return found;
}

function readEnviron(path) { // pid → { read, id, claude }
  var found = {};
  lines(path).forEach(function (line) {
    var tab = line.indexOf('\t'), pid = line.slice(0, tab), rest = line.slice(tab + 1);
    var e = found[pid] = found[pid] || {};
    if (rest === 'read') { e.read = true; }
    else if (rest.indexOf('CLAUDE_CODE_SESSION_ID=') === 0) { e.id = rest.slice(23); }
    else if (rest.indexOf('CLAUDE_PID=') === 0) { e.claude = +rest.slice(11); }
  });
  return found;
}

// ---------------------------------------------------------------- sessions and hooks

// The records of Claude Code sessions. running: pid → record, only when a process with
// that pid runs and started at the recorded time. unsure: a record could not be compared,
// so a session that is not in running may still be running.
function readSessions(claudeDir, processes) {
  var names = listing(claudeDir + '/sessions');
  if (names === null) { return null; }
  var sessions = { running: {}, unsure: false };
  names.forEach(function (name) {
    var m = /^(\d+)\.json$/.exec(name);
    var p = m && processes[m[1]];
    if (!p) { return; }
    var record = readJSON(claudeDir + '/sessions/' + name);
    var start = record && record.procStart ? utc(record.procStart) : null;
    if (start === null || p.start === null) { sessions.unsure = true; return; }
    if (start === p.start) { sessions.running[p.pid] = record; return; }
    // Off by whole quarters of an hour, within a day: the same start in another time zone.
    var off = Math.abs(start - p.start);
    if (off % 900 === 0 && off <= 14 * 3600) { sessions.unsure = true; }
  });
  return sessions;
}

// session: running, not-running, none or unknown. record is the session record, when there
// is one that is running.
function sessionOf(pid, world) {
  var up = ancestors(world.processes, pid), i, e, sessions = world.sessions;
  if (sessions) {
    if (sessions.running[pid]) { return { state: 'running', record: sessions.running[pid] }; }
    for (i = 0; i < up.length; i++) {
      if (sessions.running[up[i]]) { return { state: 'running', record: sessions.running[up[i]] }; }
    }
  }
  e = world.environ[pid];
  if (!e || !e.read) {
    // macOS hides the environment of the programs that come with it; one below inherited it.
    (world.children[pid] || []).forEach(function (c) {
      var below = world.environ[c];
      if ((!e || !e.read) && below && below.read) { e = below; }
    });
  }
  if (!e || !e.read) { return { state: UNKNOWN }; }
  if (!e.id && !e.claude) { return { state: 'none' }; }
  if (sessions) {
    var match = Object.keys(sessions.running).filter(function (p) {
      return e.id && sessions.running[p].sessionId === e.id;
    });
    if (match.length > 0) { return { state: 'running', record: sessions.running[match[0]] }; }
  }
  // The session may have taken another id since. Its process is the one that is older than
  // this one: a process that got the pid later is younger.
  var claude = world.processes[e.claude], self = world.processes[pid];
  if (claude && claude.start !== null && self.start !== null && claude.start <= self.start) {
    return { state: 'running', record: (sessions && sessions.running[e.claude]) || null };
  }
  if (!sessions || sessions.unsure) { return { state: UNKNOWN }; }
  return { state: 'not-running' };
}

function base(path) { return path.replace(/^.*\//, ''); }

// The names of the programs that a command line starts, interpreters left out: the first
// word that is not an option, and every word that is a path.
function programNames(command) {
  var first = true, names = [];
  command.split(/[\s"'`;|&()<>=]+/).forEach(function (word) {
    var name = base(word);
    if (word === '' || word[0] === '-' || name === '' || INTERPRETER.test(name)) { return; }
    if (first || word.indexOf('/') >= 0) { names.push(name); }
    first = false;
  });
  return names;
}

function hookNames(claudeDir, folders) {
  var files = [claudeDir + '/settings.json', claudeDir + '/settings.local.json'];
  folders.forEach(function (f) {
    files.push(f + '/.claude/settings.json', f + '/.claude/settings.local.json');
  });
  var cache = claudeDir + '/plugins/cache';
  (listing(cache) || []).forEach(function (market) {
    (listing(cache + '/' + market) || []).forEach(function (plugin) {
      (listing(cache + '/' + market + '/' + plugin) || []).forEach(function (version) {
        files.push([cache, market, plugin, version, 'hooks/hooks.json'].join('/'));
      });
    });
  });
  var names = {};
  function walk(node) {
    if (!node || typeof node !== 'object') { return; }
    if (typeof node.command === 'string') {
      var args = Array.isArray(node.args) ? ' ' + node.args.join(' ') : '';
      programNames(node.command + args).forEach(function (n) { names[n] = true; });
    }
    Object.keys(node).forEach(function (k) { walk(node[k]); });
  }
  files.forEach(function (f) { var j = readJSON(f); if (j) { walk(j.hooks); } });
  return names;
}

// The name a program goes by: its own, or for an interpreter that of the script it runs.
function scriptName(name, args) {
  if (!INTERPRETER.test(name)) { return name; }
  return programNames(args.replace(/^\S+\s*/, ''))[0] || name;
}

// ---------------------------------------------------------------- what is printed

function printable(text) {
  return text.replace(/[\u0000-\u001f\u007f-\u009f\u200e\u200f\u2028-\u202e\u2066-\u2069]/g, '?');
}

function tilde(text, home) {
  if (!home || home === '/') { return text; }
  var escaped = home.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  return text.replace(new RegExp(escaped + '(?=$|[/\\s"\':,;)])', 'g'), '~');
}

// Best effort: a credential without a telling name or prefix is not recognised.
function hide(command) {
  var name = '[A-Za-z0-9_.-]{0,64}(?:token|secret|passw|api[-_]?key|credential|auth)[A-Za-z0-9_.-]{0,64}';
  var value = '(?:(?:Bearer|Basic|Token)\\s+\\S+|"[^"]*"|\'[^\']*\'|\\S+)';
  return command
    .replace(/:\/\/[^\s\/]{1,512}@/g, '://***@')
    .replace(new RegExp('(' + name + '["\']?(?:=|:\\s*))' + value, 'gi'), '$1***')
    .replace(new RegExp('((?:^|\\s)--?' + name + '\\s+)(?!--)' + value, 'gi'), '$1***')
    .replace(/\b(Bearer)\s+\S+/gi, '$1 ***')
    .replace(/((?:^|\s)(?:-u|--user)(?:\s+|=)?)[^\s:]*:\S*/g, '$1***')
    .replace(/(^|[\s=:"'\/,])(?:sk-|ghp_|gho_|github_pat_|xoxb-|xoxp-|AKIA|eyJ)[^\s"']*/g, '$1***');
}

function shownCommand(args, home) {
  // The long tail is dropped first, so a very long command costs little to go through.
  var text = printable(tilde(hide(args.slice(0, 20000)), home));
  return text.length > COMMAND_CHARS ? text.slice(0, COMMAND_CHARS) + '…' : text;
}

// ---------------------------------------------------------------- facts and verdict

function kindOf(path, isAgent) {
  if (!path) { return UNKNOWN; }
  if (/^\/(System|usr|sbin|bin)\//.test(path)) { return 'system'; }
  if (isAgent) { return 'agent'; }
  var app = path.indexOf('.app/'), framework = path.indexOf('.framework/');
  return app >= 0 && (framework < 0 || app < framework) ? 'app' : 'other';
}

// CPU time that a process and everything below it used between the readings, in percent of
// one core. A process that started in between counts with all of its time.
function cpuBetween(pid, world) {
  var used = 0;
  [pid].concat(descendants(world.childrenLater, pid)).forEach(function (p) {
    var later = world.later[p], before = world.processes[p];
    if (!later) { return; }
    used += later.cpu - (before && before.start === later.start ? before.cpu : 0);
  });
  return world.window > 0 ? Math.max(0, Math.round(100 * used / world.window)) : null;
}

function factsOf(pid, world) {
  var p = world.processes[pid], open = world.files[pid] || {};
  // ps prints the name a program gives itself, which need not be its path.
  var path = (open.program && open.program.name) || world.paths[pid];
  var session = sessionOf(pid, world), record = session.record;
  var name = path ? base(path) : UNKNOWN;
  var output = open.out || {}, outputTime = output.type === 'REG' ? modified(output.name) : null;
  var parentSession = world.sessions && world.sessions.running[p.ppid];
  var twins = Object.keys(world.processes).map(function (k) { return world.processes[k]; })
    .filter(function (q) { return q.ppid === p.ppid && q.args === p.args; });
  return {
    pid: pid, name: name, path: path, args: p.args,
    kind: kindOf(path, world.agents[pid]),
    own: p.uid === world.uid,
    start: p.start,
    age: p.start === null ? null : world.now - p.start,
    ppid: p.ppid,
    pgid: p.pgid,
    leads: p.stat.indexOf('s') >= 0,
    launchd: world.launchd === null ? null : !!world.launchd[pid],
    folder: open.cwd && open.cwd.name,
    session: session.state, record: record,
    fromSession: !!parentSession,
    below: descendants(world.children, pid).length,
    cpu: cpuBetween(pid, world),
    output: output.name && output.name[0] === '/' ? output.name : output.type,
    outputAge: outputTime === null ? null : Math.max(0, Math.floor(world.now - outputTime)),
    twins: twins,
    hook: !!world.hooks[scriptName(name, p.args)],
    bashTool: p.args.indexOf('shell-snapshots/snapshot-') >= 0
  };
}

function verdictOf(f) {
  var twin = f.start !== null && f.age >= OLD_S && f.twins.some(function (q) {
    return q.pid !== f.pid && q.start !== null && Math.abs(q.start - f.start) <= TWIN_S &&
      f.age + (f.start - q.start) >= OLD_S;
  });
  if (f.fromSession && twin && !f.hook && !f.bashTool) { return ['duplicate', 'same-command-twice']; }

  var busy = f.cpu !== null && f.cpu >= BUSY_PCT;
  var wrote = f.outputAge !== null && f.outputAge < OLD_S;
  // A process that leads a terminal session and has no parent made itself a daemon.
  var stays = f.kind === 'app' || f.kind === 'agent' || f.launchd || (f.leads && f.ppid === 1);
  if (f.session === 'running') {
    if (busy) { return ['in-use', 'using-cpu']; }
    if (wrote) { return ['in-use', 'output-changed']; }
    if (f.fromSession && f.hook) { return ['in-use', 'waiting-hook']; }
    if (stays) { return ['cannot-tell', 'stays-by-design']; }
    return ['cannot-tell', 'idle-in-running-session'];
  }
  // From here on every line is a reason not to call it unused, until none is left.
  if (!f.own) { return ['cannot-tell', 'not-yours']; }
  if (f.session === 'none') { return ['cannot-tell', 'no-session-known']; }
  if (f.session !== 'not-running') { return ['cannot-tell', 'not-enough-known']; }
  if (stays) { return ['cannot-tell', 'stays-by-design']; }
  if (busy || wrote) { return ['cannot-tell', 'working-without-session']; }
  if (f.ppid !== 1) { return ['cannot-tell', 'parent-still-running']; }
  if (f.age !== null && f.age < OLD_S) { return ['cannot-tell', 'too-young']; }
  if (f.age === null || f.cpu === null || f.outputAge === null || f.launchd === null || f.kind === UNKNOWN) {
    return ['cannot-tell', 'not-enough-known'];
  }
  return ['no-longer-used', 'session-gone-and-idle'];
}

function block(pid, world) {
  var before = world.processes[pid], later = world.later[pid];
  if (!before || !later || before.start !== later.start) { return ['pid=' + pid, 'found=no']; }
  var f = factsOf(pid, world), v = verdictOf(f), record = f.record || {};
  function text(value) {
    return typeof value === 'string' && value !== '' ? printable(tilde(value, world.home)) : UNKNOWN;
  }
  function number(value) { return value === null ? UNKNOWN : String(value); }
  var parentPath = world.paths[f.ppid];
  return [
    'pid=' + pid,
    'found=yes',
    'name=' + text(f.name),
    'kind=' + f.kind,
    'own=' + (f.own ? 'yes' : 'no'),
    'started=' + (f.start === null ? UNKNOWN : localTime(f.start)),
    'age_s=' + number(f.age),
    'parent=' + f.ppid + ' ' + (parentPath ? text(base(parentPath)) : UNKNOWN),
    'group_leader=' + (f.pgid === pid ? 'self' : world.processes[f.pgid] ? f.pgid : 'gone'),
    'folder=' + text(f.folder),
    'command=' + (f.args === '' ? UNKNOWN : shownCommand(f.args, world.home)),
    'session=' + f.session,
    'session_folder=' + text(record.cwd),
    'session_name=' + text(record.name),
    'session_status=' + text(record.status),
    'below=' + f.below,
    'cpu_pct=' + number(f.cpu),
    'output=' + text(f.output),
    'output_age_s=' + number(f.outputAge),
    'same_command=' + f.twins.length,
    'hook_name=' + (f.hook ? 'yes' : 'no'),
    'verdict=' + v[0],
    'reason=' + v[1]
  ];
}

// ---------------------------------------------------------------- commands

function find(dir, name, self) {
  var processes = readProcesses(dir + '/first'), paths = readPaths(dir + '/paths');
  if (Object.keys(processes).length === 0) { $.exit(5); }
  var skip = {};
  if (self > 0) {
    [self].concat(ancestors(processes, self), descendants(childrenOf(processes), self))
      .forEach(function (p) { skip[p] = true; });
  }
  var found = Object.keys(processes).filter(function (pid) {
    return !skip[pid] &&
      ((paths[pid] ? base(paths[pid]) : '').indexOf(name) >= 0 || processes[pid].args.indexOf(name) >= 0);
  });
  if (found.length === 0) { $.exit(3); }
  out(found.map(function (pid) {
    var p = processes[pid];
    return [pid, p.ppid, p.start === null ? UNKNOWN : localTime(p.start),
            paths[pid] ? printable(base(paths[pid])) : UNKNOWN].join('\t');
  }).join('\n'));
}

function report(dir, uid, now, window, home, claudeDir, pids) {
  var processes = readProcesses(dir + '/first'), later = readProcesses(dir + '/second');
  if (Object.keys(processes).length === 0 || Object.keys(later).length === 0) { $.exit(5); }
  var sessions = readSessions(claudeDir, processes);
  var launchd = {}, agents = {}, launchctl = lines(dir + '/launchctl');
  launchctl.forEach(function (l) { var p = l.split('\t')[0]; if (/^\d+$/.test(p)) { launchd[p] = true; } });
  lines(dir + '/agents').forEach(function (p) { agents[p] = true; });
  var folders = sessions ? Object.keys(sessions.running).map(function (p) { return sessions.running[p].cwd; })
    .filter(function (f) { return typeof f === 'string'; }) : [];
  var world = {
    processes: processes, children: childrenOf(processes),
    later: later, childrenLater: childrenOf(later),
    paths: readPaths(dir + '/paths'), environ: readEnviron(dir + '/environ'),
    files: readFiles(dir + '/lsof'),
    launchd: launchctl.length === 0 ? null : launchd, agents: agents,
    sessions: sessions, hooks: hookNames(claudeDir, folders),
    uid: uid, now: now, home: home,
    window: window > 0 ? window : modified(dir + '/second') - modified(dir + '/first')
  };
  out(pids.map(function (pid) { return block(pid, world).join('\n'); }).join('\n\n'));
}

function run(argv) {
  if (argv[0] === 'find') { find(argv[1], argv[2], +argv[3]); return; }
  if (argv[0] === 'process') {
    report(argv[1], +argv[2], +argv[3], +argv[4], argv[5], argv[6], argv.slice(7).map(Number));
    return;
  }
  $.exit(64);
}
