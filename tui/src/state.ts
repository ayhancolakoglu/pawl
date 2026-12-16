// state.ts - reads what the pawl Bash scripts leave in ~/.pawl/state/<session>/.
// The UI never writes the hook's counters, fingerprints or logs. Settings changes (/reviewer, /auto-push)
// go through the pawl CLI, which writes state/<session>/settings.env.
import { execFileSync } from 'node:child_process';
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { basename, join } from 'node:path';
import { homedir } from 'node:os';

export const AC_HOME = process.env.AC_HOME || process.env.PAWL_HOME || join(homedir(), '.pawl');
export const STATE_ROOT = join(AC_HOME, 'state');

// ---------------------------------------------------------------------------------------------------
// small helpers
// ---------------------------------------------------------------------------------------------------
export function readText(file: string, maxBytes = 512 * 1024): string {
	try {
		const st = statSync(file);
		if (!st.isFile()) return '';
		const buf = readFileSync(file);
		return (buf.length > maxBytes ? buf.subarray(buf.length - maxBytes) : buf).toString('utf8');
	} catch {
		return '';
	}
}

function mtime(file: string): Date | undefined {
	try {
		return statSync(file).mtime;
	} catch {
		return undefined;
	}
}

function readInt(file: string): number {
	const n = Number.parseInt(readText(file).trim(), 10);
	return Number.isFinite(n) ? n : 0;
}

export function run(cmd: string, args: string[], timeout = 3000): string | undefined {
	try {
		return execFileSync(cmd, args, { encoding: 'utf8', timeout, stdio: ['ignore', 'pipe', 'ignore'] });
	} catch {
		return undefined;
	}
}

// ---------------------------------------------------------------------------------------------------
// sessions
// ---------------------------------------------------------------------------------------------------
export interface SessionInfo {
	name: string;
	alive: boolean; // tmux session exists
	updated?: Date; // newest file in the state dir we care about
}

// Run names: tmux sessions "pawl-<name>"; runs started before the rename are "ac-<name>".
// The running pawl version (main.tsx reads VERSION) and the newest release the CLI found, if newer.
let pawlVersion = 'unknown';
export function setPawlVersion(v: string): void {
	pawlVersion = v;
}

function versionGe(a: string, b: string): boolean {
	const pa = a.replace(/^v/, '').split('.').map(n => parseInt(n, 10) || 0);
	const pb = b.replace(/^v/, '').split('.').map(n => parseInt(n, 10) || 0);
	for (let i = 0; i < Math.max(pa.length, pb.length); i++) {
		const x = pa[i] ?? 0;
		const y = pb[i] ?? 0;
		if (x !== y) return x > y;
	}
	return true;
}

export function updateAvailable(): string | undefined {
	if (pawlVersion === 'unknown') return undefined;
	const latest = readText(join(AC_HOME, 'update-check')).split('\t')[1]?.trim();
	if (!latest || versionGe(pawlVersion, latest)) return undefined;
	return latest;
}

export const isRunName = (s: string): boolean => /^(pawl|ac)-/.test(s) && !s.includes('.before-');

export function tmuxSessions(): string[] {
	const out = run('tmux', ['list-sessions', '-F', '#{session_name}']);
	if (!out) return [];
	return out.split('\n').filter(isRunName);
}

export function listSessions(): SessionInfo[] {
	const alive = new Set(tmuxSessions());
	const names = new Set<string>(alive);
	try {
		for (const d of readdirSync(STATE_ROOT)) {
			if (isRunName(d) && existsSync(join(STATE_ROOT, d, 'base-sha'))) names.add(d);
		}
	} catch {
		// no state dir yet
	}
	const list = [...names].map(name => {
		const sd = join(STATE_ROOT, name);
		const times = ['last-verify.log', 'review.md', 'watchdog.log', 'base-sha']
			.map(f => mtime(join(sd, f))?.getTime() ?? 0);
		const newest = Math.max(...times);
		return { name, alive: alive.has(name), updated: newest ? new Date(newest) : undefined };
	});
	list.sort((a, b) => Number(b.alive) - Number(a.alive) || (b.updated?.getTime() ?? 0) - (a.updated?.getTime() ?? 0));
	return list;
}

