import { useEffect, useMemo, useRef, useState } from 'react';
import { Box, Text, useApp, type Key } from 'ink';
import { createHash } from 'node:crypto';
import type { CmdContext, CmdResult } from './commands.js';
import type { ExitAction } from './exit.js';
import { fittedSessions } from './exit.js';
import { ACCENT, CommandMenu, PromptBox, useCommandLine } from './prompt.js';
import {
	capturePane,
	clientsAttached,
	fitClaude,
	loadMeta,
	looksLikePrompt,
	readStatus,
	releaseClaudeSize,
	sendKeyToClaude,
	stripAnsi,
	tmuxSessions,
	type Status,
} from './state.js';
import { wrapLines } from './ui/format.js';
import { FLASH_COLOR } from './ui/tone.js';
import { StatusBar, type Activity } from './ui/StatusBar.js';
import { ScrollView, TABS, TabBar, colorLogLine, tabLines, type TabId } from './ui/tabs.js';

// The dashboard for one run: status bar, tabs with the live Claude pane and the logs, and the prompt.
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
