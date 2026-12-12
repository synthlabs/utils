<script lang="ts">
	import type { Snippet } from 'svelte';

	interface Props {
		class?: string;
		children: Snippet;
	}

	let { class: className = 'size-4', children }: Props = $props();
</script>

<span
	class={['relative inline-flex shrink-0 items-center justify-center', className]}
	aria-hidden="true"
>
	{@render children()}
</span>
