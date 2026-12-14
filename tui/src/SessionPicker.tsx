import { useEffect, useRef, useState } from 'react';
import { Box, Text, useApp } from 'ink';
import type { CmdResult } from './commands.js';
import type { ExitAction } from './exit.js';
import { ACCENT, CommandMenu, PromptBox, useCommandLine } from './prompt.js';
import { listSessions, type SessionInfo } from './state.js';
import { ago } from './ui/format.js';
import { colorLogLine } from './ui/tabs.js';
import { FLASH_COLOR } from './ui/tone.js';
import { useTermSize } from './useTermSize.js';

// The run list: shown when no run is named and none or several are running.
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
