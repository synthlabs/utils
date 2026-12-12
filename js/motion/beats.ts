export const DEFAULT_SPINNER_DELAY_MS = 300;
export const DEFAULT_WORKING_BEAT_MS = 850;
export const DEFAULT_DOWNLOAD_BEAT_MS = 850;
export const DEFAULT_INSTALL_BEAT_MS = 700;
export const DEFAULT_RESTARTING_BEAT_MS = 300;
export const DEFAULT_CHECK_DRAW_MS = 380;
export const DEFAULT_SAVED_HOLD_MS = 1800;
export const DEFAULT_SAVED_DWELL_MS = DEFAULT_CHECK_DRAW_MS + DEFAULT_SAVED_HOLD_MS;

export function remainingBeatMs(startedAt: number, minimumMs: number, now = Date.now()): number {
	const elapsed = Math.max(0, now - startedAt);
	return Math.max(0, minimumMs - elapsed);
}

export class BeatTimer {
	private timer: ReturnType<typeof setTimeout> | null = null;
	private finish: ((completed: boolean) => void) | null = null;
	private disposed = false;
	private readonly nowFn: () => number;

	constructor(now: () => number = () => Date.now()) {
		this.nowFn = now;
	}

	wait(ms: number): Promise<boolean> {
		if (this.disposed) return Promise.resolve(false);
		if (ms <= 0) return Promise.resolve(true);

		this.clear(false);
		return new Promise<boolean>((resolve) => {
			this.finish = resolve;
			this.timer = setTimeout(() => {
				this.clear(!this.disposed);
			}, ms);
		});
	}

	waitRemaining(startedAt: number, minimumMs: number): Promise<boolean> {
		return this.wait(remainingBeatMs(startedAt, minimumMs, this.nowFn()));
	}

	clear(completed = false): void {
		if (this.timer !== null) {
			clearTimeout(this.timer);
			this.timer = null;
		}
		const resolve = this.finish;
		this.finish = null;
		resolve?.(completed);
	}

	dispose(): void {
		this.disposed = true;
		this.clear(false);
	}
}
