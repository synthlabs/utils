<script lang="ts">
	import type { Snippet } from 'svelte';

	interface Props {
		active: boolean;
		delayMs?: number;
		class?: string;
		children: Snippet;
	}

	let { active, delayMs = 0, class: className = '', children }: Props = $props();
</script>

<span
	class={['icon-morph-layer', className]}
	data-active={active ? 'true' : 'false'}
	style:--icon-morph-delay={`${delayMs}ms`}
>
	{@render children()}
</span>

<style>
	.icon-morph-layer {
		position: absolute;
		inset: 0;
		display: flex;
		align-items: center;
		justify-content: center;
		opacity: 0;
		transform: scale(0.72);
		transition:
			opacity 240ms ease,
			transform 300ms cubic-bezier(0.16, 1, 0.3, 1);
	}

	.icon-morph-layer[data-active='true'] {
		opacity: 1;
		transform: scale(1);
		transition:
			opacity 240ms ease var(--icon-morph-delay, 0ms),
			transform 300ms cubic-bezier(0.16, 1, 0.3, 1) var(--icon-morph-delay, 0ms);
	}

	@media (prefers-reduced-motion: reduce) {
		.icon-morph-layer,
		.icon-morph-layer[data-active='true'] {
			transition: none;
		}
	}
</style>
