// commands.ts - the slash commands of the dashboard (/reviewer, /auto-push, /stop, ...).
// Settings and run control go through the pawl CLI (AC_CLI), so the dashboard and the terminal
// commands always behave the same and write the same files.
import { spawnSync } from 'node:child_process';
import { statSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { STATE_ROOT, readText, sendToClaude, sessionOf } from './state.js';

export const TAB_IDS = ['claude', 'checks', 'review', 'push', 'watchdog', 'notes'] as const;
export type CmdTab = (typeof TAB_IDS)[number];

export interface CmdContext {
	session?: string; // the run shown in the dashboard (none in the session picker)
	alive: boolean;
	reviewer?: string; // effective settings of that run
	autoPush?: boolean;
}

export type CmdResult =
	| { kind: 'flash'; text: string; tone?: 'ok' | 'bad' | 'warn' }
	| { kind: 'output'; title: string; lines: string[]; tone?: 'ok' | 'bad' }
	| { kind: 'confirm'; prompt: string; run: () => CmdResult }
	| { kind: 'tab'; tab: CmdTab }
	| { kind: 'reload'; text: string } // settings changed: re-read the session meta
	| { kind: 'quit' }
	| { kind: 'pick' }
	| { kind: 'open'; session: string }
	| { kind: 'attach'; session: string }
	| { kind: 'run'; args: string[]; then?: string }; // run the CLI in the full terminal, then come back

export interface Command {
	name: string;
	aliases?: string[];
	args?: string; // usage after the name
	summary: string;
	needsSession?: boolean;
	// suggestions for the first argument (and later ones, by position)
	argHints?: (args: string[], ctx: CmdContext) => Hint[];
	run: (args: string[], raw: string, ctx: CmdContext) => CmdResult;
}

export interface Hint {
	value: string;
	note?: string;
}

// ---------------------------------------------------------------------------------------------------
// running the CLI
// ---------------------------------------------------------------------------------------------------
export function cli(args: string[], timeout = 60_000): { ok: boolean; out: string } {
	const bin = process.env.AC_CLI;
	if (!bin) return { ok: false, out: 'AC_CLI is not set: start the dashboard with "pawl ui".' };
	const r = spawnSync('bash', [bin, ...args], {
		encoding: 'utf8',
		timeout,
		env: { ...process.env, NO_COLOR: '1' },
		stdio: ['ignore', 'pipe', 'pipe'],
	});
	const out = `${r.stdout ?? ''}${r.stderr ?? ''}`.trimEnd();
	return { ok: r.status === 0, out: out || (r.error ? String(r.error.message) : '') };
}

function cliResult(args: string[], title: string, okKind: 'flash' | 'output' | 'reload' = 'flash'): CmdResult {
	const r = cli(args);
	const lines = r.out.split('\n');
	if (!r.ok) {
		if (lines.length <= 1) return { kind: 'flash', text: r.out.replace(/^Error: /, '') || `${title} failed.`, tone: 'bad' };
		return { kind: 'output', title, lines, tone: 'bad' };
	}
	if (okKind === 'output' || lines.length > 2) return { kind: 'output', title, lines, tone: 'ok' };
	if (okKind === 'reload') return { kind: 'reload', text: lines.join('  ') };
	return { kind: 'flash', text: lines.join('  '), tone: 'ok' };
}

// ---------------------------------------------------------------------------------------------------
// parsing
// ---------------------------------------------------------------------------------------------------
// Splits a command line like a shell would for simple cases: spaces separate, "..." and '...' group.
export function tokenize(s: string): string[] {
	const out: string[] = [];
	let cur = '';
	let quote: string | null = null;
	let has = false;
	for (const ch of s) {
		if (quote) {
			if (ch === quote) quote = null;
			else cur += ch;
		} else if (ch === '"' || ch === "'") {
			quote = ch;
			has = true;
		} else if (/\s/.test(ch)) {
			if (has || cur) out.push(cur);
			cur = '';
			has = false;
		} else {
			cur += ch;
			has = true;
		}
	}
	if (has || cur) out.push(cur);
	return out;
}

export interface Parsed {
	name: string; // without the slash, lower case
	args: string[];
	rest: string; // everything after the name, untouched
}

export function parseLine(line: string): Parsed | undefined {
	const m = line.trim().match(/^\/(\S*)\s*([\s\S]*)$/);
	if (!m) return undefined;
	return { name: m[1].toLowerCase(), args: tokenize(m[2]), rest: m[2] };
}

const REVIEWER_HINTS: Hint[] = [
	{ value: 'agy', note: 'Gemini (Antigravity CLI)' },
	{ value: 'codex', note: 'OpenAI Codex CLI' },
	{ value: 'claude', note: 'a separate code review by Claude Code' },
	{ value: 'agy,codex', note: 'both, agy first' },
	{ value: 'codex,agy', note: 'both, codex first' },
	{ value: 'none', note: 'no second reviewer' },
	{ value: '1', note: 'set slot 1: /reviewer 1 agy' },
	{ value: '2', note: 'set slot 2: /reviewer 2 codex' },
];

// ---------------------------------------------------------------------------------------------------
// the commands
// ---------------------------------------------------------------------------------------------------
const needRun = (ctx: CmdContext): CmdResult | undefined => {
	if (!ctx.session) return { kind: 'flash', text: 'No run open. Pick one, or start one with /start --plan docs/PLAN.md', tone: 'warn' };
	return undefined;
};
const needAlive = (ctx: CmdContext): CmdResult | undefined => {
	const r = needRun(ctx);
	if (r) return r;
	if (!ctx.alive) return { kind: 'flash', text: 'This run has ended (start a new one with /start).', tone: 'warn' };
	return undefined;
};

export const COMMANDS: Command[] = [
	{
		name: 'help',
		aliases: ['?'],
		args: '[command]',
		summary: 'List the commands and keys',
		argHints: () => COMMANDS.map(c => ({ value: c.name, note: c.summary })),
		run: args => ({ kind: 'output', title: 'Help', lines: helpLines(args[0]) }),
	},
	{
		name: 'reviewer',
		aliases: ['reviewers'],
		args: '[slot] <agy|codex|claude|none|list>',
		summary: 'Set the second reviewers (e.g. /reviewer agy,codex  /reviewer 2 codex)',
		argHints: (args) => {
			if (args.length >= 2 && /^\d+$/.test(args[0])) {
				return [
					{ value: 'agy', note: 'Gemini' },
					{ value: 'codex', note: 'OpenAI Codex' },
					{ value: 'claude', note: 'Claude Code review' },
					{ value: 'none', note: 'clear this slot' },
				];
			}
			return REVIEWER_HINTS;
		},
		run: (args, _raw, ctx) => {
			if (args.length === 0) {
				return {
					kind: 'flash',
					text: ctx.session
						? `Reviewer: ${ctx.reviewer ?? '?'}. Change it with /reviewer agy, /reviewer agy,codex, /reviewer 2 codex or /reviewer none`
						: 'Usage: /reviewer agy | codex | agy,codex | none | <slot> <name>',
				};
			}
			return cliResult(['set', 'reviewer', ...args, ...scope(ctx)], 'Reviewer', 'reload');
		},
	},
	{
		name: 'auto-push',
		aliases: ['autopush', 'push'],
		args: '[on|off]',
		summary: 'Push + wait for CI after checks and review pass (never --force, never main)',
		argHints: () => [
			{ value: 'on', note: 'push after checks and review pass' },
			{ value: 'off', note: 'never push' },
		],
		run: (args, _raw, ctx) => {
			let v = args[0]?.toLowerCase();
			if (!v || v === 'toggle') {
				if (!ctx.session) return { kind: 'flash', text: 'Usage: /auto-push on|off' };
				v = ctx.autoPush ? 'off' : 'on';
			}
			return cliResult(['set', 'auto-push', v, ...scope(ctx)], 'Auto-push', 'reload');
		},
	},
	{
		name: 'stop',
		args: '[now|after-milestone]',
		summary: 'Stop the run now, or after Claude finished and committed the current milestone',
		needsSession: true,
		argHints: () => [
			{ value: 'now', note: 'stop right away (default)' },
			{ value: 'after-milestone', note: 'finish + commit the current milestone, then end' },
		],
		run: (args, _raw, ctx) => {
			const r = needAlive(ctx);
			if (r) return r;
			const s = ctx.session as string;
			const a = (args[0] ?? 'now').toLowerCase().replace(/^--/, '');
			if (/^(after|after-milestone|milestone|finish)$/.test(a)) return cliResult(['stop', s, '--after-milestone'], 'Stop after milestone', 'output');
			if (a !== 'now') return { kind: 'flash', text: 'Usage: /stop [now|after-milestone]', tone: 'warn' };
			return {
				kind: 'confirm',
				prompt: `Stop ${s} right away? Claude is interrupted, uncommitted changes stay in the working tree.`,
				run: () => cliResult(['stop', s], 'Stop', 'output'),
			};
		},
	},
	{
		name: 'allow',
		args: '[list]',
		summary: 'Allow the test/check-config changes the run is waiting on (list: only show them)',
		needsSession: true,
		argHints: () => [
			{ value: 'list', note: 'show what is waiting, allow nothing' },
		],
		run: (args, _raw, ctx) => {
			const r = needRun(ctx);
			if (r) return r;
			const s = ctx.session as string;
			const a = (args[0] ?? '').toLowerCase().replace(/^--/, '');
			if (a === 'list') return cliResult(['allow-protected', s, '--list'], 'Protected changes', 'output');
			if (a) return { kind: 'flash', text: 'Usage: /allow [list]', tone: 'warn' };
			return {
				kind: 'confirm',
				prompt: `Allow the protected changes in ${s} (tests, check configs)? See them first with /allow list.`,
				run: () => cliResult(['allow-protected', s], 'Allow', 'output'),
			};
		},
	},
	{
		name: 'goal',
		args: '[condition]',
		summary: 'Show the run\'s goal, or give it a new /goal (replaces the current one)',
		run: (_args, raw, ctx) => {
			const text = raw.trim();
			if (!text) {
				const n = needRun(ctx);
				if (n) return n;
				const file = join(STATE_ROOT, ctx.session as string, 'prompt.txt');
				const goal = readText(file).replace(/^\/goal\s+/, '').trim();
				if (!goal) return { kind: 'flash', text: 'No goal recorded for this run.', tone: 'warn' };
				const at = statSync(file).mtime;
				return {
					kind: 'output',
					title: 'Goal',
					lines: [
						goal,
						'',
						`Set ${at.toLocaleString()}. Claude Code clears a goal once it is met: //goal shows Claude's own view of it.`,
						'Change it with: /goal <new condition>',
					],
				};
			}
			const r = needAlive(ctx);
			if (r) return r;
			if (!sendToClaude(ctx.session as string, `/goal ${text}`)) return { kind: 'flash', text: 'Could not send (session gone?).', tone: 'bad' };
			try {
				writeFileSync(join(STATE_ROOT, ctx.session as string, 'prompt.txt'), `/goal ${text}\n`);
			} catch {
				// only used for the status bar
			}
			return { kind: 'reload', text: 'New goal sent to Claude.' };
		},
	},
	{
		name: 'send',
		args: '<text>',
		summary: 'Send text to Claude as typed, e.g. /send /compact (plain text needs no /send)',
		run: (_args, raw, ctx) => {
			const r = needAlive(ctx);
			if (r) return r;
			if (!raw.trim()) return { kind: 'flash', text: 'Usage: /send <text>', tone: 'warn' };
			return sendToClaude(ctx.session as string, raw.trim())
				? { kind: 'flash', text: 'Sent to Claude.', tone: 'ok' }
				: { kind: 'flash', text: 'Could not send (session gone?).', tone: 'bad' };
		},
	},
	{
		name: 'attach',
		summary: 'Attach to the tmux session for full control (Ctrl+Q comes back)',
		run: (_a, _r, ctx) => needAlive(ctx) ?? { kind: 'attach', session: ctx.session as string },
	},
	{
		name: 'tab',
		args: '<claude|checks|review|push|watchdog|notes>',
		summary: 'Show a tab (also: Tab / Shift+Tab, ←/→ on an empty line)',
		argHints: () => TAB_IDS.map(t => ({ value: t })),
		run: args => {
			const t = (args[0] ?? '').toLowerCase();
			const hit = TAB_IDS.find(x => x === t) ?? TAB_IDS.find(x => t && x.startsWith(t));
			if (!hit) return { kind: 'flash', text: `Usage: /tab ${TAB_IDS.join('|')}`, tone: 'warn' };
			return { kind: 'tab', tab: hit };
		},
	},
	{
		name: 'status',
		summary: 'Status of all runs (pawl status)',
		run: () => cliResult(['status'], 'Status', 'output'),
	},
	{
		name: 'settings',
		aliases: ['config'],
		summary: 'Show the settings files and values (pawl config)',
		run: () => cliResult(['config'], 'Settings', 'output'),
	},
	{
		name: 'sessions',
		aliases: ['runs'],
		summary: 'Pick another run',
		run: () => ({ kind: 'pick' }),
	},
	{
		name: 'open',
		args: '<name>',
		summary: 'Open a run by name',
		run: args => (args[0] ? { kind: 'open', session: sessionOf(args[0]) } : { kind: 'flash', text: 'Usage: /open <name>', tone: 'warn' }),
	},
	{
		name: 'start',
		args: '[repo] --plan docs/PLAN.md | --goal "…" [--reviewer agy,codex] [--push]',
		summary: 'Start a run (repo defaults to the folder the dashboard was opened in)',
		argHints: args => {
			const used = new Set(args);
			return [
				{ value: '--plan', note: 'docs/PLAN.md' },
				{ value: '--goal', note: '"condition"' },
				{ value: '--reviewer', note: 'agy | codex | agy,codex | none' },
				{ value: '--push', note: 'push + CI after checks and review' },
				{ value: '--trust', note: 'answer Claude Code\'s folder trust question with yes' },
				{ value: '--name', note: 'session name' },
			].filter(h => !used.has(h.value));
		},
		run: args => {
			if (args.length === 0) return { kind: 'flash', text: 'Usage: /start [repo] --plan docs/PLAN.md  or  /start --goal "…"', tone: 'warn' };
			const r = cli(['start', ...args], 30_000);
			const m = r.out.match(/^Started: ((?:pawl|ac)-\S+)/m);
			if (r.ok && m) return { kind: 'open', session: m[1] };
			return { kind: 'output', title: 'Start', lines: r.out.split('\n'), tone: r.ok ? 'ok' : 'bad' };
		},
	},
	{
		name: 'init',
		args: '<dir> ["idea"] [--template] [--start|--no-start]',
		summary: 'Set up a new project, plan it with Claude, then start the run (asks; runs in the full terminal)',
		run: args => (args[0] ? { kind: 'run', args: ['init', ...args] } : { kind: 'flash', text: 'Usage: /init <dir> ["idea"] [--template] [--start|--no-start]', tone: 'warn' }),
	},
	{
		name: 'doctor',
		summary: 'Check the requirements (tmux, claude, gh, agy, codex, node …)',
		run: () => cliResult(['doctor'], 'Doctor', 'output'),
	},
	{
		name: 'quit',
		aliases: ['exit', 'q'],
		summary: 'Leave the dashboard (the run keeps going)',
		run: () => ({ kind: 'quit' }),
	},
];

// With a run open, settings go to that run (and become the repo default); in the picker, to the global default.
function scope(ctx: CmdContext): string[] {
	return ctx.session ? ['--session', ctx.session] : ['--global'];
}

export function findCommand(name: string): Command | undefined {
	const n = name.toLowerCase();
	return COMMANDS.find(c => c.name === n || c.aliases?.includes(n));
}

export function helpLines(topic?: string): string[] {
	if (topic) {
		const c = findCommand(topic.replace(/^\//, ''));
		if (!c) return [`Unknown command: ${topic}`];
		return [
			`/${c.name}${c.args ? ` ${c.args}` : ''}`,
			`  ${c.summary}`,
			...(c.aliases?.length ? [`  aliases: ${c.aliases.map(a => `/${a}`).join(' ')}`] : []),
		];
	}
	const w = Math.max(...COMMANDS.map(c => c.name.length + (c.args ? c.args.length + 1 : 0)));
	return [
		'Type a message and press Enter to send it to Claude. Commands start with /:',
		'',
		...COMMANDS.map(c => `  /${`${c.name}${c.args ? ` ${c.args}` : ''}`.padEnd(Math.min(w, 44))}  ${c.summary}`),
		'',
		'Claude Code’s own slash commands: start them with // (//compact sends /compact) or use /send.',
		'',
		'Keys: Tab / Shift+Tab next/previous tab (completes a command while the menu is open)',
		'      ←/→ switch tabs on an empty line · ↑↓ PgUp/PgDn scroll · End follow',
		'      Esc clear the line / close this view · Ctrl+C clear the line, then quit',
	];
}

// ---------------------------------------------------------------------------------------------------
// autocomplete
// ---------------------------------------------------------------------------------------------------
export interface Suggestion {
	label: string; // what the menu shows
	note?: string;
	insert: string; // the whole new input line when accepted
	runnable: boolean; // Enter may run it right away (no required argument)
}

export function suggestions(line: string, ctx: CmdContext): Suggestion[] {
	if (!line.startsWith('/') || line.startsWith('//')) return [];
	const sp = line.indexOf(' ');
	if (sp === -1) {
		const typed = line.slice(1).toLowerCase();
		const hits = COMMANDS.filter(c => c.name.startsWith(typed) || c.aliases?.some(a => a.startsWith(typed) && typed.length > 0));
		// prefix matches first, then commands that merely contain the text
		const more = typed
			? COMMANDS.filter(c => !hits.includes(c) && c.name.includes(typed))
			: [];
		return [...hits, ...more].map(c => ({
			label: `/${c.name}${c.args ? ` ${c.args}` : ''}`,
			note: c.summary,
			insert: `/${c.name}${c.args ? ' ' : ''}`,
			runnable: !c.args || /^\[/.test(c.args),
		}));
	}
	const cmd = findCommand(line.slice(1, sp));
	if (!cmd?.argHints) return [];
	const afterName = line.slice(sp + 1);
	const words = afterName.split(' ');
	const current = words[words.length - 1];
	const before = words.slice(0, -1).filter(Boolean);
	const prefix = line.slice(0, line.length - current.length);
	return cmd
		.argHints([...before, current], ctx)
		.filter(h => h.value.toLowerCase().startsWith(current.toLowerCase()) && h.value !== current)
		.map(h => ({ label: h.value, note: h.note, insert: `${prefix}${h.value}`, runnable: true }));
}

// True when the word being typed is already one of the hints for that position (e.g. "/reviewer agy"):
// Enter then runs the line as typed instead of the first longer hint ("agy,codex").
export function argIsComplete(line: string, ctx: CmdContext): boolean {
	const sp = line.indexOf(' ');
	if (!line.startsWith('/') || line.startsWith('//') || sp === -1) return false;
	const cmd = findCommand(line.slice(1, sp));
	if (!cmd?.argHints) return false;
	const words = line.slice(sp + 1).split(' ');
	const current = words[words.length - 1];
	if (!current) return false;
	const before = words.slice(0, -1).filter(Boolean);
	return cmd.argHints([...before, current], ctx).some(h => h.value.toLowerCase() === current.toLowerCase());
}

// ---------------------------------------------------------------------------------------------------
// one line from the prompt
// ---------------------------------------------------------------------------------------------------
export function execute(line: string, ctx: CmdContext): CmdResult {
	const text = line.trim();
	if (!text) return { kind: 'flash', text: '' };
	if (text.startsWith('//')) {
		// a Claude Code slash command, passed through as typed (minus the extra slash)
		return findCommand('send')!.run([], text.slice(1), ctx);
	}
	const p = parseLine(text);
	if (!p) {
		const r = needAlive(ctx);
		if (r) return r;
		return sendToClaude(ctx.session as string, text)
			? { kind: 'flash', text: 'Sent to Claude.', tone: 'ok' }
			: { kind: 'flash', text: 'Could not send (session gone?).', tone: 'bad' };
	}
	if (!p.name) return { kind: 'output', title: 'Help', lines: helpLines() };
	let cmd = findCommand(p.name);
	if (!cmd) {
		// an unambiguous prefix works too: /rev agy, /auto off
		const hits = COMMANDS.filter(c => c.name.startsWith(p.name));
		if (hits.length === 1) cmd = hits[0];
	}
	if (!cmd) {
		return {
			kind: 'flash',
			text: `Unknown command /${p.name}. /help lists them; to send it to Claude Code type //${p.name}${p.rest ? ` ${p.rest}` : ''}`,
			tone: 'warn',
		};
	}
	if (cmd.needsSession) {
		const r = needRun(ctx);
		if (r) return r;
	}
	return cmd.run(p.args, p.rest, ctx);
}
