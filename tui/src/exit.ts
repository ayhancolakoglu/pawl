// What the app asks main.tsx to do after it unmounts.
export type ExitAction =
	| { kind: 'quit' }
	| { kind: 'attach'; session: string }
	| { kind: 'pick' }
	| { kind: 'open'; session: string }
	| { kind: 'run'; args: string[]; session?: string };

// Sessions whose tmux window size the UI changed (main.tsx gives it back on exit and before attach).
export const fittedSessions = new Set<string>();
