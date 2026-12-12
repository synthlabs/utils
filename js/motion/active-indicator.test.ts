import { afterEach, describe, expect, it, vi } from 'vitest';
import { ActiveIndicator, measureRelativeRect } from './active-indicator.svelte';

function makeElement(top: number, height: number, clientTop = 0): HTMLElement {
	return {
		clientTop,
		getBoundingClientRect: () =>
			({
				top,
				height,
				bottom: top + height,
				left: 0,
				right: 100,
				width: 100,
				x: 0,
				y: top,
				toJSON: () => ({})
			}) as DOMRect
	} as unknown as HTMLElement;
}

describe('ActiveIndicator', () => {
	afterEach(() => {
		vi.unstubAllGlobals();
	});

	it('measures relative rect accounting for container clientTop', () => {
		const container = makeElement(100, 300, 2);
		const item = makeElement(142, 32);
		expect(measureRelativeRect(container, item)).toEqual({ top: 40, height: 32 });
		expect(measureRelativeRect(container, makeElement(142, 0))).toBeNull();
	});

	it('snaps silently on first mount, slides on key change, and snaps on resize', () => {
		const queuedFrames: FrameRequestCallback[] = [];
		vi.stubGlobal('requestAnimationFrame', (cb: FrameRequestCallback) => {
			queuedFrames.push(cb);
			return queuedFrames.length;
		});
		vi.stubGlobal('cancelAnimationFrame', vi.fn());

		const indicator = new ActiveIndicator();
		const container = makeElement(10, 200);
		const first = makeElement(14, 32);
		const second = makeElement(50, 32);

		indicator.sync(container, '/', first);
		expect(indicator.visible).toBe(true);
		expect(indicator.sliding).toBe(false);
		expect(indicator.animatePresence).toBe(false);
		expect(indicator.top).toBe(4);
		expect(indicator.height).toBe(32);

		expect(queuedFrames).toHaveLength(1);
		queuedFrames.shift()?.(16);
		expect(indicator.animatePresence).toBe(true);

		indicator.sync(container, '/overlay', second);
		expect(indicator.visible).toBe(true);
		expect(indicator.sliding).toBe(true);
		expect(indicator.top).toBe(40);

		indicator.snap(container, '/overlay', makeElement(58, 36));
		expect(indicator.sliding).toBe(false);
		expect(indicator.top).toBe(48);
		expect(indicator.height).toBe(36);

		indicator.sync(container, null, null);
		expect(indicator.visible).toBe(false);
		expect(indicator.sliding).toBe(false);

		indicator.dispose();
		expect(indicator.animatePresence).toBe(false);
	});
});
