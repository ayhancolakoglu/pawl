import React, { useEffect, useMemo, useRef, useState } from 'react';
import { Box, Text, useApp, useStdout, type Key } from 'ink';
import type { CmdContext, CmdResult } from './commands.js';
import { CommandMenu, PromptBox, useCommandLine } from './prompt.js';
import { createHash } from 'node:crypto';
import {
	capturePane,
	clientsAttached,
	fitClaude,
	listSessions,
	loadMeta,
	logFiles,
	looksLikePrompt,
	readStatus,
	readText,
	releaseClaudeSize,
	repoName,
	sendKeyToClaude,
	stripAnsi,
	tmuxSessions,
	type SessionInfo,
	type SessionMeta,
	type Status,
} from './state.js';

import { ACCENT } from './prompt.js';
export { ACCENT };

// What the app asks main.tsx to do after it unmounts.
export type ExitAction =
	| { kind: 'quit' }
	| { kind: 'attach'; session: string }
	| { kind: 'pick' }
	| { kind: 'open'; session: string }
	| { kind: 'run'; args: string[]; session?: string };

// Sessions whose tmux window size the UI changed (main.tsx gives it back on exit and before attach).
export const fittedSessions = new Set<string>();

// ---------------------------------------------------------------------------------------------------
// formatting
// ---------------------------------------------------------------------------------------------------
function hhmm(d?: Date): string {
	if (!d) return '';
	return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
}

export function ago(d?: Date, now = Date.now()): string {
	if (!d) return '';
	const s = Math.max(0, Math.round((now - d.getTime()) / 1000));
	if (s < 60) return `${s}s`;
	if (s < 3600) return `${Math.floor(s / 60)}m`;
	if (s < 86400) return `${Math.floor(s / 3600)}h ${Math.floor((s % 3600) / 60)}m`;
	return `${Math.floor(s / 86400)}d`;
}

type Tone = 'ok' | 'bad' | 'warn' | 'busy' | 'off';
const toneColor: Record<Tone, string> = { ok: 'green', bad: 'red', warn: 'yellow', busy: 'cyan', off: 'gray' };
const toneIcon: Record<Tone, string> = { ok: '✓', bad: '✗', warn: '!', busy: '◐', off: '○' };

function Badge({ tone, label }: { tone: Tone; label: string }) {
	return (
		<Text color={toneColor[tone]}>
			{toneIcon[tone]} {label}
		</Text>
	);
}

function Field({ name, children }: { name: string; children: React.ReactNode }) {
	return (
		<Box marginRight={3} flexShrink={0}>
			<Text dimColor>{`${name} `}</Text>
			{children}
		</Box>
	);
}

// ---------------------------------------------------------------------------------------------------
// status bar
// ---------------------------------------------------------------------------------------------------
interface Activity {
	changedAt: number;
	prompt: boolean;
}

function claudeTone(status: Status, activity: Activity, now: number): [Tone, string] {
	const rs = status.runState;
	if (!status.alive) {
		if (rs?.state === 'crashed') return ['bad', `crashed${rs.detail ? ` (${rs.detail})` : ''}`];
		if (rs?.state === 'stopped') return ['off', 'stopped'];
		return ['off', 'session ended'];
	}
	if (rs?.state === 'crashed') return ['bad', `crashed${rs.detail ? ` (${rs.detail})` : ''}`];
	if (rs?.state === 'limit') return ['warn', `usage limit${rs.detail ? `, ${rs.detail}` : ''}`];
	if (activity.prompt) return ['warn', rs?.state === 'waiting' && rs.detail ? `waiting for you: ${rs.detail}` : 'waiting for input?'];
	const idle = now - activity.changedAt;
	if (idle < 15_000) return ['busy', 'working'];
	if (rs?.state === 'finished') return ['ok', `looks finished (${rs.detail ?? 'checks passed'})`];
	return ['warn', `idle ${ago(new Date(activity.changedAt), now)}`];
}

function verifyBadge(status: Status): [Tone, string] {
	const v = status.verify;
	switch (v.state) {
		case 'passed':
			return ['ok', `passed ${hhmm(v.at)}`];
		case 'failed':
			if (v.failedSteps?.split(' ').includes('protected-files'))
				return ['bad', `failed (${v.failedSteps}) ${hhmm(v.at)} · waiting for you: /allow list`];
			return ['bad', `failed${v.failedSteps ? ` (${v.failedSteps})` : ''} ${hhmm(v.at)}`];
		case 'running':
			return ['busy', 'running…'];
		case 'aborted':
			return ['warn', `${v.failedSteps === 'hook timeout' ? 'aborted (hook timeout), not counted' : 'incomplete'} ${hhmm(v.at)}`];
		default:
			return ['off', 'not run yet'];
	}
}

