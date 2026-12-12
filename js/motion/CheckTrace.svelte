<script lang="ts">
	interface Props {
		active?: boolean;
		animate?: boolean;
		strokeWidth?: number;
		class?: string;
	}

	let {
		active = true,
		animate = false,
		strokeWidth = 2.25,
		class: className = 'size-4'
	}: Props = $props();
</script>

<svg
	viewBox="0 0 24 24"
	fill="none"
	stroke="currentColor"
	stroke-width={strokeWidth}
	stroke-linecap="round"
	stroke-linejoin="round"
	class={className}
	aria-hidden="true"
>
	<path
		data-check-trace
		data-active={active ? 'true' : 'false'}
		class={animate ? 'motion-check-trace motion-check-trace-animate' : 'motion-check-trace'}
		d="M20 6 9 17l-5-5"
		pathLength="100"
	/>
</svg>

<style>
	.motion-check-trace {
		stroke-dasharray: 100;
		stroke-dashoffset: 100;
		transition: stroke-dashoffset 320ms cubic-bezier(0.16, 1, 0.3, 1) 60ms;
	}

	.motion-check-trace[data-active='true'] {
		stroke-dashoffset: 0;
	}

	.motion-check-trace-animate {
		transition: none;
		animation: synth-check-draw 320ms cubic-bezier(0.16, 1, 0.3, 1) 60ms both;
	}

	@keyframes synth-check-draw {
		from {
			stroke-dashoffset: 100;
		}
		to {
			stroke-dashoffset: 0;
		}
	}

	@media (prefers-reduced-motion: reduce) {
		.motion-check-trace,
		.motion-check-trace-animate {
			transition: none;
			animation: none;
		}

		.motion-check-trace[data-active='true'],
		.motion-check-trace-animate {
			stroke-dashoffset: 0;
		}
	}
</style>
