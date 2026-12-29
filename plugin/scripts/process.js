// process.js — look up processes by name, and say what is known about one process.
// Used by res-diag.sh find and res-diag.sh process, which collect the input files.
//
// Runs under the JavaScript engine that ships with macOS:
//   osascript -l JavaScript process.js find DIR NAME SELF HOME
//   osascript -l JavaScript process.js related DIR PID...   the pids whose files to read
//   osascript -l JavaScript process.js process DIR UID NOW WINDOW HOME CLAUDE_DIR PID...
//
// DIR holds what res-diag.sh read:
//   first, second   two readings of: pid ppid pgid uid stat lstart time args (UTC)
//   paths           pid, ppid, cpu, rss, path of the program; tab separated
//   environ         pid TAB "read" when the environment could be read, and
//                   pid TAB NAME=value for the two names this script uses
//   lsof            the open files of the related pids, in the field format of lsof
//   launchctl       launchctl list;   agents   pids started from ~/Library/LaunchAgents
// SELF is the pid of the calling script, or 0. WINDOW is the number of seconds between
// the two readings, or 0 to take it from the times the two files were written.
//
// The verdict rules are in verdictOf. Two things hold for all of them: a fact that could
// not be read never makes a program "no longer used", and everything that is not clearly
// one of the first three verdicts is "cannot-tell". So a fact has three values: yes, no and
// not known (null).
//
// Nothing here writes a file, ends a process or sends an Apple event.

ObjC.import('Foundation');
ObjC.import('stdlib');

var UNKNOWN = 'unknown';
var OLD_S = 600;        // how long a program or its output must be quiet or running
var TWIN_S = 60;        // two copies started this close together were started as one act
var BUSY_PCT = 1;       // of one core, with everything below it
var COMMAND_CHARS = 300;
var LOOKED_AT = 4000;   // how much of a text is searched for credentials and can be printed
var RELATED_MAX = 200;   // how many processes have their files read; the rest are not known
var BELOW_SHOWN = 5;
var INTERPRETER = /^(sh|bash|zsh|dash|ksh|fish|env|exec|nohup|cd|run|python[0-9.]*|node|ruby|perl|osascript|uv|uvx|npx|bun|deno)$/i;
var SCRIPT = /\/|\.(py|js|mjs|cjs|ts|sh|bash|zsh|rb|pl|swift|R)$/;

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

function exists(path) { return $.NSFileManager.defaultManager.fileExistsAtPath(path); }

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