function reviewTone(state: string): Tone {
	switch (state) {
		case 'ok':
		case 'nodiff':
		case 'OK':
			return 'ok';
		case 'issues':
		case 'ISSUES':
			return 'warn';
		case 'failed':
		case 'FAILED':
			return 'bad';
		case 'running':
			return 'busy';
		default:
			return 'off';
	}
}

function ReviewField({ status, meta }: { status: Status; meta: SessionMeta }) {
	const r = status.review;
	if (r.state === 'off') return <Badge tone="off" label="off" />;
	if (r.state === 'none') return <Badge tone="off" label={`${meta.reviewer}: not run yet`} />;
	if (r.state === 'running') return <Badge tone="busy" label={`${meta.reviewer} running…`} />;
	if (r.state === 'nodiff') return <Badge tone="ok" label="no diff" />;
	return (
		<Box>
			{r.reviewers.map((rv, i) => (
				<Box key={rv.name} marginRight={i < r.reviewers.length - 1 ? 1 : 0}>
					<Text color={toneColor[rv.verdict === 'SKIPPED' ? 'off' : reviewTone(rv.verdict)]}>
						{rv.name.split(' ')[0]} {rv.verdict === 'SKIPPED' ? 'skipped' : rv.verdict}
					</Text>
				</Box>
			))}
			<Text dimColor> {hhmm(r.at)}</Text>
		</Box>
	);
}

function pushBadge(status: Status): [Tone, string] {
	const p = status.push;
	const ci = p.ci === 'ok' ? ', CI ✓' : p.ci === 'failed' ? ', CI ✗' : p.ci === 'pending' ? ', CI still running (not confirmed)' : '';
	switch (p.state) {
		case 'off':
			return ['off', 'off'];
		case 'none':
			return ['off', 'not yet'];
		case 'running':
			return ['busy', 'push/CI running…'];
		case 'pushed':
			return [p.ci === 'failed' ? 'bad' : p.ci === 'pending' ? 'warn' : 'ok', `pushed${ci} ${hhmm(p.at)}`];
		case 'nothing':
			return ['ok', `up to date${ci}`];
		case 'skipped':
			return ['warn', `skipped (${p.note ?? 'main'})`];
		default:
			return ['bad', `failed${ci} ${hhmm(p.at)}`];
	}
}

function StatusBar({ meta, status, activity, now, width }: { meta: SessionMeta; status: Status; activity: Activity; now: number; width: number }) {
	const [ct, cl] = claudeTone(status, activity, now);
	const [vt, vl] = verifyBadge(status);
	const [pt, pl] = pushBadge(status);
	const g = status.git;
	const hookTone: Tone = status.hookBlocks >= meta.maxHookBlocks ? 'bad' : status.hookBlocks > 0 ? 'warn' : 'ok';
	return (
		<Box flexDirection="column" borderStyle="round" borderColor={ACCENT} paddingX={1} width={width}>
			<Box height={1} overflow="hidden">
				<Text bold color={ACCENT}>
					✻ pawl
				</Text>
				<Text> {meta.session}</Text>
				<Text dimColor>{'  ·  '}</Text>
				<Text bold>{repoName(meta)}</Text>
				{g.branch ? <Text color="cyan">{` (${g.branch})`}</Text> : null}
				{g.commits !== undefined ? <Text dimColor>{`  ·  ${g.commits} commit${g.commits === 1 ? '' : 's'} since start`}</Text> : null}
				{g.dirty ? <Text dimColor>{`  ·  ${g.dirty} changed`}</Text> : null}
			</Box>
			<Box height={1} overflow="hidden">
				<Box marginRight={1} flexShrink={0}>
					<Text dimColor>goal</Text>
				</Box>
				<Text wrap="truncate-end">{meta.goal ?? '—'}</Text>
			</Box>
			<Box height={1} overflow="hidden">
				<Field name="Claude">
					<Badge tone={ct} label={cl} />
				</Field>
				<Field name="Checks">
					<Badge tone={vt} label={vl} />
				</Field>
				<Field name="Review">
					<ReviewField status={status} meta={meta} />
				</Field>
			</Box>
			<Box height={1} overflow="hidden">
				<Field name="Push">
					<Badge tone={pt} label={pl} />
				</Field>
				<Field name="Watchdog">
					<Badge tone={status.watchdog ? 'ok' : status.alive ? 'bad' : 'off'} label={status.watchdog ? 'on' : 'off'} />
				</Field>
				<Field name="Blocks">
					<Text color={toneColor[hookTone]}>
						{status.hookBlocks}/{meta.maxHookBlocks}
					</Text>
					<Text dimColor> checks · </Text>
					<Text color={status.reviewBlocks > 0 ? 'yellow' : undefined}>
						{status.reviewBlocks}/{meta.maxReviewBlocks}
					</Text>
					<Text dimColor> review</Text>
				</Field>
				{status.stopRequested ? <Text color="yellow">■ stop after milestone requested</Text> : null}
			</Box>
		</Box>
	);
}

