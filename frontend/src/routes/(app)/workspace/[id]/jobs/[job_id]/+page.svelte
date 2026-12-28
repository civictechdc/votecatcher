<script lang="ts">
	import { page } from "$app/state";
	import { jobs } from "#lib/stores/jobs.ts";
	import { campaigns } from "#lib/stores/campaigns.ts";
	import { Button, LoadingSpinner, ErrorDisplay } from "#lib/components/ui/index.ts";
	import { onMount } from "svelte";
	import type { PageProps } from "./$types";
	import type { JobResponse } from "#lib/api/generated/index.ts";

	let { data }: PageProps = $props();

	let campaignId = $derived(page.params.id);
	let jobId = $derived(page.params.job_id);

	onMount(() => {
		campaigns.fetchAll();
	});

	// Keyed on the job id and server data, not onMount: client-side navigation
	// between job pages (jobs/1 → jobs/2) reuses this component, so seeding,
	// the client-fetch fallback, and the SSE stream must re-bind per job. The
	// server load already fetched the job when it could; seed the store from
	// it and skip the initial client-side GET. Otherwise fall back to a
	// client-side fetch. The cleanup disconnects the previous job's stream.
	//
	// The fallback fetch is async and can resolve after this effect re-ran for
	// a different job (or after unmount), and the store's fetch writes
	// `currentJob` unconditionally when it resolves — so each run carries a
	// token that the async path re-checks after every await before touching
	// the store again.
	let jobBindToken = 0;
	let bindingDisposed = false;
	let boundJob: JobResponse | null = null;

	$effect(() => {
		const id = jobId;
		const campaign = campaignId;
		if (!id) return;

		jobBindToken++;
		bindingDisposed = false;

		if (data.job) {
			boundJob = data.job;
			jobs.seed(data.job);
		} else {
			boundJob = null;
			fetchJobFromClient(id, campaign, jobBindToken);
		}

		jobs.connectToJob(id);
		return () => {
			bindingDisposed = true;
			jobs.disconnect();
		};
	});

	// Client-side fallback for when the server load couldn't produce the job
	// (deadline / outage fall-through). The unscoped client endpoint can return
	// a job belonging to a different campaign; treat that as not found via the
	// page's not-found placeholder, mirroring the server guard's 404 for a
	// campaign/job mismatch.
	async function fetchJobFromClient(id: string, campaign: string | undefined, token: number) {
		const job = await jobs.fetch(parseInt(id)).catch(() => null);
		if (bindingDisposed) return; // Unmounted: never touch the store.
		if (token !== jobBindToken) {
			// Stale resolution: the store already wrote this job's data
			// unconditionally, so re-apply the binding that is current now.
			// When the current job is itself a pending fallback fetch, its own
			// resolution overwrites this write shortly after.
			if (boundJob) jobs.seed(boundJob);
			return;
		}
		if (job && String(job.campaignId) !== String(campaign)) {
			jobs.disconnect();
			jobs.reset();
		}
	}

	async function handleCancel() {
		if (jobId) {
			await jobs.cancel(parseInt(jobId));
		}
	}

	function getStatusLabel(status: string): string {
		const labels: Record<string, string> = {
			NOT_STARTED: "Not Started",
			OCR_PENDING: "OCR Pending",
			OCR_STARTED: "OCR In Progress",
			OCR_COMPLETED: "OCR Completed",
			MATCHING_PENDING: "Matching Pending",
			MATCHING: "Matching In Progress",
			MATCHING_COMPLETED: "Completed",
			CANCELLED: "Cancelled",
			OCR_FAILED: "OCR Failed",
			OCR_TIMEOUT: "OCR Timeout",
			MATCHING_ERROR: "Matching Error",
		};
		return labels[status] || status;
	}

	function getStatusPhase(
		status: string,
	): "pending" | "ocr" | "matching" | "completed" | "error" | "cancelled" {
		if (status === "CANCELLED") return "cancelled";
		if (["OCR_FAILED", "OCR_TIMEOUT", "MATCHING_ERROR"].includes(status)) return "error";
		if (status === "MATCHING_COMPLETED") return "completed";
		if (["MATCHING", "MATCHING_PENDING"].includes(status)) return "matching";
		if (["OCR_STARTED", "OCR_PENDING", "OCR_COMPLETED"].includes(status)) return "ocr";
		return "pending";
	}

	const statusSteps = [
		{ key: "pending", label: "Pending" },
		{ key: "ocr", label: "OCR Processing" },
		{ key: "matching", label: "Matching" },
		{ key: "completed", label: "Completed" },
	] as const;

	function getStepStyle(
		stepKey: string,
		jobStatus: string,
	): { bgClass: string; textClass: string } {
		const currentPhase = getStatusPhase(jobStatus);
		const stepIndex = statusSteps.findIndex((s) => s.key === currentPhase);
		const stepOrder = statusSteps.findIndex((s) => s.key === stepKey);
		const isActive = stepKey === currentPhase;
		const isCompleted =
			stepIndex > stepOrder || (currentPhase === "completed" && stepKey !== "completed");
		const isError = currentPhase === "error" && isActive;
		const isCancelled = currentPhase === "cancelled";

		if (isError) return { bgClass: "bg-red-500", textClass: "text-red-600 font-medium" };
		if (isCancelled) return { bgClass: "bg-slate-300", textClass: "text-slate-500" };
		if (isCompleted) return { bgClass: "bg-green-500", textClass: "text-slate-500" };
		if (isActive) return { bgClass: "bg-blue-500", textClass: "text-blue-600 font-medium" };
		return { bgClass: "bg-slate-200", textClass: "text-slate-500" };
	}

	function isActiveStatus(status: string): boolean {
		return ["NOT_STARTED", "OCR_PENDING", "OCR_STARTED", "MATCHING_PENDING", "MATCHING"].includes(
			status,
		);
	}

	function formatDate(date: Date | string | null | undefined): string {
		if (!date) return "-";
		const d = typeof date === "string" ? new Date(date) : date;
		return d.toLocaleString();
	}

	function formatDuration(startedAt: Date | string | null, endedAt: Date | string | null): string {
		if (!startedAt || !endedAt) return "-";
		const start = typeof startedAt === "string" ? new Date(startedAt) : startedAt;
		const end = typeof endedAt === "string" ? new Date(endedAt) : endedAt;
		const diffMs = end.getTime() - start.getTime();
		if (diffMs < 1000) return `${diffMs}ms`;
		const diffSeconds = Math.floor(diffMs / 1000);
		if (diffSeconds < 60) return `${diffSeconds}s`;
		const diffMinutes = Math.floor(diffSeconds / 60);
		if (diffMinutes < 60) {
			const secs = diffSeconds % 60;
			return secs > 0 ? `${diffMinutes}m ${secs}s` : `${diffMinutes}m`;
		}
		const diffHours = Math.floor(diffMinutes / 60);
		if (diffHours < 24) {
			const mins = diffMinutes % 60;
			return mins > 0 ? `${diffHours}h ${mins}m` : `${diffHours}h`;
		}
		const diffDays = Math.floor(diffHours / 24);
		const hrs = diffHours % 24;
		return hrs > 1 ? `${diffDays}d ${hrs}h` : `${diffDays}d`;
	}

	function isTerminalStatus(status: string): boolean {
		return [
			"MATCHING_COMPLETED",
			"CANCELLED",
			"OCR_FAILED",
			"OCR_TIMEOUT",
			"MATCHING_ERROR",
		].includes(status);
	}

	const campaign = $derived($campaigns.campaigns.find((c) => String(c.id) === String(campaignId)));
