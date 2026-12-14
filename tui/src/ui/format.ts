// Small text helpers: clock time, "time ago" and soft wrapping.

export function hhmm(d?: Date): string {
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
