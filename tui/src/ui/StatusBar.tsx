import React from 'react';
import { Box, Text } from 'ink';
import { ACCENT } from '../prompt.js';
import { repoName, updateAvailable, type SessionMeta, type Status } from '../state.js';
import { ago, hhmm } from './format.js';
import { Badge, toneColor, type Tone } from './tone.js';

// The box at the top of the dashboard: run name, repo, and one badge each for Claude, checks, review,
// push/CI, watchdog and blocks.

function Field({ name, children }: { name: string; children: React.ReactNode }) {
	return (
		<Box marginRight={3} flexShrink={0}>
			<Text dimColor>{`${name} `}</Text>
			{children}
		</Box>
	);
}

export interface Activity {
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

export function verifyBadge(status: Status): [Tone, string] {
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

export function reviewTone(state: string): Tone {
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

export function pushBadge(status: Status): [Tone, string] {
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

export function StatusBar({ meta, status, activity, now, width }: { meta: SessionMeta; status: Status; activity: Activity; now: number; width: number }) {
	const [ct, cl] = claudeTone(status, activity, now);
	const [vt, vl] = verifyBadge(status);
	const [pt, pl] = pushBadge(status);
	const g = status.git;
	const update = updateAvailable();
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
				{update ? <Text color="yellow">{`  ·  pawl ${update} available (pawl update-check)`}</Text> : null}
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