// tmux matches "-t name" by prefix when no session has exactly that name: "pawl-app" would hit
// "pawl-app2". "=name" only matches the exact session; "=name:" is its current window/pane.
export const sessionTarget = (s: string): string => `=${s}`;
export const paneTarget = (s: string): string => `=${s}:`;

export function sessionOf(name: string): string {
	if (isRunName(name)) return name;
	const clean = name.replace(/[^A-Za-z0-9_-]/g, '-').replace(/-+/g, '-').replace(/^-|-$/g, '');
	// a run started before the rename keeps its "ac-" name
	if (!existsSync(join(STATE_ROOT, `pawl-${clean}`)) && existsSync(join(STATE_ROOT, `ac-${clean}`))) return `ac-${clean}`;
	return `pawl-${clean}`;
}

// ---------------------------------------------------------------------------------------------------
// static session info (goal, repo, settings) - read once per session
// ---------------------------------------------------------------------------------------------------
export interface SessionMeta {
	session: string;
	stateDir: string;
	repo?: string;
	goal?: string;
	baseSha?: string;
	reviewer: string;
	autoPush: boolean;
	maxHookBlocks: number;
	maxReviewBlocks: number;
}

// Undo the quoting of Bash's printf %q for simple cases (backslash escapes).
function unquote(s: string): string {
	if (s.startsWith("'") && s.endsWith("'")) return s.slice(1, -1);
	return s.replace(/\\(.)/g, '$1');
}

export function loadMeta(session: string): SessionMeta {
	const sd = join(STATE_ROOT, session);
	const launch = readText(join(sd, 'launch.sh'));
	let repo = readText(join(sd, 'repo')).trim() || run('tmux', ['display-message', '-p', '-t', paneTarget(session), '#{session_path}'])?.trim() || undefined;
	if (!repo) {
		const m = launch.match(/^cd (.+) \|\| exit 1$/m);
		if (m) repo = unquote(m[1]);
	}
	const envReviewer = launch.match(/^export AC_REVIEWER=(\S+)$/m)?.[1];
	const envPush = launch.match(/^export AC_AUTO_PUSH=(\S+)$/m)?.[1];
	const goal = readText(join(sd, 'prompt.txt')).replace(/^\/goal\s+/, '').trim() || undefined;

	// Effective settings come from lib.sh itself (config.env + the per-repo settings frozen at start),
	// so the UI shows exactly what the hook uses.
	let reviewer = 'none';
	let autoPush = false;
	let maxHookBlocks = 5;
	let maxReviewBlocks = 2;
	const lib = process.env.AC_LIB || '';
	if (lib && existsSync(lib)) {
		const env: NodeJS.ProcessEnv = { ...process.env, AC_HOME };
		delete env.AC_REVIEWER;
		delete env.AC_AUTO_PUSH;
		if (envReviewer) env.AC_REVIEWER = unquote(envReviewer);
		if (envPush) env.AC_AUTO_PUSH = unquote(envPush);
		try {
			const out = execFileSync(
				'bash',
				[
					'-c',
					'. "$1" || exit 1; ac_load_config; if [ -n "$2" ] && [ -d "$2" ]; then ac_load_repo_env "$2" "$3"; else ac_apply_session_settings "$3"; fi; ' +
						'printf "%s\\n" "$(ac_reviewer_canon "$REVIEWER" 2>/dev/null || echo "$REVIEWER")" "$AUTO_PUSH" "$MAX_HOOK_BLOCKS" "$MAX_REVIEW_BLOCKS"',
					'_',
					lib,
					repo || '',
					session,
				],
				{ encoding: 'utf8', timeout: 5000, env, stdio: ['ignore', 'pipe', 'ignore'] },
			);
			const [r, p, h, rb] = out.split('\n');
			reviewer = r || 'none';
			autoPush = p === '1';
			maxHookBlocks = Number.parseInt(h, 10) || maxHookBlocks;
			maxReviewBlocks = Number.parseInt(rb, 10) || maxReviewBlocks;
		} catch {
			// keep defaults
		}
	} else {
		if (envReviewer) reviewer = unquote(envReviewer);
		if (envPush) autoPush = unquote(envPush) === '1';
	}
	return {
		session,
		stateDir: sd,
		repo,
		goal,
		baseSha: readText(join(sd, 'base-sha')).trim() || undefined,
		reviewer,
		autoPush,
		maxHookBlocks,
		maxReviewBlocks,
	};
}

