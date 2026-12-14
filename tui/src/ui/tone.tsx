import { Text } from 'ink';

// The colour and icon of a status: every badge in the status bar and the tab bar uses these.
export type Tone = 'ok' | 'bad' | 'warn' | 'busy' | 'off';
export const toneColor: Record<Tone, string> = { ok: 'green', bad: 'red', warn: 'yellow', busy: 'cyan', off: 'gray' };
export const toneIcon: Record<Tone, string> = { ok: '✓', bad: '✗', warn: '!', busy: '◐', off: '○' };

export function Badge({ tone, label }: { tone: Tone; label: string }) {
	return (
		<Text color={toneColor[tone]}>
			{toneIcon[tone]} {label}
		</Text>
	);
}

// The colour of a short message under the prompt (a command result).
export const FLASH_COLOR = { ok: 'green', bad: 'red', warn: 'yellow' } as const;
