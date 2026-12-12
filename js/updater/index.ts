export {
	checkForAppUpdates,
	detectWindowsDesktop,
	UpdateToastController,
	UPDATE_TOAST_ID,
	DEFAULT_TOAST_DURATION_MS,
	DEFAULT_DOWNLOAD_BEAT_MS,
	DEFAULT_INSTALL_BEAT_MS,
	DEFAULT_RESTARTING_BEAT_MS,
	DEFAULT_RESTART_COUNTDOWN_MS,
	DEFAULT_COUNTDOWN_TICK_MS,
	ERROR_TOAST_DURATION_MS,
	DEFAULT_UPDATE_COPY,
	type UpdatePhase,
	type UpdateErrorStage,
	type UpdateErrorHandler,
	type UpdateAction,
	type UpdateHandle,
	type UpdateToastCopy,
	type CheckForAppUpdatesOptions,
	type UpdateToastControllerOptions
} from './controller.svelte';
export { default as UpdateToast } from './UpdateToast.svelte';
