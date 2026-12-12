<script lang="ts">
	import type { Snippet } from 'svelte';
	import type { HTMLAttributes } from 'svelte/elements';

	interface Props extends HTMLAttributes<HTMLDivElement> {
		open: boolean;
		axis?: 'x' | 'y';
		enterDelayMs?: number;
		class?: string;
		innerClass?: string;
		children: Snippet;
	}

	let {
		open,
		axis = 'x',
		enterDelayMs = 0,
		class: className = '',
		innerClass = '',
		children,
		...restProps
	}: Props = $props();
</script>

<div
	{...restProps}
	class={['morph-slot', axis === 'y' ? 'morph-slot-y' : 'morph-slot-x', className]}
	data-open={open ? 'true' : 'false'}
	aria-hidden={!open || undefined}
	style:--morph-enter-delay={`${enterDelayMs}ms`}
>
	<div class={['min-h-0 min-w-0 overflow-hidden', innerClass]}>
		{@render children()}
	</div>
</div>

<style>
	.morph-slot {
		display: grid;
		opacity: 0;
		pointer-events: none;
	}

	.morph-slot-x {
		grid-template-columns: 0fr;
		transition:
			grid-template-columns 220ms cubic-bezier(0.4, 0, 1, 1),
			opacity 160ms ease;
	}

	.morph-slot-x[data-open='true'] {
		grid-template-columns: 1fr;
		opacity: 1;
		pointer-events: auto;
		transition:
			grid-template-columns 360ms cubic-bezier(0.16, 1, 0.3, 1) var(--morph-enter-delay, 0ms),
			opacity 240ms ease calc(var(--morph-enter-delay, 0ms) + 40ms);
	}

	.morph-slot-y {
		grid-template-rows: 0fr;
		transition:
			grid-template-rows 220ms cubic-bezier(0.4, 0, 1, 1),
			opacity 160ms ease;
	}

	.morph-slot-y[data-open='true'] {
		grid-template-rows: 1fr;
		opacity: 1;
		pointer-events: auto;
		transition:
			grid-template-rows 360ms cubic-bezier(0.16, 1, 0.3, 1) var(--morph-enter-delay, 0ms),
			opacity 240ms ease calc(var(--morph-enter-delay, 0ms) + 40ms);
	}

	@media (prefers-reduced-motion: reduce) {
		.morph-slot-x,
		.morph-slot-x[data-open='true'],
		.morph-slot-y,
		.morph-slot-y[data-open='true'] {
			transition: none;
		}
	}
</style>