// ---------------------------------------------------------------------------------------------------
// live status - polled
// ---------------------------------------------------------------------------------------------------
const RUNNING_WINDOW_MS = 35 * 60 * 1000; // hook timeout is 1800 s

export type VerifyState = 'none' | 'running' | 'passed' | 'failed' | 'aborted';
export interface VerifyStatus {
	state: VerifyState;
	failedSteps?: string;
	at?: Date;
}

export function parseVerifyLog(text: string, at?: Date, now = Date.now()): VerifyStatus {
	if (!text.trim()) return { state: 'none', at };
	const m = [...text.matchAll(/^RESULT: (PASSED|FAILED)(?: \((.*)\))?$/gm)].pop();
	if (m) return { state: m[1] === 'PASSED' ? 'passed' : 'failed', failedSteps: m[2], at };
	const recent = at ? now - at.getTime() < RUNNING_WINDOW_MS : false;
	return { state: recent ? 'running' : 'aborted', at };
}

export type Verdict = 'OK' | 'ISSUES' | 'FAILED' | 'SKIPPED';
export interface ReviewerResult {
	name: string;
	verdict: Verdict;
	detail?: string;
}
export type ReviewState = 'off' | 'none' | 'running' | 'nodiff' | 'ok' | 'issues' | 'failed';
export interface ReviewStatus {
	state: ReviewState;
	reviewers: ReviewerResult[];
	at?: Date;
}