// pid → { cwd, out, program: {type, name}, written, connected }. The first txt entry is the
// program itself; the later ones are what it loaded. written: the regular files that are
// open for writing. connected: something another program can reach it through or that it
// waits on: an internet socket, a pipe, or a socket in this Mac that still has another end.
// lsof prints ->(none) for one whose other end is gone.
function readFiles(path) {
  var found = {}, p = null, slot = null, type = '', access = '', fd = '';
  lines(path).forEach(function (line) {
    var key = line[0], value = line.slice(1);
    if (key === 'p') { p = found[value] = { connected: false, written: [] }; slot = null; return; }
    if (p === null) { return; }
    if (key === 'f') {
      fd = value; access = ''; type = '';
      slot = { cwd: 'cwd', '1': 'out', txt: 'program' }[value] || null;
      if (slot && p[slot]) { slot = null; }
      if (slot) { p[slot] = {}; }
    } else if (key === 'a') {
      access = value;
    } else if (key === 't') {
      type = value;
      if (slot) { p[slot].type = value; }
      if (/^(IPv4|IPv6|PIPE|FIFO)$/.test(value)) { p.connected = true; }
    } else if (key === 'n') {
      if (slot) { p[slot].name = unescapeName(value); }
      if (type === 'unix' && value !== '->(none)') { p.connected = true; }
      if (type === 'REG' && /^[0-9]/.test(fd) && (fd === '1' || access === 'w' || access === 'u')) {
        p.written.push(unescapeName(value));
      }
    }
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
// that pid runs and started at the recorded time. unsure: something here could not be
// understood, so a session that is not in running may still be running.
function readSessions(claudeDir, processes, later) {
  var names = listing(claudeDir + '/sessions');
  if (names === null) { return null; }
  var sessions = { running: {}, unsure: false };
  names.filter(function (name) { return /\.json$/.test(name); }).forEach(function (name) {
    var m = /^(\d+)\.json$/.exec(name);
    if (!m) { sessions.unsure = true; return; }
    // A session can start while this is measured: then only the second reading has it.
    var p = processes[m[1]] || later[m[1]];
    if (!p) { return; }
    var record = readJSON(claudeDir + '/sessions/' + name);
    var start = record && record.procStart ? utc(record.procStart) : null;
    if (start === null || p.start === null || typeof record.sessionId !== 'string') { sessions.unsure = true; return; }
    if (start === p.start) { sessions.running[p.pid] = record; return; }
    // A minute off is not another process, and whole quarters of an hour within a day are
    // the same start in another time zone.
    var off = Math.abs(start - p.start);
    if (off <= 60 || (off % 900 === 0 && off <= 14 * 3600)) { sessions.unsure = true; }
  });
  // This tool is run from a session. Not one record that fits means the records changed.
  if (Object.keys(sessions.running).length === 0) { sessions.unsure = true; }
  return sessions;
}

// A background session can be waiting without a process of its own. A record of one that
// cannot be understood may be this one; a folder without a record is not.
function waitingJob(claudeDir, id) {
  return (listing(claudeDir + '/jobs') || []).some(function (name) {
    var path = claudeDir + '/jobs/' + name + '/state.json';
    if (!exists(path)) { return false; }
    var job = readJSON(path);
    if (!job || typeof job.sessionId !== 'string') { return true; }
    return (job.sessionId === id || job.resumeSessionId === id) && !/^(done|stopped|failed)$/.test(job.state);
  });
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
  var claude = world.processes[e.claude] || world.later[e.claude], self = world.processes[pid];
  if (claude && claude.start !== null && self.start !== null && claude.start <= self.start) {
    return { state: 'running', record: (sessions && sessions.running[e.claude]) || null };
  }
  if (!sessions || sessions.unsure || !e.id || waitingJob(world.claudeDir, e.id)) { return { state: UNKNOWN }; }
  return { state: 'not-running' };
}

function base(path) { return path.replace(/^.*\//, ''); }

// The names of the programs that a command line starts, interpreters left out: the first
// word that is not an option, and every word that is a path or a script.
function programNames(command) {
  var first = true, names = [];
  command.split(/[\s"'`;|&()<>=]+/).forEach(function (word) {
    var name = base(word);
    if (word === '' || word[0] === '-' || name === '' || INTERPRETER.test(name)) { return; }
    if (first || SCRIPT.test(word)) { names.push({ name: name, script: SCRIPT.test(word) }); }
    first = false;
  });
  return names;
}

// names: the programs that the hook configuration starts. sure: every file that is there
// could be understood; if not, a program that is not in names may still be a hook.
function readHooks(claudeDir, folders) {
  var hooks = { names: {}, sure: true };
  function walk(node) {
    if (!node || typeof node !== 'object') { return; }
    if (typeof node.command === 'string') {
      var args = Array.isArray(node.args) ? ' ' + node.args.join(' ') : '';
      programNames(node.command + args).forEach(function (n) { hooks.names[n.name] = true; });
    }
    Object.keys(node).forEach(function (k) { walk(node[k]); });
  }
  // root: the folder of a plugin, whose manifest may name files instead of holding the hooks.
  function read(path, root) {
    if (!exists(path)) { return; }
    var j = readJSON(path);
    if (!j || typeof j !== 'object') { hooks.sure = false; return; }
    try {
      [].concat(j.hooks === undefined ? [] : j.hooks).forEach(function (h) {
        if (h && typeof h === 'object') { walk(h); return; }
        var file = typeof h === 'string' && root ? root + '/' + h.replace('${CLAUDE_PLUGIN_ROOT}/', '') : null;
        var named = file && readJSON(file);
        if (!named || typeof named !== 'object') { hooks.sure = false; return; }
        walk(named);
      });
    } catch (e) { hooks.sure = false; }
  }
  [claudeDir].concat(folders.map(function (f) { return f + '/.claude'; })).forEach(function (d) {
    read(d + '/settings.json', null);
    read(d + '/settings.local.json', null);
  });
  var cache = claudeDir + '/plugins/cache';
  (listing(cache) || []).forEach(function (market) {
    (listing(cache + '/' + market) || []).forEach(function (plugin) {
      (listing(cache + '/' + market + '/' + plugin) || []).forEach(function (version) {
        var root = [cache, market, plugin, version].join('/');
        read(root + '/hooks/hooks.json', null);
        read(root + '/.claude-plugin/plugin.json', root);
      });
    });
  });
  return hooks;
}

// The name a program goes by: its own, or for an interpreter that of the script it runs.
function scriptName(name, args) {
  if (!INTERPRETER.test(name)) { return name; }
  var names = programNames(args.replace(/^\S+\s*/, ''));
  var script = names.filter(function (n) { return n.script; })[0] || names[0];
  return script ? script.name : name;
}

// ---------------------------------------------------------------- what is printed

// Control characters, and characters that a person does not see but a model may read.
function printable(text) {
  return text
    .replace(/[\u0000-\u001f\u007f-\u009f\u00ad\u061c\u200b-\u200f\u2028-\u202e\u2060-\u206f\ufeff]/g, '?')
    .replace(/\udb40[\udc00-\udfff]/g, '?');
}

function tilde(text, home) {
  if (!home || home === '/') { return text; }
  var escaped = home.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  return text.replace(new RegExp(escaped + '(?![A-Za-z0-9._-])', 'g'), '~');
}

// Best effort: a credential without a telling name or prefix is not recognised, and ps does
// not show where an argument with a space in it ends.
//
// VALUE is what a shell takes as one word: quoted, escaped and bare pieces next to each
// other. A quote that is not closed counts as a bare character.
var VALUE = '(?:\\[[^\\]]{0,2000}\\]|\\\\"(?:(?!\\\\").)*\\\\"|"(?:\\\\.|[^"\\\\])*"|\'[^\']*\'|\\\\.|[^\\s"\'\\\\]|["\'\\\\])+';
var SCHEME = '(?:(?:Bearer|Basic|Token|Digest|ApiKey|Negotiate|OAuth)\\s+(?!-))?';
var LONG = '[A-Za-z0-9_.-]{0,64}(?:token(?!iz)|secret|passw|passphrase|passcode|api[-_]?key|access[-_]?key|private[-_]?key|credential|auth(?!or(?!iz))|cookie)[A-Za-z0-9_.-]{0,64}';
var SHORT = '(?:pass|pwd|pw)[0-9]{0,3}';
var IS = '\\]?(?:\\\\?["\'])?\\s*(?::=|=>|==?|:)\\s*';
var COOKIES = new RegExp('(\\s-[aBfgGiIjJklLMnNOpqRsSvVZ0-9#]*b\\s*)' + VALUE + '(?:\\s+[A-Za-z0-9_.-]+=' + VALUE + ')*', 'g');
var RULES = [
  [/-----BEGIN.*?(?:-----END[^-]*-----|$)/g, '***'],
  // A password can have a slash or an @ in it: with a colon before the first slash everything
  // up to the last @ goes, a port and a path included. Then user information without a colon.
  [/(:\/\/)[^\s"'\/]*:[^\s"']*@/g, '$1***@'],
  [/(:\/\/)[^\s"'\/?#]*@/g, '$1***@'],
  // Several cookies after an equals sign.
  [new RegExp('(cookie["\']?\\s*=\\s*)(?=[^\\s;]*;\\s*[A-Za-z0-9_.-]+=)(?:=\\\\?"[^"]*"|=\'[^\']*\'|(?!\\s-{1,2}[A-Za-z]|\\shttps?:|["\']).)+', 'gi'), '$1***'],
  // A header value goes on to the next option, address or quote; a quote after = is part of it.
  [new RegExp('((?:authorization|cookie)["\']?\\s*:\\s*)(?:=\\\\?"[^"]*"|=\'[^\']*\'|(?!\\s-{1,2}[A-Za-z]|\\shttps?:|["\']).)+', 'gi'), '$1***'],
  [new RegExp('(' + LONG + IS + ')' + SCHEME + VALUE, 'gi'), '$1***'],
  [new RegExp('((?:^|[^A-Za-z0-9])' + SHORT + IS + ')' + VALUE, 'gi'), '$1***'],
  [new RegExp('([a-z0-9](?:Pass|Pwd)' + IS + ')' + VALUE, 'g'), '$1***'],
  [new RegExp('((?:^|[\\s"\'])--?(?:' + LONG + '|(?:[A-Za-z0-9_.-]{0,63}[_.-])?' + SHORT + ')\\s+)(?!--[a-z][a-z-]*(?:[\\s=]|$))' + SCHEME + VALUE, 'gi'), '$1***'],
  [new RegExp('(\\bBearer\\s+)' + VALUE, 'gi'), '$1***'],
  [new RegExp('((?:^|\\s)(?:-[A-Za-z]*[uU]|--user|--proxy-user)(?:\\s+|=)?)(' + VALUE + ')', 'g'),
    function (all, option, value, at, text) { // docker run -u 1000:1000 names a user, not a password
      var ids = /^\d*:\d*$/.test(value) && /(-u|--user)[\s=]*$/.test(option) && /\b(docker|podman|nerdctl|container)\b/.test(text);
      return value.indexOf(':') >= 0 && !ids ? option + '***' : all;
    }],
  [new RegExp('(\\b(?:sshpass|(?:docker|podman)\\b.{0,200}?\\slogin)\\b.{0,200}?\\s-p\\s*)' + VALUE, 'g'), '$1***'],
  [new RegExp('(\\b(?:mysql|mariadb)\\w*\\b.*?\\s-p)(?=\\S)' + VALUE, 'g'), '$1***'],
  // Every -b after curl; before the b only options that take no value, so -ojob is not one.
  [/\bcurl\b.*/, function (rest) { return rest.replace(COOKIES, '$1***'); }],
  [new RegExp('(\\bredis-cli\\b.*?\\s-a\\s*)' + VALUE, 'g'), '$1***'],
  [/(^|[^A-Za-z0-9_-])(?:sk-|gh[opusr]_|github_pat_|glpat-|xox[abeprs]-|(?:npm_|hf_|AKIA|ASIA)(?=[A-Za-z0-9]{8})|(?:AIza|eyJ)(?=[A-Za-z0-9_-]{8}))[^\s"'\\]*/g, '$1***']
];
function hide(text) {
  return RULES.reduce(function (t, rule) { return t.replace(rule[0], rule[1]); }, text);
}

function shown(text, home) { return printable(tilde(hide(text.slice(0, LOOKED_AT)), home)); }

// The name to print for a program: the last part of its path. A program can give itself
// another name, with its arguments in it: those are hidden like a command before the folders
// are dropped, and only from the part before the first option.
function programName(path) {
  if (!path) { return null; }
  var clean = hide(path.slice(0, LOOKED_AT));
  if (clean[0] !== '/') { return clean; }
  var option = clean.search(/\s--?[A-Za-z]/), end = option < 0 ? clean.length : option;
  return base(clean.slice(0, end)) + clean.slice(end);
}

// A command of the Bash tool stands in the eval of a long line that sets the shell up.
function toolCommand(args) {
  var at = args.indexOf(' eval ');
  if (!isBashTool(args) || at < 0) { return null; }
  return args.slice(at + 6)
    .replace(/\s*(?:<\s*\/dev\/null\s*)?&&\s*pwd -P >\|[^|]*$/, '')
    .replace(/'"'"'|'\\''/g, "'")
    .replace(/^'|'$/g, '');
}
function isBashTool(args) { return args.indexOf('shell-snapshots/snapshot-') >= 0; }

function shownCommand(args, home) {
  var tool = toolCommand(args);
  // The long tail is dropped first, so a very long command costs little to go through. ps
  // writes a line break as \012 and a tab as \011.
  var text = (tool === null ? args : tool).slice(0, LOOKED_AT).replace(/\\01[125]/g, ' ');
  text = (tool === null ? '' : 'Bash tool: ') + shown(text, home);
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

// The process and everything below it, in both readings. used: CPU time between them, those
// that ended up elsewhere or started in between included. changed: a program below started,
// ended or moved away, so something is going on even if it used little.
function between(pid, world) {
  var before = [pid].concat(descendants(world.children, pid));
  var after = [pid].concat(descendants(world.childrenLater, pid));
  var used = 0, changed = false, seen = {};
  function same(p) { return world.processes[p] && world.later[p] && world.processes[p].start === world.later[p].start; }
  before.forEach(function (p) {
    seen[p] = true;
    if (!same(p)) { changed = true; return; }
    if (after.indexOf(p) < 0) { changed = true; }
    used += world.later[p].cpu - world.processes[p].cpu;
  });
  after.forEach(function (p) {
    if (seen[p] && same(p)) { return; }
    changed = true;
    used += world.later[p].cpu - (same(p) ? world.processes[p].cpu : 0);
  });
  return { pct: world.window > 0 ? Math.max(0, Math.round(1000 * used / world.window) / 10) : null,
           any: used > 0.004, changed: changed };
}

// What the process and everything below it have open. age: seconds since the last change of a
// file that one of them has open for writing, or null. allFiles: the standard output of every
// one of them is a file. connected: null when the files of one of them could not be read.
function openOf(pids, world) {
  var ages = [], files = 0, connected = false, unread = false;
  pids.forEach(function (p) {
    var open = world.files[p], out = (open && open.out) || {};
    if (!open) { unread = true; return; }
    if (open.connected) { connected = true; }
    if (out.type === 'REG' && modified(out.name) !== null) { files++; }
    open.written.forEach(function (name) {
      var time = modified(name);
      if (time !== null) { ages.push(Math.max(0, Math.floor(world.now - time))); }
    });
  });
  return { age: ages.length > 0 ? Math.min.apply(null, ages) : null,
           allFiles: files === pids.length,
           connected: connected ? true : unread ? null : false };
}

// stopped: one of them was told to stop and waits to be continued. stuck: one of them was
// waiting for the system in both readings, which ends by itself or never.
function haltOf(pids, world) {
  function state(list, p) { return list[p] ? list[p].stat[0] : ''; }
  if (pids.some(function (p) { return state(world.processes, p) === 'T' || state(world.later, p) === 'T'; })) { return 'stopped'; }
  if (pids.some(function (p) { return state(world.processes, p) === 'U' && state(world.later, p) === 'U'; })) { return 'stuck'; }
  return 'no';
}

function twinsOf(p, processes, later) { // same parent, same command, still there
  return Object.keys(processes).map(function (k) { return processes[k]; }).filter(function (q) {
    return q.ppid === p.ppid && q.args === p.args && (!later || (later[q.pid] && later[q.pid].start === q.start));
  });
}

function factsOf(pid, world) {
  var p = world.processes[pid], open = world.files[pid] || {};
  // ps prints the name a program gives itself, which need not be its path.
  var file = (open.program && open.program.name) || null, path = file || world.paths[pid];
  var session = sessionOf(pid, world), name = (file ? base(file) : programName(path)) || UNKNOWN;
  var output = open.out || {}, below = descendants(world.children, pid);
  var hook = !!world.hooks.names[scriptName(path ? base(path) : '', p.args)];
  function folder(q) { var o = world.files[q]; return (o && o.cwd && o.cwd.name) || null; }
  return {
    pid: pid, name: name, args: p.args,
    kind: kindOf(path, world.agents[pid]),
    own: p.uid === world.uid,
    start: p.start,
    age: p.start === null ? null : world.now - p.start,
    ppid: p.ppid,
    pgid: p.pgid,
    leads: p.stat.indexOf('s') >= 0,
    launchd: world.launchd === null ? null : !!world.launchd[pid],
    folder: folder(pid),
    session: session.state, record: session.record,
    fromSession: !!(world.sessions && world.sessions.running[p.ppid]),
    below: below,
    halt: haltOf([pid].concat(below), world),
    work: between(pid, world),
    output: output.name && output.name[0] === '/' ? output.name : output.type,
    open: openOf([pid].concat(below), world),
    twins: twinsOf(p, world.processes, world.later),
    folderOf: folder,
    programOf: function (q) { var o = world.files[q]; return (o && o.program && o.program.name) || world.paths[q]; },
    hook: hook ? true : world.hooks.sure ? false : null,
    bashTool: isBashTool(p.args)
  };
}

function verdictOf(f) {
  var twin = f.start !== null && f.age >= OLD_S && f.folder !== null && f.twins.some(function (q) {
    return q.pid !== f.pid && q.start !== null && Math.abs(q.start - f.start) <= TWIN_S &&
      f.age + (f.start - q.start) >= OLD_S && f.folderOf(q.pid) === f.folder &&
      f.programOf(q.pid) === f.programOf(f.pid);
  });
  var busy = f.work.pct !== null && f.work.pct >= BUSY_PCT;
  var wrote = f.open.age !== null && f.open.age < OLD_S;
  if (f.session === 'running') {
    if (busy) { return ['in-use', 'using-cpu']; }
    if (f.work.changed) { return ['in-use', 'below-changed']; }
    if (wrote) { return ['in-use', 'output-changed']; }
    if (f.fromSession && f.hook) { return ['in-use', 'waiting-hook']; }
    if (f.fromSession && twin && f.halt === 'no' && f.hook === false && !f.bashTool) { return ['duplicate', 'same-command-twice']; }
  }
  // From here on every line is a reason not to call it unused, until none is left.
  if (!f.own) { return ['cannot-tell', 'not-yours']; }
  // A process that leads a terminal session and has no parent made itself a daemon.
  if (f.kind === 'app' || f.launchd || (f.leads && f.ppid === 1)) {
    return ['cannot-tell', 'stays-by-design'];
  }
  if (f.halt !== 'no') { return ['cannot-tell', 'stopped-or-stuck']; }
  if (f.session === 'running') { return ['cannot-tell', 'idle-in-running-session']; }
  if (f.session === 'none') { return ['cannot-tell', 'no-session-known']; }
  if (f.session !== 'not-running') { return ['cannot-tell', 'not-enough-known']; }
  if (f.work.any || f.work.changed || wrote) { return ['cannot-tell', 'working-without-session']; }
  if (f.ppid !== 1) { return ['cannot-tell', 'parent-still-running']; }
  if (f.age !== null && f.age < OLD_S) { return ['cannot-tell', 'too-young']; }
  if (f.open.connected) { return ['cannot-tell', 'has-connection']; }
  if (f.age === null || f.work.pct === null || !f.open.allFiles || f.launchd === null ||
      f.kind === UNKNOWN) {
    return ['cannot-tell', 'not-enough-known'];
  }
  return ['no-longer-used', 'session-gone-and-idle'];
}

function block(pid, world) {
  var before = world.processes[pid], later = world.later[pid];
  if (!before || !later || before.start !== later.start) { return ['pid=' + pid, 'found=no']; }
  var f = factsOf(pid, world), v = verdictOf(f), record = f.record || {};
  function text(value) {
    return typeof value === 'string' && value !== '' ? shown(value, world.home) : UNKNOWN;
  }
  function number(value) { return value === null ? UNKNOWN : String(value); }
  function known(value) { return value === null ? UNKNOWN : value ? 'yes' : 'no'; }
  function named(p) { return p + ' ' + text(programName(world.paths[p])); }
  var list = f.below.slice(0, BELOW_SHOWN).map(named).join(', ') + (f.below.length > BELOW_SHOWN ? ', …' : '');
  return [
    'pid=' + pid,
    'found=yes',
    'name=' + text(f.name),
    'kind=' + f.kind,
    'own=' + (f.own ? 'yes' : 'no'),
    'started=' + (f.start === null ? UNKNOWN : localTime(f.start)),
    'age_s=' + number(f.age),
    'parent=' + named(f.ppid),
    'group_leader=' + (f.pgid === pid ? 'self' : world.processes[f.pgid] ? f.pgid : 'gone'),
    'folder=' + text(f.folder),
    'command=' + (f.args === '' ? UNKNOWN : shownCommand(f.args, world.home)),
    'session=' + f.session,
    'session_folder=' + text(record.cwd),
    'session_name=' + text(record.name),
    'session_status=' + text(record.status),
    'halted=' + f.halt,
    'below=' + f.below.length,
    'below_list=' + (list || 'none'),
    'below_changed=' + (f.work.changed ? 'yes' : 'no'),
    'cpu_pct=' + number(f.work.pct),
    'output=' + text(f.output),
    'output_age_s=' + number(f.open.age),
    'connection=' + known(f.open.connected),
    'same_command=' + f.twins.length,
    'hook_name=' + known(f.hook),
    'launchd=' + known(f.launchd),
    'verdict=' + v[0],
    'reason=' + v[1]
  ];
}

// ---------------------------------------------------------------- commands

function find(dir, name, self, home) {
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
            shown(programName(paths[pid]) || UNKNOWN, home)].join('\t');
  }).join('\n'));
}

// The pids whose open files matter for these: themselves, what is below them, and the other
// copies of the same command.
function related(dir, pids) {
  var processes = readProcesses(dir + '/first'), children = childrenOf(processes), all = [];
  function add(p) { if (all.indexOf(p) < 0) { all.push(p); } }
  pids.forEach(add);
  pids.filter(function (p) { return processes[p]; }).forEach(function (p) {
    descendants(children, p).forEach(add);
    if (processes[p].ppid !== 1) { twinsOf(processes[p], processes, null).forEach(function (q) { add(q.pid); }); }
  });
  out(all.slice(0, RELATED_MAX).join(','));
}

function report(dir, uid, now, window, home, claudeDir, pids) {
  var processes = readProcesses(dir + '/first'), later = readProcesses(dir + '/second');
  if (Object.keys(processes).length === 0 || Object.keys(later).length === 0) { $.exit(5); }
  var sessions = readSessions(claudeDir, processes, later);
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
    sessions: sessions, hooks: readHooks(claudeDir, folders), claudeDir: claudeDir,
    uid: uid, now: now, home: home,
    window: window > 0 ? window : modified(dir + '/second') - modified(dir + '/first')
  };
  out(pids.map(function (pid) { return block(pid, world).join('\n'); }).join('\n\n'));
}

function run(argv) {
  if (argv[0] === 'find') { find(argv[1], argv[2], +argv[3], argv[4]); return; }
  if (argv[0] === 'related') { related(argv[1], argv.slice(2).map(Number)); return; }
  if (argv[0] === 'process') {
    report(argv[1], +argv[2], +argv[3], +argv[4], argv[5], argv[6], argv.slice(7).map(Number));
    return;
  }
  $.exit(64);
}
