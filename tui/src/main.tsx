// auto-claude ui - a terminal dashboard for auto-claude runs.
// Started by "auto-claude ui [name]" (which sets AC_HOME and AC_LIB). Read-only towards the hook state;
// the only things it does to a session are: show its tmux pane, type a message you enter ("i"),
// attach ("a") and, while no terminal is attached, fit the tmux window to the panel.
import React, { useState } from 'react';
import { render, renderToString, useApp } from 'ink';
import { spawnSync } from 'node:child_process';
import {
	Dashboard,
	SessionPicker,
	TABS,
	fittedSessions,
	useTermSize,
	type ExitAction,
	type TabId,
} from './App.js';
import { listSessions, loadMeta, readStatus, releaseClaudeSize, sessionOf, tmuxSessions } from './state.js';

const VERSION = '0.1.0';

const HELP = `auto-claude ui [name] [options]

Opens a dashboard for an auto-claude session: status bar (checks, reviewers, push/CI, watchdog,
blocks) and tabs for the live Claude pane and the logs. Without a name it opens the only running
session, or a session picker.

Options:
  --tab <claude|checks|review|push|watchdog|notes>   tab to start on
  --once [--cols N] [--rows N]   print one frame and exit (no keyboard, for scripts and tests)
  --status                       print the status as plain text and exit
  --version, --help

Keys: 1-6 / Tab switch tabs, ↑↓ PgUp/PgDn g/G scroll, i type a message for Claude,
      a attach to the tmux session (detach with Ctrl+B, D to come back), s sessions, q quit`;

interface Args {
	session?: string;
	tab: TabId;
	once: boolean;
	status: boolean;
	cols?: number;
	rows?: number;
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
		} else if (v === '--cols') a.cols = Number(next());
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
		`checks:   ${s.verify.state}${s.verify.failedSteps ? ` (${s.verify.failedSteps})` : ''}`,
		`review:   ${s.review.state}${rv ? ` ${rv}` : ''}`,
		`push:     ${s.push.state}${s.push.ci ? ` ci=${s.push.ci}` : ''}`,
		`watchdog: ${s.watchdog ? 'on' : 'off'}`,
		`stop:     ${s.stopRequested ? 'after milestone requested' : 'no'}`,
		`blocks:   ${s.hookBlocks}/${meta.maxHookBlocks} checks, ${s.reviewBlocks}/${meta.maxReviewBlocks} review`,
	].join('\n');
}

// One interactive screen: the picker or a dashboard. Resolves with what to do next.
type Next = ExitAction | { kind: 'open'; session: string } | { kind: 'pick' };

function Screen({ session, tab, onNext }: { session?: string; tab: TabId; onNext: (n: Next) => void }) {
	const { cols, rows } = useTermSize();
	const { exit } = useApp();
	const [picked] = useState(session);
	if (!picked) {
		return (
			<SessionPicker
				onPick={s => {
					onNext({ kind: 'open', session: s });
					exit();
				}}
				onQuit={() => {
					onNext({ kind: 'quit' });
					exit();
				}}
			/>
		);
	}
	return <Dashboard session={picked} cols={cols} rows={rows} initialTab={tab} onExit={onNext} />;
}

const ALT_ON = '\u001B[?1049h\u001B[H';
const ALT_OFF = '\u001B[?1049l';

function giveBackSizes() {
	for (const s of fittedSessions) releaseClaudeSize(s);
	fittedSessions.clear();
}

async function interactive(args: Args) {
	if (!process.stdin.isTTY || !process.stdout.isTTY) fail('the UI needs a terminal (use --once or --status in scripts).');
	let session = args.session ?? defaultSession();
	let tab = args.tab;
	for (const sig of ['SIGHUP', 'SIGTERM'] as const) process.on(sig, () => process.exit(0));
	process.on('exit', () => {
		giveBackSizes();
		process.stdout.write(ALT_OFF);
	});
	for (;;) {
		let next: Next = { kind: 'quit' };
		process.stdout.write(ALT_ON);
		// (incrementalRendering left off: it left stale rows behind when switching tabs in tests)
		const app = render(<Screen session={session} tab={tab} onNext={n => (next = n)} />, {
			exitOnCtrlC: true,
		});
		await app.waitUntilExit();
		process.stdout.write(ALT_OFF);
		const n = next as Next;
		if (n.kind === 'quit') break;
		if (n.kind === 'pick') {
			session = undefined;
			continue;
		}
		if (n.kind === 'open') {
			session = n.session;
			continue;
		}
		// attach: give the window size back so tmux sizes it for this terminal, then come back
		giveBackSizes();
		// Inside tmux, switch this client over instead (the UI keeps running in its own pane).
		if (process.env.TMUX) spawnSync('tmux', ['switch-client', '-t', n.session], { stdio: 'inherit' });
		else spawnSync('tmux', ['attach', '-t', n.session], { stdio: 'inherit' });
		session = n.session;
		tab = 'claude';
	}
}

const args = parseArgs(process.argv.slice(2));
if (args.status || args.once) {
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
