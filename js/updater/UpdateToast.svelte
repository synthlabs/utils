<script lang="ts">
	import CircleAlert from '@lucide/svelte/icons/circle-alert';
	import ExternalLink from '@lucide/svelte/icons/external-link';
	import Info from '@lucide/svelte/icons/info';
	import LoaderCircle from '@lucide/svelte/icons/loader-circle';
	import CheckTrace from '../motion/CheckTrace.svelte';
	import IconMorph from '../motion/IconMorph.svelte';
	import IconMorphLayer from '../motion/IconMorphLayer.svelte';
	import MorphSlot from '../motion/MorphSlot.svelte';
	import type { UpdateToastController } from './controller.svelte';

	interface Props {
		controller: UpdateToastController;
		closeToast?: () => void;
	}

	let { controller }: Props = $props();

	let isAvailable = $derived(controller.phase === 'available');
	let isBusy = $derived(controller.phase === 'downloading' || controller.phase === 'installing');
	let isRestarting = $derived(controller.phase === 'restarting');
	let isError = $derived(controller.phase === 'error');
	let showReleaseNotes = $derived(controller.showReleaseNotes);
	let showProgressTrack = $derived(isBusy || isRestarting);
	let isIndeterminate = $derived(
		controller.phase === 'downloading' && controller.downloadPercent === null
	);
	let progressRatio = $derived.by(() => {
		if (controller.phase === 'downloading') {
			return controller.downloadPercent === null ? 0.35 : controller.downloadPercent / 100;
		}
		if (controller.phase === 'installing') return 1;
		if (controller.phase === 'restarting') return controller.countdownProgress;
		return 0;
	});
</script>

<section
	class="bg-popover text-popover-foreground border-border relative flex w-[min(26rem,calc(100vw-3rem))] items-center gap-3 overflow-hidden rounded-lg border px-3.5 py-3 shadow-lg select-none"
	aria-label="App update"
	data-update-toast
	data-update-phase={controller.phase}
>
	<IconMorph class="size-4">
		<IconMorphLayer active={isAvailable} class="text-primary">
			<Info class="size-4" />
		</IconMorphLayer>
		<IconMorphLayer active={isBusy} class="text-primary">
			<span class="update-spinner inline-flex">
				<LoaderCircle class="size-4" />
			</span>
		</IconMorphLayer>
		<IconMorphLayer active={isRestarting} class="text-primary">
			<CheckTrace active={isRestarting} class="size-4" />
		</IconMorphLayer>
		<IconMorphLayer active={isError} class="text-destructive">
			<CircleAlert class="size-4" />
		</IconMorphLayer>
	</IconMorph>

	<div
		class="min-w-0 flex-1 text-[13px] leading-snug font-medium tabular-nums"
		role="status"
		aria-live={isError ? 'assertive' : 'polite'}
		data-update-status
	>
		{controller.statusText}
	</div>

	<div class="flex shrink-0 items-center">
		<MorphSlot open={isAvailable} data-update-slot="available">
			<div class="flex items-center gap-1.5">
				<button
					type="button"
					class="border-input bg-background text-muted-foreground hover:bg-accent hover:text-foreground focus-visible:ring-ring inline-flex h-7 cursor-pointer items-center justify-center rounded-md border px-2.5 text-xs font-medium whitespace-nowrap transition-colors focus-visible:ring-2 focus-visible:outline-hidden"
					tabindex={isAvailable ? 0 : -1}
					disabled={!isAvailable}
					data-update-dismiss
					onclick={() => controller.dismiss()}
				>
					{controller.copy.dismiss}
				</button>
				<button
					type="button"
					class="bg-primary text-primary-foreground hover:bg-primary/90 focus-visible:ring-ring inline-flex h-7 cursor-pointer items-center justify-center rounded-md px-2.5 text-xs font-medium whitespace-nowrap transition-colors focus-visible:ring-2 focus-visible:outline-hidden"
					tabindex={isAvailable ? 0 : -1}
					disabled={!isAvailable}
					data-update-action
					onclick={() => void controller.triggerPrimaryAction()}
				>
					{controller.primaryActionLabel}
				</button>
			</div>
		</MorphSlot>

		<MorphSlot open={showReleaseNotes} enterDelayMs={120} data-update-slot="notes">
			<div class="flex items-center">
				<button
					type="button"
					class="border-input bg-background text-foreground hover:bg-accent focus-visible:ring-ring inline-flex h-7 cursor-pointer items-center justify-center gap-1 rounded-md border px-2.5 text-xs font-medium whitespace-nowrap transition-colors focus-visible:ring-2 focus-visible:outline-hidden"
					tabindex={showReleaseNotes ? 0 : -1}
					disabled={!showReleaseNotes}
					data-update-release-notes
					onclick={() => void controller.openReleaseNotes()}
				>
					<span>{controller.copy.releaseNotes}</span>
					<ExternalLink class="size-3 shrink-0 opacity-80" aria-hidden="true" />
				</button>
			</div>
		</MorphSlot>
	</div>

	<div
		class="update-progress-track bg-primary/15 pointer-events-none absolute inset-x-0 bottom-0 h-[2px] overflow-hidden"
		data-active={showProgressTrack ? 'true' : 'false'}
		data-phase={controller.phase}
		data-indeterminate={isIndeterminate ? 'true' : 'false'}
		aria-hidden="true"
	>
		<div
			class="update-progress-fill bg-primary h-full w-full"
			style:--update-progress={progressRatio}
		></div>
	</div>
</section>

<style>
	.update-spinner {
		animation: synth-update-spin 900ms linear infinite;
	}

	.update-progress-track {
		opacity: 0;
		transition: opacity 260ms ease;
	}

	.update-progress-track[data-active='true'] {
		opacity: 1;
		transition: opacity 320ms ease 80ms;
	}

	.update-progress-fill {
		transform-origin: left center;
		transform: scaleX(var(--update-progress, 0));
		transition:
			transform 180ms cubic-bezier(0.16, 1, 0.3, 1),
			opacity 200ms ease;
		will-change: transform;
	}

	.update-progress-track[data-phase='restarting'] .update-progress-fill {
		transition:
			transform 60ms linear,
			opacity 200ms ease;
	}

	.update-progress-track[data-phase='installing'] .update-progress-fill {
		animation: synth-update-pulse 1.2s ease-in-out infinite;
	}

	.update-progress-track[data-indeterminate='true'] .update-progress-fill {
		animation: synth-update-indeterminate 1.4s cubic-bezier(0.16, 1, 0.3, 1) infinite;
	}

	@keyframes synth-update-spin {
		from {
			transform: rotate(0deg);
		}
		to {
			transform: rotate(360deg);
		}
	}

	@keyframes synth-update-pulse {
		0%,
		100% {
			opacity: 0.45;
		}
		50% {
			opacity: 0.95;
		}
	}

	@keyframes synth-update-indeterminate {
		0% {
			transform: translateX(-100%) scaleX(0.35);
		}
		100% {
			transform: translateX(300%) scaleX(0.35);
		}
	}

	@media (prefers-reduced-motion: reduce) {
		.update-progress-track,
		.update-progress-track[data-active='true'],
		.update-progress-fill,
		.update-progress-track[data-phase='restarting'] .update-progress-fill {
			transition: none;
		}

		.update-spinner,
		.update-progress-track[data-phase='installing'] .update-progress-fill,
		.update-progress-track[data-indeterminate='true'] .update-progress-fill {
			animation: none;
		}
	}
</style>