</script>

<svelte:head>
	<title>
		Job #{jobId} — {campaign?.uniqueName || campaign?.title || "Campaign"} — Votecatcher
	</title>
	<meta name="description" content="Job status and progress details." />
</svelte:head>

<div class="space-y-6">
	<div>
		<nav class="mb-2 text-sm text-slate-500">
			<a href="/workspace/{campaignId}" class="hover:text-slate-700">Dashboard</a>
			<span class="mx-2">/</span>
			<a href="/workspace/{campaignId}/jobs" class="hover:text-slate-700">Jobs</a>
			<span class="mx-2">/</span>
			<span class="text-slate-900">Job #{jobId}</span>
		</nav>
		<h1 class="text-3xl font-bold text-slate-900">Job Status</h1>
		<p class="mt-1 text-slate-600">{campaign?.uniqueName || campaign?.title || "Campaign"}</p>
	</div>

	{#if $jobs.error}
		<ErrorDisplay title="Error loading job" message={$jobs.error} />
	{:else if $jobs.loading}
		<div class="flex items-center justify-center p-12">
			<LoadingSpinner size="lg" />
		</div>
	{:else if $jobs.currentJob}
		<div class="grid gap-6 md:grid-cols-2">
			<div class="rounded-lg border border-slate-200 bg-white p-6">
				<div class="space-y-4">
					<div>
						<p class="text-sm font-medium text-slate-600">Status</p>
						<p class="mt-1 text-2xl font-semibold text-slate-900">
							{getStatusLabel($jobs.currentJob.status)}
						</p>
					</div>

					<div class="space-y-2">
						<p class="text-sm font-medium text-slate-700">Pipeline</p>
						<div class="flex items-center gap-1">
							{#each statusSteps as step}
								{@const style = getStepStyle(step.key, $jobs.currentJob.status)}
								<div class="flex-1">
									<div class="h-2 rounded-full transition-colors {style.bgClass}"></div>
									<p class="mt-1 text-xs text-center {style.textClass}">
										{step.label}
									</p>
								</div>
							{/each}
						</div>
					</div>

					{#if isActiveStatus($jobs.currentJob.status)}
						{#if !$jobs.sse.connected}
							<div class="flex items-center gap-2">
								<div class="h-2 w-2 rounded-full bg-amber-500 animate-pulse"></div>
								<span class="text-sm text-slate-600">Connecting...</span>
							</div>
						{/if}
						<div class="pt-4">
							<Button variant="danger" onclick={handleCancel}>Cancel Job</Button>
						</div>
					{/if}
				</div>
			</div>

			<div class="rounded-lg border border-slate-200 bg-white p-6">
				<h2 class="text-lg font-semibold text-slate-900">Job Details</h2>
				<dl class="mt-4 space-y-3">
					<div>
						<dt class="text-sm font-medium text-slate-600">Job ID</dt>
						<dd class="mt-1 text-sm text-slate-900">{$jobs.currentJob.jobId}</dd>
					</div>
					<div>
						<dt class="text-sm font-medium text-slate-600">Created At</dt>
						<dd class="mt-1 text-sm text-slate-900">
							{formatDate($jobs.currentJob.createdAt)}
						</dd>
					</div>
					{#if $jobs.currentJob.startedAt}
						<div>
							<dt class="text-sm font-medium text-slate-600">Started At</dt>
							<dd class="mt-1 text-sm text-slate-900">
								{formatDate($jobs.currentJob.startedAt)}
							</dd>
						</div>
					{/if}
					{#if isTerminalStatus($jobs.currentJob.status) && $jobs.currentJob.endedAt}
						<div>
							<dt class="text-sm font-medium text-slate-600">Ended At</dt>
							<dd class="mt-1 text-sm text-slate-900">
								{formatDate($jobs.currentJob.endedAt)}
							</dd>
						</div>
					{/if}
					{#if
						isTerminalStatus($jobs.currentJob.status) &&
						$jobs.currentJob.startedAt &&
						$jobs.currentJob.endedAt
					}
						<div>
							<dt class="text-sm font-medium text-slate-600">Duration</dt>
							<dd class="mt-1 text-sm text-slate-900">
								{formatDuration($jobs.currentJob.startedAt, $jobs.currentJob.endedAt)}
							</dd>
						</div>
					{/if}
					{#if $jobs.currentJob.providerName}
						<div>
							<dt class="text-sm font-medium text-slate-600">Provider</dt>
							<dd class="mt-1 text-sm text-slate-900">{$jobs.currentJob.providerName}</dd>
						</div>
					{/if}
					{#if $jobs.currentJob.providerModel}
						<div>
							<dt class="text-sm font-medium text-slate-600">Model</dt>
							<dd class="mt-1 text-sm text-slate-900">{$jobs.currentJob.providerModel}</dd>
						</div>
					{/if}
					{#if
						$jobs.currentJob.status === "MATCHING_COMPLETED" &&
						($jobs.currentJob.cachedOcrCount != null || $jobs.currentJob.newOcrCount != null)
					}
						<div>
							<dt class="text-sm font-medium text-slate-600">OCR Processing</dt>
							<dd class="mt-1 text-sm">
								{#if $jobs.currentJob.newOcrCount != null && $jobs.currentJob.newOcrCount > 0}
									<span class="text-green-700">{$jobs.currentJob.newOcrCount} new</span>
								{/if}
								{#if $jobs.currentJob.cachedOcrCount != null && $jobs.currentJob.cachedOcrCount > 0}
									{#if $jobs.currentJob.newOcrCount != null && $jobs.currentJob.newOcrCount > 0}
										<span class="text-slate-400 mx-1">·</span>
									{/if}
									<span class="text-amber-700">{$jobs.currentJob.cachedOcrCount} cached</span>
								{/if}
								{#if $jobs.currentJob.forceReprocess}
									<span class="ml-2 px-1.5 py-0.5 text-xs bg-blue-100 text-blue-700 rounded">
										re-processed
									</span>
								{/if}
							</dd>
						</div>
					{/if}
					{#if $jobs.currentJob.errorMessage}
						<div>
							<dt class="text-sm font-medium text-red-600">Error</dt>
							<dd class="mt-1 text-sm text-red-900">{$jobs.currentJob.errorMessage}</dd>
						</div>
					{/if}
				</dl>
			</div>
		</div>
	{:else}
		<div class="rounded-lg border border-slate-200 bg-white p-12 text-center">
			<p class="text-slate-600">Job not found</p>
		</div>
	{/if}
</div>
