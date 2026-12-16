// pawl ui - a terminal dashboard for pawl runs.
// Started by "pawl ui [name]" (which sets AC_HOME, AC_LIB and AC_CLI). Read-only towards the hook's
// counters and logs. What it does to a run: show its tmux pane, type the messages you enter, run the
// slash commands (settings and stop go through the pawl CLI), attach, and, while no terminal is
// attached, fit the tmux window to the panel.
import React from 'react';
import { render, renderToString } from 'ink';
import { spawn, spawnSync } from 'node:child_process';
import { Dashboard } from './Dashboard.js';
import { fittedSessions, type ExitAction } from './exit.js';
import { SessionPicker } from './SessionPicker.js';
import { TABS, type TabId } from './ui/tabs.js';
import { useTermSize } from './useTermSize.js';
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { execute } from './commands.js';
import { STATE_ROOT, setPawlVersion, listSessions, loadMeta, readStatus, releaseClaudeSize, sessionOf, sessionTarget, tmuxSessions } from './state.js';

// The repo's VERSION file (two levels up from both src/main.tsx and dist/pawl-ui.mjs), so a release
// only bumps that file and never needs a rebuild of dist/.
const VERSION = (() => {
	try {
		return readFileSync(new URL('../../VERSION', import.meta.url), 'utf8').trim();
	} catch {
		return 'unknown';
	}
})();
setPawlVersion(VERSION);

// Look for a newer pawl release in the background (the CLI does it at most once a day and respects
// UPDATE_CHECK=0); the status bar shows the result from ~/.pawl/update-check.
function refreshUpdateCheck(): void {
	const cli = process.env.AC_CLI;
	if (!cli) return;
	try {
		spawn('bash', [cli, 'update-check', '--quiet'], { stdio: 'ignore', detached: true }).unref();
	} catch {
		/* offline or no bash: no notice */
	}
}

const HELP = `pawl ui [name] [options]

Opens a dashboard for an pawl run: status bar (checks, reviewers, push/CI, watchdog, blocks),
tabs for the live Claude pane and the logs, and a prompt. Without a name it opens the only running
run, or a list of runs.

Type a message and press Enter to send it to Claude. Commands start with / (a menu completes them):
  /reviewer agy,codex   /reviewer 2 codex   /reviewer none     set the second reviewers
  /auto-push on|off                                        push + CI after checks and review
  /stop  /stop after-milestone   /goal [condition]   /send /compact   /attach
  /start --plan docs/PLAN.md   /init <dir>   /sessions   /status   /settings   /doctor   /help   /quit

Options:
  --tab <claude|checks|review|push|watchdog|notes>   tab to start on
  --exec "/command"              run one slash command against the run and print the result
  --once [--cols N] [--rows N]   print one frame and exit (no keyboard, for scripts and tests)
  --status                       print the status as plain text and exit
  --version, --help

Keys: Tab / Shift+Tab switch tabs (complete in the menu), ←/→ on an empty line too, ↑↓ PgUp/PgDn scroll
      (↑↓ Enter Esc go to Claude while it shows a dialog),
      End follow, Esc clear / close, Ctrl+P/N history, Ctrl+C clear the line, then quit`;

interface Args {
	session?: string;
	tab: TabId;
	once: boolean;
	status: boolean;
	cols?: number;
	rows?: number;
	exec?: string;
}

function parseArgs(argv: string[]): Args {
	const a: Args = { tab: 'claude', once: false, status: false };
	for (let i = 0; i < argv.length; i++) {
		const v = argv[i];
		const next = () => {
			const n = argv[++i];
			if (n === undefined) fail(`${v} requires a value`);
			return n;
		};
		if (v === '--help' || v === '-h') {
			console.log(HELP);
			process.exit(0);
		} else if (v === '--version') {
			console.log(VERSION);
			process.exit(0);
		} else if (v === '--once') a.once = true;
		else if (v === '--status') a.status = true;
		else if (v === '--tab') {
			const t = next();
			if (!TABS.some(x => x.id === t)) fail(`unknown tab: ${t}`);
			a.tab = t as TabId;
		} else if (v === '--exec') a.exec = next();
		else if (v === '--cols') a.cols = Number(next());
		else if (v === '--rows') a.rows = Number(next());
		else if (v.startsWith('-')) fail(`unknown option: ${v}`);
		else if (!a.session) a.session = sessionOf(v);
		else fail(`unexpected argument: ${v}`);
	}
	return a;
}

function fail(msg: string): never {
	console.error(`Error: ${msg}`);
	process.exit(1);
}

function defaultSession(): string | undefined {
	const running = tmuxSessions();
	if (running.length === 1) return running[0];
	if (running.length === 0) {
		const all = listSessions();
		if (all.length === 1) return all[0].name;
	}
	return undefined;
}

function plainStatus(session: string): string {
	const meta = loadMeta(session);
	const s = readStatus(meta, tmuxSessions().includes(session));
	const rv = s.review.reviewers.map(r => `${r.name}=${r.verdict}`).join(' ');
	return [
		`session:  ${session} (${s.alive ? 'running' : 'ended'})`,
		`repo:     ${meta.repo ?? '?'}${s.git.branch ? ` [${s.git.branch}]` : ''}${s.git.commits !== undefined ? `, ${s.git.commits} commits since start` : ''}`,
		`goal:     ${meta.goal ?? '-'}`,
		`checks:   ${s.verify.state}${s.verify.failedSteps ? ` (${s.verify.failedSteps})` : ''}`,
		`review:   ${s.review.state}${rv ? ` ${rv}` : ''}`,
		`push:     ${s.push.state}${s.push.ci ? ` ci=${s.push.ci}` : ''}`,
		`watchdog: ${s.watchdog ? 'on' : 'off'}`,
		`stop:     ${s.stopRequested ? 'after milestone requested' : 'no'}`,
		`blocks:   ${s.hookBlocks}/${meta.maxHookBlocks} checks, ${s.reviewBlocks}/${meta.maxReviewBlocks} review`,
	].join('\n');
}

