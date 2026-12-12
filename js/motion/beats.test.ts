import { describe, expect, it, vi } from 'vitest';
import { BeatTimer, remainingBeatMs } from './beats';

describe('remainingBeatMs', () => {
	it('computes the remaining duration clamped at zero', () => {
		expect(remainingBeatMs(1000, 850, 1200)).toBe(650);
		expect(remainingBeatMs(1000, 850, 2000)).toBe(0);
		expect(remainingBeatMs(1000, 850, 800)).toBe(850);
	});
});

describe('BeatTimer', () => {
	it('resolves immediately when ms <= 0', async () => {
		const timer = new BeatTimer();
		expect(await timer.wait(0)).toBe(true);
		expect(await timer.wait(-50)).toBe(true);
	});

	it('waits the remaining beat and resolves true on completion', async () => {
		vi.useFakeTimers();
		try {
			let now = 1000;
			const timer = new BeatTimer(() => now);
			now = 1250;
			const promise = timer.waitRemaining(1000, 850);
			let settled: boolean | null = null;
			void promise.then((value) => {
				settled = value;
			});
			await vi.advanceTimersByTimeAsync(599);
			expect(settled).toBeNull();
			await vi.advanceTimersByTimeAsync(1);
			expect(await promise).toBe(true);
		} finally {
			vi.useRealTimers();
		}
	});

	it('resolves false when cleared or disposed before finishing', async () => {
		vi.useFakeTimers();
		try {
			const timer = new BeatTimer();
			const first = timer.wait(500);
			timer.clear(false);
			expect(await first).toBe(false);

			const second = timer.wait(500);
			timer.dispose();
			expect(await second).toBe(false);
			expect(await timer.wait(100)).toBe(false);
		} finally {
			vi.useRealTimers();
		}
	});
});
