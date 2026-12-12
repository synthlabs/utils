import { beforeEach, describe, expect, it, vi } from 'vitest';
import type { DownloadEvent } from '@tauri-apps/plugin-updater';

const mocks = vi.hoisted(() => ({
	check: vi.fn(),
	openUrl: vi.fn(),
	relaunch: vi.fn(),
	toastCustom: vi.fn(),
	toastDismiss: vi.fn(),
	logError: vi.fn(),
	logWarn: vi.fn(),
	logInfo: vi.fn()
}));

vi.mock('@tauri-apps/plugin-updater', () => ({
	check: mocks.check
}));

vi.mock('@tauri-apps/plugin-opener', () => ({
	openUrl: mocks.openUrl
}));

vi.mock('@tauri-apps/plugin-process', () => ({
	relaunch: mocks.relaunch
}));

vi.mock('svelte-sonner', () => ({
	toast: {
		custom: mocks.toastCustom,
		dismiss: mocks.toastDismiss
	}
}));

vi.mock('../log', () => ({
	default: {
		error: mocks.logError,
		warn: mocks.logWarn,
		info: mocks.logInfo
	}
}));

import { checkForAppUpdates, type UpdateHandle } from './index';

function availableUpdate(overrides: Partial<UpdateHandle> = {}): UpdateHandle {
	return {
		version: '0.3.0',
		download: vi.fn().mockImplementation(async (onEvent?: (event: DownloadEvent) => void) => {
			onEvent?.({ event: 'Started', data: { contentLength: 100 } });
			onEvent?.({ event: 'Progress', data: { chunkLength: 50 } });
			onEvent?.({ event: 'Finished' });
		}),
		install: vi.fn().mockResolvedValue(undefined),
		close: vi.fn().mockResolvedValue(undefined),
		...overrides
	};
}