// One interactive screen: the picker or a dashboard. Resolves with what to do next.
function Screen({ session, tab, onNext }: { session?: string; tab: TabId; onNext: (n: ExitAction) => void }) {
	const { cols, rows } = useTermSize();
	if (!session) return <SessionPicker onExit={onNext} />;
	return <Dashboard session={session} cols={cols} rows={rows} initialTab={tab} onExit={onNext} />;
}

const ALT_ON = '\u001B[?1049h\u001B[H';
const ALT_OFF = '\u001B[?1049l';

function giveBackSizes() {
	for (const s of fittedSessions) releaseClaudeSize(s);
	fittedSessions.clear();
}

async function interactive(args: Args) {
	refreshUpdateCheck();
	if (!process.stdin.isTTY || !process.stdout.isTTY) fail('the UI needs a terminal (use --once or --status in scripts).');
	let session = args.session ?? defaultSession();
	let tab = args.tab;
	for (const sig of ['SIGHUP', 'SIGTERM'] as const) process.on(sig, () => process.exit(0));
	process.on('exit', () => {
		giveBackSizes();
		process.stdout.write(ALT_OFF);
	});
	for (;;) {
		let next: ExitAction = { kind: 'quit' };
		process.stdout.write(ALT_ON);
		// (incrementalRendering left off: it left stale rows behind when switching tabs in tests)
		const app = render(<Screen session={session} tab={tab} onNext={n => (next = n)} />, {
			exitOnCtrlC: false,
		});
		await app.waitUntilExit();
		process.stdout.write(ALT_OFF);
		const n = next as ExitAction;
		if (n.kind === 'quit') break;
		if (n.kind === 'pick') {
			session = undefined;
			continue;
		}
		if (n.kind === 'open') {
			session = n.session;
			tab = 'claude';
			continue;
		}
		giveBackSizes();
		if (n.kind === 'run') {
			// an interactive CLI command (e.g. /init with its planning session) in the full terminal
			// a run started by it (/init, then "start now?") is written to AC_UI_OPEN and opened right away
			const cli = process.env.AC_CLI;
			const dir = mkdtempSync(join(tmpdir(), 'pawl-ui-'));
			const openFile = join(dir, 'open');
			if (cli) spawnSync('bash', [cli, ...n.args], { stdio: 'inherit', env: { ...process.env, AC_UI_OPEN: openFile } });
			const started = existsSync(openFile) ? readFileSync(openFile, 'utf8').trim() : '';
			rmSync(dir, { recursive: true, force: true });
			if (started) {
				session = started;
				tab = 'claude';
				continue;
			}
			process.stdout.write('\nPress Enter to go back to the dashboard… ');
			spawnSync('bash', ['-c', 'read -r _'], { stdio: 'inherit' });
			session = n.session;
			continue;
		}
		// attach: give the window size back so tmux sizes it for this terminal, then come back.
		// Inside tmux, switch this client over instead (the UI keeps running in its own pane).
		if (process.env.TMUX) spawnSync('tmux', ['switch-client', '-t', sessionTarget(n.session)], { stdio: 'inherit' });
		else if (process.env.AC_CLI) spawnSync('bash', [process.env.AC_CLI, 'attach', n.session], { stdio: 'inherit' }); // sets up Ctrl+Q
		else spawnSync('tmux', ['attach', '-t', sessionTarget(n.session)], { stdio: 'inherit' });
		session = n.session;
		tab = 'claude';
	}
}

function execOnce(line: string, session: string | undefined): number {
	let s = session;
	if (s && !existsSync(join(STATE_ROOT, s)) && !tmuxSessions().includes(s)) fail(`no run named ${s}.`);
	const alive = s ? tmuxSessions().includes(s) : false;
	const meta = s ? loadMeta(s) : undefined;
	let r = execute(line, { session: s, alive, reviewer: meta?.reviewer, autoPush: meta?.autoPush });
	if (r.kind === 'confirm') r = r.run(); // a typed --exec is the confirmation
	switch (r.kind) {
		case 'flash':
		case 'reload':
			if (r.text) console.log(r.text);
			return r.kind === 'flash' && r.tone === 'bad' ? 1 : 0;
		case 'output':
			console.log(r.lines.join('\n'));
			return r.tone === 'bad' ? 1 : 0;
		case 'tab':
			console.log(`tab: ${r.tab}`);
			return 0;
		case 'open':
			console.log(`open: ${r.session}`);
			return 0;
		case 'quit':
		case 'pick':
			return 0;
		default:
			console.error(`/${line.replace(/^\//, '').split(' ')[0]} needs the interactive dashboard.`);
			return 1;
	}
}

const args = parseArgs(process.argv.slice(2));
if (args.exec !== undefined) {
	const code = execOnce(args.exec, args.session ?? defaultSession());
	// sendToClaude presses Enter after a short pause: let that happen before exiting
	await new Promise(r => setTimeout(r, 700));
	process.exit(code);
} else if (args.status || args.once) {
	const session = args.session ?? defaultSession();
	if (!session) fail('several or no sessions found, please give a name.');
	if (args.status) console.log(plainStatus(session));
	else {
		const cols = args.cols || process.stdout.columns || 100;
		const rows = args.rows || process.stdout.rows || 30;
		console.log(renderToString(<Dashboard session={session} cols={cols} rows={rows} interactive={false} initialTab={args.tab} />, { columns: cols }));
	}
} else {
	await interactive(args);
}
