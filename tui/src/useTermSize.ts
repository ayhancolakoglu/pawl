import { useEffect, useState } from 'react';
import { useStdout } from 'ink';

// The terminal size, updated on resize.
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
