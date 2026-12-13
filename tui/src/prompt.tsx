// prompt.tsx - the always-on command line at the bottom of the dashboard (like Claude Code's own prompt):
// plain text goes to Claude, /commands run pawl commands, with a completion menu.
import React, { useRef, useState } from 'react';
import { Box, Text, useInput, type Key } from 'ink';
import { argIsComplete, execute, findCommand, suggestions, type CmdContext, type CmdResult, type Suggestion } from './commands.js';

export const ACCENT = '#53E5AC';
export const MENU_MAX = 7;

export interface PromptApi {
	input: string;
	menu: Suggestion[];
	menuSel: number;
	confirm?: { prompt: string; run: () => CmdResult };
	menuRows: number; // rows the menu takes right now
}

export interface PromptOptions {
	ctx: CmdContext;
	active: boolean;
	onResult: (r: CmdResult) => void;
	// keys the line does not use (tabs, scrolling, Esc on an empty line ...); return nothing
	onNav: (ch: string, key: Key, empty: boolean) => void;
	onQuit: () => void;
}

const HISTORY: string[] = []; // shared by all screens of one dashboard process
const execTyped = (line: string) => Boolean(findCommand(line.trim().slice(1)));

export function useCommandLine({ ctx, active, onResult, onNav, onQuit }: PromptOptions): PromptApi {
	const [input, setInputState] = useState('');
	const [menuSel, setMenuSelState] = useState(0);
	const [confirm, setConfirm] = useState<PromptApi['confirm']>();
	// refs, so keys that arrive in one chunk (pasted text, fast typing) see the newest state
	const inputRef = useRef('');
	const selRef = useRef(0);
	const hist = useRef(-1);
	const picked = useRef(false); // an entry of the menu was chosen with the arrow keys
	const setInput = (v: string) => {
		inputRef.current = v;
		setInputState(v);
		selRef.current = 0;
		picked.current = false;
		setMenuSelState(0);
	};
	const setSel = (n: number) => {
		selRef.current = n;
		picked.current = true;
		setMenuSelState(n);
	};

	const menu = suggestions(input, ctx);
	const shown = menu.slice(0, MENU_MAX);

	const run = (line: string) => {
		if (line.trim() && HISTORY[HISTORY.length - 1] !== line.trim()) HISTORY.push(line.trim());
		hist.current = -1;
		setInput('');
		const r = execute(line, ctx);
		if (r.kind === 'confirm') setConfirm({ prompt: r.prompt, run: r.run });
		else onResult(r);
	};

	useInput(
		(ch, key) => {
			if (confirm) {
				const c = confirm;
				setConfirm(undefined);
				if (ch === 'y' || ch === 'Y') onResult(c.run());
				else onResult({ kind: 'flash', text: 'Cancelled.' });
				return;
			}
			const cur = inputRef.current;
			const list = suggestions(cur, ctx).slice(0, MENU_MAX);
			const sel = Math.min(selRef.current, Math.max(0, list.length - 1));
			if (key.ctrl && ch === 'c') {
				if (cur) setInput('');
				else onQuit();
				return;
			}
			if (key.return) {
				if (!cur.trim()) {
					// Enter on an empty line belongs to the screen (open the selected run, confirm a dialog)
					if (cur) setInput('');
					onNav(ch, key, true);
					return;
				}
				if (list.length > 0) {
					const s = list[sel];
					const typing = cur.indexOf(' ') === -1; // still typing the command name
					const exact = typing && execTyped(cur);
					if (typing && !exact) {
						// "/rev" + Enter: take the highlighted command; run it unless it needs an argument
						if (s.runnable) run(s.insert.trim());
						else setInput(s.insert);
						return;
					}
					if (!typing && !/\s$/.test(cur) && (picked.current || !argIsComplete(cur, ctx))) {
						// "/auto-push of" + Enter: take the highlighted value ("/reviewer agy" runs as typed
						// unless another entry was picked with the arrow keys)
						run(s.insert);
						return;
					}
				}
				run(cur);
				return;
			}
			if (key.tab && list.length > 0 && !key.shift) {
				setInput(list[sel].insert);
				return;
			}
			if (list.length > 0 && (key.upArrow || key.downArrow)) {
				setSel((sel + (key.upArrow ? -1 : 1) + list.length) % list.length);
				return;
			}
			if (key.escape) {
				if (cur) setInput('');
				else onNav(ch, key, true);
				return;
			}
			if (key.backspace || key.delete) {
				if (cur) setInput(cur.slice(0, -1));
				return;
			}
			if (key.ctrl && ch === 'u') {
				setInput('');
				return;
			}
			if (key.ctrl && ch === 'w') {
				setInput(cur.replace(/\S+\s*$/, ''));
				return;
			}
			if (key.ctrl && (ch === 'p' || ch === 'n')) {
				// history
				if (HISTORY.length === 0) return;
				let h = hist.current === -1 ? HISTORY.length : hist.current;
				h = ch === 'p' ? Math.max(0, h - 1) : h + 1;
				if (h >= HISTORY.length) {
					hist.current = -1;
					setInput('');
				} else {
					hist.current = h;
					setInput(HISTORY[h]);
				}
				return;
			}
			if (ch && !key.ctrl && !key.meta && !key.tab && !key.upArrow && !key.downArrow && !key.leftArrow && !key.rightArrow && !key.pageUp && !key.pageDown) {
				setInput(cur + ch.replace(/[\r\n]+/g, ' '));
				return;
			}
			onNav(ch, key, cur === '');
		},
		{ isActive: active },
	);

	return { input, menu: shown, menuSel: Math.min(menuSel, Math.max(0, shown.length - 1)), confirm, menuRows: shown.length };
}

export function PromptBox({ api, width, placeholder }: { api: PromptApi; width: number; placeholder: string }) {
	if (api.confirm) {
		return (
			<Box borderStyle="round" borderColor="yellow" paddingX={1} width={width}>
				<Text color="yellow" wrap="truncate-end">
					{api.confirm.prompt} <Text bold>[y/N]</Text>
				</Text>
			</Box>
		);
	}
	return (
		<Box borderStyle="round" borderColor={api.input.startsWith('/') ? ACCENT : 'gray'} paddingX={1} width={width}>
			<Text color={ACCENT}>› </Text>
			{api.input ? (
				<Text wrap="truncate-start">{api.input}</Text>
			) : (
				<Text dimColor wrap="truncate-end">
					{placeholder}
				</Text>
			)}
			{api.input ? <Text inverse> </Text> : null}
		</Box>
	);
}

export function CommandMenu({ api, width }: { api: PromptApi; width: number }) {
	if (api.menu.length === 0 || api.confirm) return null;
	const labelW = Math.min(46, Math.max(...api.menu.map(m => m.label.length)) + 2);
	return (
		<Box flexDirection="column" paddingX={2} width={width}>
			{api.menu.map((m, i) => (
				<Box key={m.label} height={1} overflow="hidden">
					<Box width={labelW + 2} flexShrink={0}>
						<Text color={i === api.menuSel ? ACCENT : undefined} bold={i === api.menuSel} wrap="truncate-end">
							{(i === api.menuSel ? '❯ ' : '  ') + m.label}
						</Text>
					</Box>
					<Text dimColor wrap="truncate-end">
						{m.note ?? ''}
					</Text>
				</Box>
			))}
		</Box>
	);
}