describe('checkForAppUpdates', () => {
	beforeEach(() => {
		vi.clearAllMocks();
		mocks.relaunch.mockResolvedValue(undefined);
	});

	it('does not show a toast when no update is available', async () => {
		mocks.check.mockResolvedValue(null);

		const ctrl = await checkForAppUpdates('https://example.com/releases/latest');

		expect(ctrl).toBeNull();
		expect(mocks.toastCustom).not.toHaveBeenCalled();
		expect(mocks.logInfo).toHaveBeenCalledWith('No update available');
	});

	it('retries a failed background check quietly and clears status after recovery', async () => {
		vi.useFakeTimers();
		try {
			mocks.check.mockRejectedValueOnce(new Error('offline')).mockResolvedValueOnce(null);
			const onStatus = vi.fn();
			const completed = checkForAppUpdates('https://example.com/releases/latest', {
				onStatus
			});
			await vi.advanceTimersByTimeAsync(16000);
			await completed;
			expect(mocks.check).toHaveBeenCalledTimes(2);
			expect(mocks.check).toHaveBeenLastCalledWith({ timeout: 30000 });
			expect(onStatus).toHaveBeenLastCalledWith({ error: null });
			expect(mocks.logError).not.toHaveBeenCalled();
		} finally {
			vi.useRealTimers();
		}
	});

	it('cancels a pending retry without another update request', async () => {
		vi.useFakeTimers();
		try {
			mocks.check.mockRejectedValue(new Error('offline'));
			const abort = new AbortController();
			const completed = checkForAppUpdates('https://example.com/releases/latest', {
				signal: abort.signal
			});
			await vi.advanceTimersByTimeAsync(0);
			abort.abort();
			await completed;
			await vi.advanceTimersByTimeAsync(300000);
			expect(mocks.check).toHaveBeenCalledOnce();
		} finally {
			vi.useRealTimers();
		}
	});

	it('downloads, respects beats, counts down, and relaunches on non-Windows', async () => {
		vi.useFakeTimers();
		try {
			const update = availableUpdate();
			mocks.check.mockResolvedValue(update);
			const relaunch = vi.fn().mockResolvedValue(undefined);

			const ctrl = await checkForAppUpdates('https://example.com/releases/latest', {
				isWindows: false,
				relaunch,
				downloadBeatMs: 850,
				installBeatMs: 700,
				countdownMs: 5000,
				restartingBeatMs: 300,
				now: () => Date.now()
			});
			expect(ctrl).not.toBeNull();
			expect(ctrl!.phase).toBe('available');

			const run = ctrl!.triggerPrimaryAction();
			await vi.advanceTimersByTimeAsync(0);
			expect(ctrl!.phase).toBe('downloading');
			expect(ctrl!.downloadPercent).toBe(100);
			expect(update.install).not.toHaveBeenCalled();

			await vi.advanceTimersByTimeAsync(850);
			expect(ctrl!.phase).toBe('installing');
			expect(update.install).toHaveBeenCalledOnce();

			await vi.advanceTimersByTimeAsync(700);
			expect(ctrl!.phase).toBe('restarting');
			expect(ctrl!.remainingSeconds).toBe(5);
			expect(relaunch).not.toHaveBeenCalled();

			await vi.advanceTimersByTimeAsync(5000);
			expect(ctrl!.relaunching).toBe(true);
			await vi.advanceTimersByTimeAsync(300);
			await run;
			expect(relaunch).toHaveBeenCalledOnce();
		} finally {
			vi.useRealTimers();
		}
	});

	it('runs countdown before install on Windows to preserve Release notes window', async () => {
		vi.useFakeTimers();
		try {
			const order: string[] = [];
			const update = availableUpdate({
				download: vi.fn().mockImplementation(async () => {
					order.push('download');
				}),
				install: vi.fn().mockImplementation(async () => {
					order.push('install');
				})
			});
			mocks.check.mockResolvedValue(update);

			const ctrl = await checkForAppUpdates('https://example.com/releases/latest', {
				isWindows: true,
				downloadBeatMs: 100,
				countdownMs: 500,
				now: () => Date.now()
			});

			const run = ctrl!.triggerPrimaryAction();
			await vi.advanceTimersByTimeAsync(100);
			expect(ctrl!.phase).toBe('restarting');
			expect(update.install).not.toHaveBeenCalled();

			await vi.advanceTimersByTimeAsync(500);
			await run;
			expect(order).toEqual(['download', 'install']);
			expect(mocks.relaunch).not.toHaveBeenCalled();
		} finally {
			vi.useRealTimers();
		}
	});

	it('opens an external update URL without installing or relaunching', async () => {
		const update = availableUpdate();
		mocks.check.mockResolvedValue(update);
		mocks.openUrl.mockResolvedValue(undefined);

		const ctrl = await checkForAppUpdates('https://example.com/releases/latest', {
			updateAction: {
				kind: 'external',
				label: 'Update via package manager',
				url: 'https://aur.archlinux.org/packages/pepo-bin'
			}
		});
		await ctrl!.triggerPrimaryAction();

		expect(ctrl!.primaryActionLabel).toBe('Update via package manager');
		expect(mocks.openUrl).toHaveBeenCalledWith('https://aur.archlinux.org/packages/pepo-bin');
		expect(update.download).not.toHaveBeenCalled();
		expect(mocks.relaunch).not.toHaveBeenCalled();
	});

	it('delegates install errors to onError and dismisses the toast', async () => {
		const error = new Error('install boom');
		const update = availableUpdate({
			download: vi.fn().mockRejectedValue(error)
		});
		mocks.check.mockResolvedValue(update);
		const onError = vi.fn();

		const ctrl = await checkForAppUpdates('https://example.com/releases/latest', {
			onError,
			downloadBeatMs: 0
		});
		await ctrl!.triggerPrimaryAction();

		expect(onError).toHaveBeenCalledWith(error, 'install');
		expect(mocks.toastDismiss).toHaveBeenCalledWith('app-update-available');
	});
});