// ---------------------------------------------------------------------------------------------------
// tabs and the scrollable view
// ---------------------------------------------------------------------------------------------------
export const TABS = [
	{ id: 'claude', label: 'Claude' },
	{ id: 'checks', label: 'Checks' },
	{ id: 'review', label: 'Review' },
	{ id: 'push', label: 'Push/CI' },
	{ id: 'watchdog', label: 'Watchdog' },
	{ id: 'notes', label: 'Notes' },
] as const;
export type TabId = (typeof TABS)[number]['id'];

function tabTone(id: TabId, status: Status): Tone | undefined {
	if (id === 'checks') return verifyBadge(status)[0];
	if (id === 'review') return status.review.state === 'off' ? undefined : reviewTone(status.review.state);
	if (id === 'push') return status.push.state === 'off' ? undefined : pushBadge(status)[0];
	return undefined;
}

function TabBar({ tab, status }: { tab: TabId; status: Status }) {
	return (
		<Box paddingX={1}>
			{TABS.map((t, i) => {
				const active = t.id === tab;
				const tone = tabTone(t.id, status);
				return (
					<Box key={t.id} marginRight={1}>
						<Text inverse={active} bold={active} color={active ? ACCENT : undefined} dimColor={!active}>
							{` ${i + 1} ${t.label} `}
						</Text>
						{tone && tone !== 'off' ? <Text color={toneColor[tone]}>{toneIcon[tone]}</Text> : null}
					</Box>
				);
			})}
		</Box>
	);
}

// Soft-wraps plain log lines to the panel width (the Claude pane is truncated instead, it is a screen).
export function wrapLines(lines: string[], width: number): string[] {
	if (width < 4) return lines;
	const out: string[] = [];
	for (const raw of lines) {
		const line = raw.replace(/\t/g, '    ').replace(/\r/g, '');
		if (line.length <= width) {
			out.push(line);
			continue;
		}
		for (let i = 0; i < line.length; i += width) out.push(line.slice(i, i + width));
	}
	return out;
}

function ScrollView({ lines, height, offset, empty }: { lines: string[]; height: number; offset: number; empty?: string }) {
	if (lines.length === 0) {
		return (
			<Box height={height} paddingX={1}>
				<Text dimColor>{empty ?? '(empty)'}</Text>
			</Box>
		);
	}
	const end = Math.max(0, lines.length - offset);
	const start = Math.max(0, end - height);
	const view = lines.slice(start, end);
	return (
		<Box flexDirection="column" height={height} paddingX={1} overflow="hidden">
			{view.map((l, i) => (
				<Text key={start + i} wrap="truncate-end">
					{l === '' ? ' ' : l}
				</Text>
			))}
		</Box>
	);
}