export function parseReviewMd(text: string, reviewer: string, exists: boolean, at?: Date, now = Date.now()): ReviewStatus {
	if (reviewer === 'none' || !reviewer) return { state: 'off', reviewers: [] };
	if (!exists) return { state: 'none', reviewers: [] };
	if (!text.trim()) {
		const recent = at ? now - at.getTime() < RUNNING_WINDOW_MS : false;
		return { state: recent ? 'running' : 'none', reviewers: [], at };
	}
	if (/^No diff to review\.$/m.test(text)) return { state: 'nodiff', reviewers: [], at };
	const reviewers: ReviewerResult[] = [];
	const parts = text.split(/^## /m).slice(1);
	for (const part of parts) {
		const nl = part.indexOf('\n');
		const name = (nl === -1 ? part : part.slice(0, nl)).trim();
		const body = nl === -1 ? '' : part.slice(nl + 1);
		let verdict: Verdict;
		let detail: string | undefined;
		const skipped = body.match(/^skipped: (.*)$/m);
		if (skipped) {
			verdict = 'SKIPPED';
			detail = skipped[1];
		} else if (/^Reviewer failed/m.test(body)) {
			verdict = 'FAILED';
			detail = body.match(/^Reviewer failed.*$/m)?.[0];
		} else {
			const v = [...body.matchAll(/VERDICT:\s*(OK|ISSUES)/g)].pop()?.[1];
			verdict = v === 'OK' ? 'OK' : v === 'ISSUES' ? 'ISSUES' : 'FAILED';
			if (!v) detail = 'no VERDICT line';
		}
		reviewers.push({ name, verdict, detail });
	}
	let state: ReviewState;
	const counted = reviewers.filter(r => r.verdict === 'OK' || r.verdict === 'ISSUES').length;
	if (reviewers.some(r => r.verdict === 'ISSUES')) state = 'issues';
	else if (reviewers.some(r => r.verdict === 'FAILED') || counted === 0) state = 'failed';
	else state = 'ok';
	return { state, reviewers, at };
}

export type PushState = 'off' | 'none' | 'running' | 'pushed' | 'nothing' | 'skipped' | 'failed';
export interface PushStatus {
	state: PushState;
	ci?: 'ok' | 'failed' | 'none' | 'pending';
	at?: Date;
	note?: string;
}

export function parsePushLog(text: string, autoPush: boolean, at?: Date, now = Date.now()): PushStatus {
	if (!autoPush) return { state: 'off' };
	if (!text.trim()) return { state: 'none' };
	const ci = /^OK {2}ci$/m.test(text)
		? 'ok'
		: /^FAIL ci/m.test(text)
			? 'failed'
			: /^NOTE ci: still running/m.test(text)
				? 'pending'
				: /no CI run found/.test(text)
					? 'none'
					: undefined;
	const result = [...text.matchAll(/^RESULT: (PASSED|FAILED)/gm)].pop()?.[1];
	if (!result) {
		const recent = at ? now - at.getTime() < RUNNING_WINDOW_MS : false;
		return { state: recent ? 'running' : 'failed', ci, at, note: recent ? undefined : 'incomplete log' };
	}
	if (result === 'FAILED') return { state: 'failed', ci, at };
	if (/AUTO_PUSH skipped/.test(text)) return { state: 'skipped', at, note: text.match(/branch '([^']+)'/)?.[1] };
	if (/Note: nothing to push/.test(text)) return { state: 'nothing', ci, at };
	return { state: 'pushed', ci, at };
}

export interface GitStatus {
	branch?: string;
	commits?: number; // since the session base
	dirty?: number; // changed files in the working tree
}

export function gitStatus(repo: string | undefined, baseSha: string | undefined): GitStatus {
	if (!repo || !existsSync(repo)) return {};
	const branch = run('git', ['-C', repo, 'rev-parse', '--abbrev-ref', 'HEAD'])?.trim();
	let commits: number | undefined;
	if (baseSha === 'root') commits = Number.parseInt(run('git', ['-C', repo, 'rev-list', '--count', 'HEAD']) ?? '', 10);
	else if (baseSha) commits = Number.parseInt(run('git', ['-C', repo, 'rev-list', '--count', `${baseSha}..HEAD`]) ?? '', 10);
	const porcelain = run('git', ['-C', repo, 'status', '--porcelain']);
	const dirty = porcelain === undefined ? undefined : porcelain.split('\n').filter(Boolean).length;
	return { branch, commits: Number.isFinite(commits) ? commits : undefined, dirty };
}

export function watchdogAlive(stateDir: string): boolean {
	const pid = Number.parseInt(readText(join(stateDir, 'watchdog.pid')).trim(), 10);
	if (!pid) return false;
	try {
		process.kill(pid, 0);
	} catch (error) {
		if ((error as NodeJS.ErrnoException).code !== 'EPERM') return false;
	}
	const cmd = run('ps', ['-p', String(pid), '-o', 'command=']) ?? '';
	return cmd.includes('watchdog.sh');
}

export interface Status {
	alive: boolean;
	verify: VerifyStatus;
	review: ReviewStatus;
	push: PushStatus;
	git: GitStatus;
	hookBlocks: number;
	reviewBlocks: number;
	watchdog: boolean;
	watchdogLast?: string;
	stopRequested: boolean; // pawl stop --after-milestone is pending
	runState?: RunState; // written by the watchdog, the hooks and pawl stop
}

// state/<s>/run-state: "<state>\t<since>\t<detail>"
// states: working | waiting | limit | idle | finished | stopped | ended | crashed
export interface RunState {
	state: string;
	since?: string;
	detail?: string;
}

export function parseRunState(text: string): RunState | undefined {
	const [state, since, detail] = text.trim().split('\t');
	return state ? { state, since: since || undefined, detail: detail || undefined } : undefined;
}

// The Stop hook writes hook-last ("finished ..." or "aborted ..."); an abort newer than the last check log
// means that check's result was lost (hook timeout) and must not show as passed.
export function withHookAbort(v: VerifyStatus, hookLast: string): VerifyStatus {
	const text = readText(hookLast);
	const at = mtime(hookLast);
	if (!text.startsWith('aborted') || !at) return v;
	if (v.at && v.at.getTime() > at.getTime() + 1000) return v;
	return { state: 'aborted', at, failedSteps: 'hook timeout' };
}

export function readStatus(meta: SessionMeta, alive: boolean): Status {
	const sd = meta.stateDir;
	const verifyLog = join(sd, 'last-verify.log');
	const reviewMd = join(sd, 'review.md');
	const pushLog = join(sd, 'last-push.log');
	const wdLines = readText(join(sd, 'watchdog.log'), 16 * 1024).trimEnd().split('\n');
	return {
		alive,
		verify: withHookAbort(parseVerifyLog(readText(verifyLog), mtime(verifyLog)), join(sd, 'hook-last')),
		review: parseReviewMd(readText(reviewMd), meta.reviewer, existsSync(reviewMd), mtime(reviewMd)),
		push: parsePushLog(readText(pushLog), meta.autoPush, mtime(pushLog)),
		git: gitStatus(meta.repo, meta.baseSha),
		hookBlocks: readInt(join(sd, 'hook-blocks')),
		reviewBlocks: readInt(join(sd, 'review-blocks')),
		watchdog: watchdogAlive(sd),
		watchdogLast: wdLines[wdLines.length - 1] || undefined,
		runState: parseRunState(readText(join(sd, 'run-state'))),
		stopRequested: existsSync(join(sd, 'stop-requested')),
	};
}

// ---------------------------------------------------------------------------------------------------
// the Claude pane
// ---------------------------------------------------------------------------------------------------
export function capturePane(session: string, history = 1000): string[] | undefined {
	const out = run('tmux', ['capture-pane', '-p', '-e', '-t', paneTarget(session), '-S', `-${history}`], 2000);
	if (out === undefined) return undefined;
	const lines = out.replace(/\n$/, '').split('\n');
	while (lines.length > 0 && stripAnsi(lines[lines.length - 1]).trim() === '') lines.pop();
	return lines;
}

export function stripAnsi(s: string): string {
	// eslint-disable-next-line no-control-regex
	return s.replace(/\u001B\[[0-?]*[ -/]*[@-~]|\u001B\][^\u0007\u001B]*(?:\u0007|\u001B\\)/g, '');
}

// Same patterns as watchdog.sh: an open question or approval prompt in the last lines.
export function looksLikePrompt(lines: string[]): boolean {
	const tail = lines.slice(-15).map(stripAnsi).join('\n');
	// After Claude ended, its last dialog can still be on screen: nothing is waiting for an answer then
	if (/^claude exited \(exit \d+\)/m.test(tail)) return false;
	return /Do you want to|Do you trust|one you trust|\(y\/n\)|\[Y\/n\]|Enter to confirm|Esc to cancel|Esc to (close|dismiss|skip)/i.test(tail);
}

export function clientsAttached(session: string): number {
	const out = run('tmux', ['list-clients', '-t', sessionTarget(session), '-F', '#{client_name}']);
	return out ? out.split('\n').filter(Boolean).length : 0;
}

export function sendToClaude(session: string, text: string): boolean {
	if (run('tmux', ['send-keys', '-t', paneTarget(session), '-l', text]) === undefined) return false;
	// Claude Code needs a short pause before Enter, otherwise the text can end up as a paste without submit
	setTimeout(() => run('tmux', ['send-keys', '-t', paneTarget(session), 'Enter']), 400);
	return true;
}

// Presses one key in Claude's pane (e.g. Enter to confirm a dialog such as "Do you trust this folder?").
export function sendKeyToClaude(session: string, key: string): boolean {
	return run('tmux', ['send-keys', '-t', paneTarget(session), key]) !== undefined;
}

// Fit Claude's tmux window to the panel while no terminal is attached, so its layout is not cut off.
// resize-window switches the window to window-size=manual; releaseClaudeSize() undoes that again.
export function fitClaude(session: string, cols: number, rows: number): void {
	run('tmux', ['resize-window', '-t', paneTarget(session), '-x', String(cols), '-y', String(rows)]);
}

export function releaseClaudeSize(session: string): void {
	run('tmux', ['set-option', '-w', '-u', '-t', paneTarget(session), 'window-size']);
}

export function logFiles(stateDir: string) {
	return {
		verify: join(stateDir, 'last-verify.log'),
		reviewMd: join(stateDir, 'review.md'),
		reviewLog: join(stateDir, 'review.log'),
		push: join(stateDir, 'last-push.log'),
		watchdog: join(stateDir, 'watchdog.log'),
		watchdogOut: join(stateDir, 'watchdog.out'),
		notes: join(stateDir, 'notes', 'assumptions.md'),
	};
}

export function repoName(meta: SessionMeta): string {
	return meta.repo ? basename(meta.repo) : meta.session.replace(/^(pawl|ac)-/, '');
}
