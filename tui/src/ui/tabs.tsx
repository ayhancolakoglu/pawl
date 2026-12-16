import { Box, Text } from 'ink';
import { ACCENT } from '../prompt.js';
import { logFiles, readText, type SessionMeta, type Status } from '../state.js';
import { pushBadge, reviewTone, verifyBadge } from './StatusBar.js';
import { toneColor, toneIcon, type Tone } from './tone.js';

// The tabs of the dashboard, the scrollable panel below them and what each tab shows.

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

export function TabBar({ tab, status }: { tab: TabId; status: Status }) {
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

export function ScrollView({ lines, height, offset, empty }: { lines: string[]; height: number; offset: number; empty?: string }) {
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

export function colorLogLine(line: string): string {
	// light highlighting for the verify/push log format
	if (/^(OK {2}|RESULT: PASSED|VERDICT: OK)/.test(line)) return `\u001B[32m${line}\u001B[39m`;
	if (/^(FAIL |RESULT: FAILED|VERDICT: ISSUES|Reviewer failed|RESULT: no usable)/.test(line)) return `\u001B[31m${line}\u001B[39m`;
	if (/^(== |## )/.test(line)) return `\u001B[1m${line}\u001B[22m`;
	if (/^Note:/.test(line)) return `\u001B[33m${line}\u001B[39m`;
	return line;
}

export function tabLines(tab: TabId, meta: SessionMeta, status: Status): { lines: string[]; empty: string } {
	const f = logFiles(meta.stateDir);
	const split = (s: string) => (s.trimEnd() === '' ? [] : s.trimEnd().split('\n'));
	switch (tab) {
		case 'checks':
			return { lines: split(readText(f.verify)), empty: 'No check has run yet. verify.sh runs every time Claude stops.' };
		case 'review': {
			if (meta.reviewer === 'none') return { lines: [], empty: 'No second reviewer for this run (--reviewer agy|codex|claude|both).' };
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