function colorLogLine(line: string): string {
	// light highlighting for the verify/push log format
	if (/^(OK {2}|RESULT: PASSED|VERDICT: OK)/.test(line)) return `\u001B[32m${line}\u001B[39m`;
	if (/^(FAIL |RESULT: FAILED|VERDICT: ISSUES|Reviewer failed|RESULT: no usable)/.test(line)) return `\u001B[31m${line}\u001B[39m`;
	if (/^(== |## )/.test(line)) return `\u001B[1m${line}\u001B[22m`;
	if (/^Note:/.test(line)) return `\u001B[33m${line}\u001B[39m`;
	return line;
}

function tabLines(tab: TabId, meta: SessionMeta, status: Status): { lines: string[]; empty: string } {
	const f = logFiles(meta.stateDir);
	const split = (s: string) => (s.trimEnd() === '' ? [] : s.trimEnd().split('\n'));
	switch (tab) {
		case 'checks':
			return { lines: split(readText(f.verify)), empty: 'No check has run yet. verify.sh runs every time Claude stops.' };
		case 'review': {
			if (meta.reviewer === 'none') return { lines: [], empty: 'No second reviewer for this run (--reviewer agy|codex|both).' };
			const md = split(readText(f.reviewMd));
			const log = split(readText(f.reviewLog, 64 * 1024)).slice(-20);
			const lines = [...md];
			if (log.length > 0) lines.push('', `── review.log (last ${log.length} lines) ──`, ...log);
			return { lines, empty: `The reviewer (${meta.reviewer}) has not run yet. It runs after the checks pass.` };
		}
		case 'push':
			if (!meta.autoPush) return { lines: [], empty: 'Auto-push is off for this run (start with --push to enable it).' };
			return { lines: split(readText(f.push)), empty: 'Nothing pushed yet. The push happens only after the checks and the review pass.' };
		case 'watchdog': {
			const lines = split(readText(f.watchdog, 64 * 1024));
			const out = split(readText(f.watchdogOut, 16 * 1024));
			if (out.length > 0) lines.push('', '── watchdog.out ──', ...out.slice(-20));
			return { lines, empty: status.watchdog ? 'Watchdog running, nothing logged yet.' : 'No watchdog log.' };
		}
		case 'notes':
			return { lines: split(readText(f.notes)), empty: 'No assumptions logged yet (notes/assumptions.md).' };
		default:
			return { lines: [], empty: '' };
	}
}

// ---------------------------------------------------------------------------------------------------
// dashboard for one session
// ---------------------------------------------------------------------------------------------------
export interface DashboardProps {
	session: string;
	cols: number;
	rows: number;
	interactive?: boolean;
	initialTab?: TabId;
	onExit?: (a: ExitAction) => void;
}

interface Output {
	title: string;
	lines: string[];
	tone?: 'ok' | 'bad';
}

const FLASH_COLOR = { ok: 'green', bad: 'red', warn: 'yellow' } as const;

export function Dashboard({ session, cols, rows, interactive = true, initialTab = 'claude', onExit }: DashboardProps) {
	const [meta, setMeta] = useState(() => loadMeta(session));
	const isAlive = () => tmuxSessions().includes(session);
	const [status, setStatus] = useState<Status>(() => readStatus(meta, isAlive()));
	const [pane, setPane] = useState<string[] | undefined>(() => capturePane(session));
	const activity = useRef<Activity>({ changedAt: Date.now(), prompt: false });
	const lastHash = useRef('');
	const [now, setNow] = useState(Date.now());
	const [tab, setTab] = useState<TabId>(initialTab);
	const [offset, setOffset] = useState(0);
	const [output, setOutput] = useState<Output | null>(null);
	const [flash, setFlash] = useState<{ text: string; tone?: 'ok' | 'bad' | 'warn' } | null>(null);
	const [tick, setTick] = useState(0);
	const flashTimer = useRef<NodeJS.Timeout | undefined>(undefined);

	const { exit } = useApp();
	const done = (a: ExitAction) => {
		onExit?.(a);
		exit();
	};
	const flashMsg = (text: string, tone?: 'ok' | 'bad' | 'warn') => {
		if (flashTimer.current) clearTimeout(flashTimer.current);
		if (!text) return setFlash(null);
		setFlash({ text, tone });
		flashTimer.current = setTimeout(() => setFlash(null), 5000);
	};
	const reload = () => {
		const m = loadMeta(session);
		setMeta(m);
		setStatus(readStatus(m, isAlive()));
	};

	const ctx: CmdContext = { session, alive: status.alive, reviewer: meta.reviewer, autoPush: meta.autoPush };
	const goTab = (t: TabId) => {
		setTab(t);
		setOffset(0);
		setOutput(null);
	};
	const onResult = (r: CmdResult) => {
		switch (r.kind) {
			case 'flash':
				return flashMsg(r.text, r.tone);
			case 'output':
				setOutput({ title: r.title, lines: r.lines, tone: r.tone });
				setOffset(Number.MAX_SAFE_INTEGER); // show it from the top
				// a stop or a settings change shows up in the status bar right away
				return reload();
			case 'reload':
				reload();
				return flashMsg(r.text, 'ok');
			case 'tab':
				return goTab(r.tab);
			case 'quit':
			case 'pick':
				return done({ kind: r.kind });
			case 'open':
				if (r.session === session) return flashMsg(`${session} is already open.`);
				return done({ kind: 'open', session: r.session });
			case 'attach':
				return done({ kind: 'attach', session: r.session });
			case 'run':
				return done({ kind: 'run', args: r.args, session });
			default:
				return undefined;
		}
	};

	const nav = (ch: string, key: Key, empty: boolean) => {
		const idx = TABS.findIndex(t => t.id === tab);
		const go = (i: number) => goTab(TABS[(i + TABS.length) % TABS.length].id);
		if (key.return) {
			// Empty line + Enter: answer a dialog Claude is showing (trust folder, permission ...) with its default
			if (status.alive && activity.current.prompt) {
				if (output) setOutput(null);
				goTab('claude');
				flashMsg(sendKeyToClaude(session, 'Enter') ? 'Pressed Enter in Claude (its highlighted choice).' : 'Could not reach the session.', 'ok');
			} else if (status.alive) flashMsg('Type a message first. Enter on an empty line only answers a dialog Claude is showing.');
			return;
		}
		// While Claude shows a dialog and the line is empty, ↑↓ and Esc go to the dialog, so nobody has to attach
		const dialog = empty && status.alive && activity.current.prompt && !output;
		if (dialog && (key.upArrow || key.downArrow || key.escape)) {
			const k = key.upArrow ? 'Up' : key.downArrow ? 'Down' : 'Escape';
			goTab('claude');
			if (!sendKeyToClaude(session, k)) flashMsg('Could not reach the session.');
			return;
		}
		if (key.escape) {
			if (output) {
				setOutput(null);
				setOffset(0);
			} else setOffset(0);
		} else if (key.tab) go(key.shift ? idx - 1 : idx + 1);
		else if (key.meta && /^[1-6]$/.test(ch)) go(Number(ch) - 1);
		else if (empty && key.rightArrow) go(idx + 1);
		else if (empty && key.leftArrow) go(idx - 1);
		else if (key.upArrow) setOffset(o => Math.min(maxOffset, o + 1));
		else if (key.downArrow) setOffset(o => Math.max(0, Math.min(o, maxOffset) - 1));
		else if (key.pageUp) setOffset(o => Math.min(maxOffset, o + panelHeight - 1));
		else if (key.pageDown) setOffset(o => Math.max(0, Math.min(o, maxOffset) - panelHeight + 1));
		else if (key.home) setOffset(maxOffset);
		else if (key.end) setOffset(0);
	};

	const api = useCommandLine({ ctx, active: interactive, onResult, onNav: (c, k, e) => nav(c, k, e), onQuit: () => done({ kind: 'quit' }) });

	// layout: status bar 6 rows, tabs 1, panel border 2, menu, prompt box 3, hint 1; one spare row
	const panelHeight = Math.max(3, rows - 6 - 1 - 2 - api.menuRows - 3 - 1 - 1);
	const panelWidth = Math.max(10, cols - 4);

	useEffect(() => {
		if (!interactive) return;
		const t = setInterval(() => {
			setStatus(readStatus(meta, isAlive()));
			setTick(x => x + 1);
		}, 2000);
		return () => clearInterval(t);
	}, [meta, interactive]);

	// Settings can also change from a terminal ("pawl set ..."): re-read them every few seconds
	useEffect(() => {
		if (!interactive) return;
		const t = setInterval(() => {
			const m = loadMeta(session);
			setMeta(old => (old.reviewer === m.reviewer && old.autoPush === m.autoPush && old.goal === m.goal ? old : m));
		}, 10_000);
		return () => clearInterval(t);
	}, [session, interactive]);

	useEffect(() => {
		if (!interactive) return;
		const t = setInterval(() => {
			const lines = capturePane(session);
			setPane(lines);
			setNow(Date.now());
			if (lines) {
				const h = createHash('sha1').update(lines.map(stripAnsi).join('\n')).digest('hex');
				if (h !== lastHash.current) {
					lastHash.current = h;
					activity.current.changedAt = Date.now();
				}
				activity.current.prompt = looksLikePrompt(lines);
			}
		}, 1000);
		return () => clearInterval(t);
	}, [session, interactive]);

	// Fit Claude's window to the panel while nobody is attached, so its UI is not cut off on the right.
	// As soon as a terminal attaches, the size is given back so tmux sizes the window for that terminal.
	const fitted = useRef('');
	useEffect(() => {
		if (!interactive || !status.alive) return;
		if (clientsAttached(session) > 0) {
			if (fittedSessions.has(session)) {
				releaseClaudeSize(session);
				fittedSessions.delete(session);
			}
			fitted.current = '';
			return;
		}
		if (tab !== 'claude' || output) return;
		const key = `${panelWidth}x${panelHeight}`;
		if (fitted.current === key && fittedSessions.has(session)) return;
		fitted.current = key;
		fittedSessions.add(session);
		fitClaude(session, panelWidth, panelHeight);
	}, [interactive, status.alive, tab, output, panelWidth, panelHeight, session, tick]);

	const content = useMemo(() => {
		if (output) {
			return { lines: wrapLines(output.lines, panelWidth - 2).map(colorLogLine), empty: '(no output)' };
		}
		if (tab === 'claude') {
			return {
				lines: pane ?? [],
				empty: status.alive ? 'Waiting for the Claude pane…' : 'The tmux session has ended. The other tabs still show its logs.',
			};
		}
		const t = tabLines(tab, meta, status);
		return { lines: wrapLines(t.lines, panelWidth - 2).map(colorLogLine), empty: t.empty };
		// tick re-reads the files every poll
	}, [tab, pane, meta, status, panelWidth, tick, output]);

	const maxOffset = Math.max(0, content.lines.length - panelHeight);
	const scrolled = Math.min(offset, maxOffset);
	const placeholder = status.alive
		? 'Message Claude, or / for commands (/reviewer, /auto-push, /stop, /help …)'
		: 'Run ended. / for commands (/start, /sessions, /help …)';
	return (
		<Box flexDirection="column" width={cols}>
			<StatusBar meta={meta} status={status} activity={activity.current} now={now} width={cols} />
			{output ? (
				<Box paddingX={1}>
					<Text inverse bold color={output.tone === 'bad' ? 'red' : ACCENT}>{` ${output.title} `}</Text>
					<Text dimColor> Esc closes</Text>
				</Box>
			) : (
				<TabBar tab={tab} status={status} />
			)}
			<Box borderStyle="round" borderColor={output ? (output.tone === 'bad' ? 'red' : ACCENT) : 'gray'} flexDirection="column" width={cols}>
				<ScrollView lines={content.lines} height={panelHeight} offset={scrolled} empty={content.empty} />
			</Box>
			<CommandMenu api={api} width={cols} />
			<PromptBox api={api} width={cols} placeholder={placeholder} />
			<Box paddingX={1} height={1} overflow="hidden">
				{flash ? (
					<Text color={flash.tone ? FLASH_COLOR[flash.tone] : 'yellow'} wrap="truncate-end">
						{flash.text}
					</Text>
				) : status.alive && activity.current.prompt ? (
					<Text color="yellow" wrap="truncate-end">
						Claude asks something: ↑↓ choose · Enter confirm · Esc cancel (sent to Claude) · PgUp/PgDn scroll
					</Text>
				) : (
					<Text dimColor wrap="truncate-end">
						{scrolled > 0 ? `↑ ${scrolled} lines up (End: follow) · ` : ''}
						Enter send · / commands · Tab switch tab · ↑↓ PgUp/PgDn scroll · /help · Ctrl+C quit
					</Text>
				)}
			</Box>
		</Box>
	);
}

// ---------------------------------------------------------------------------------------------------
// session picker
// ---------------------------------------------------------------------------------------------------
export function SessionPicker({ onExit }: { onExit: (a: ExitAction) => void }) {
	const [sessions, setSessions] = useState<SessionInfo[]>(() => listSessions());
	const [sel, setSelState] = useState(0);
	const [out, setOut] = useState<{ title: string; lines: string[]; tone?: 'ok' | 'bad' } | null>(null);
	const [flash, setFlash] = useState<{ text: string; tone?: 'ok' | 'bad' | 'warn' } | null>(null);
	const { exit } = useApp();
	const { cols } = useTermSize();
	// a ref as well, so keys that arrive in one chunk (e.g. Down + Enter) see the newest selection
	const selRef = useRef(0);
	const listRef = useRef(sessions);
	listRef.current = sessions;
	const setSel = (f: (s: number) => number) => {
		selRef.current = f(selRef.current);
		setSelState(selRef.current);
	};
	useEffect(() => {
		const t = setInterval(() => setSessions(listSessions()), 3000);
		return () => clearInterval(t);
	}, []);
	const done = (a: ExitAction) => {
		onExit(a);
		exit();
	};
	const onResult = (r: CmdResult) => {
		switch (r.kind) {
			case 'flash':
				setFlash(r.text ? { text: r.text, tone: r.tone } : null);
				return undefined;
			case 'reload':
				setFlash({ text: r.text, tone: 'ok' });
				return undefined;
			case 'output':
				setOut({ title: r.title, lines: r.lines, tone: r.tone });
				setSessions(listSessions());
				return undefined;
			case 'tab':
				setFlash({ text: 'Open a run first (Enter on a run, or /open <name>).', tone: 'warn' });
				return undefined;
			case 'quit':
				return done({ kind: 'quit' });
			case 'pick':
				return undefined;
			case 'open':
			case 'attach':
				return done({ kind: r.kind, session: r.session });
			case 'run':
				return done({ kind: 'run', args: r.args });
			default:
				return undefined;
		}
	};
	const api = useCommandLine({
		ctx: { alive: false },
		active: true,
		onResult,
		onQuit: () => done({ kind: 'quit' }),
		onNav: (_ch, key, empty) => {
			const list = listRef.current;
			if (key.escape) {
				if (out) setOut(null);
				else done({ kind: 'quit' });
			} else if (key.upArrow) setSel(s => Math.max(0, s - 1));
			else if (key.downArrow) setSel(s => Math.min(list.length - 1, s + 1));
			else if (key.return && empty && list[selRef.current]) done({ kind: 'open', session: list[selRef.current].name });
		},
	});
	return (
		<Box flexDirection="column" width={cols}>
			<Box flexDirection="column" borderStyle="round" borderColor={ACCENT} paddingX={1}>
				<Text bold color={ACCENT}>
					✻ pawl · runs
				</Text>
				<Text> </Text>
				{sessions.length === 0 ? (
					<Text dimColor>No runs yet. Start one here with /start --plan docs/PLAN.md (in a project folder), or /init &lt;dir&gt; for a new project.</Text>
				) : (
					sessions.map((s, i) => (
						<Box key={s.name}>
							<Text color={i === sel ? ACCENT : undefined}>{i === sel ? '❯ ' : '  '}</Text>
							<Text color={s.alive ? 'green' : 'gray'}>{s.alive ? '● ' : '○ '}</Text>
							<Text bold={i === sel}>{s.name.padEnd(28)}</Text>
							<Text dimColor>
								{s.alive ? 'running' : 'ended  '}
								{s.updated ? `   last activity ${ago(s.updated)} ago` : ''}
							</Text>
						</Box>
					))
				)}
				{out ? (
					<Box flexDirection="column" marginTop={1}>
						<Text bold color={out.tone === 'bad' ? 'red' : ACCENT}>
							{out.title} <Text dimColor>(Esc closes)</Text>
						</Text>
						{out.lines.slice(-30).map((l, i) => (
							<Text key={i} wrap="truncate-end">
								{colorLogLine(l) || ' '}
							</Text>
						))}
					</Box>
				) : null}
			</Box>
			<CommandMenu api={api} width={cols} />
			<PromptBox api={api} width={cols} placeholder="/start --plan docs/PLAN.md · /init <dir> · /doctor · /help" />
			<Box paddingX={1}>
				{flash ? (
					<Text color={flash.tone ? FLASH_COLOR[flash.tone] : 'yellow'}>{flash.text}</Text>
				) : (
					<Text dimColor>↑↓ select · Enter open · / commands · Esc or Ctrl+C quit</Text>
				)}
			</Box>
		</Box>
	);
}

export function useTermSize(): { cols: number; rows: number } {
	const { stdout } = useStdout();
	const [size, setSize] = useState({ cols: stdout.columns || 100, rows: stdout.rows || 30 });
	useEffect(() => {
		const onResize = () => setSize({ cols: stdout.columns || 100, rows: stdout.rows || 30 });
		stdout.on('resize', onResize);
		return () => {
			stdout.off('resize', onResize);
		};
	}, [stdout]);
	return size;
}
