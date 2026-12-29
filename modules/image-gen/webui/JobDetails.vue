<script setup lang="ts">
import { computed } from "vue";
import type { Job } from "../lib/types";
import { formatSeconds, type useJobTiming } from "../lib/timing";

// What was sent for this job, noted when Generate was pressed.
export interface Submitted {
    jobId: string; recipe: string; files: Record<string, string>; style: string; inputs: string; request: any;
}
const props = defineProps<{ job: Job; now: number; status: string; timing: ReturnType<typeof useJobTiming>; submitted: Submitted | null; saved: string; folder: string }>();

const running = computed(() => ["queued", "generating"].includes(props.job.status));
const elapsed = computed(() => props.job.started ? ((props.job.completed || props.now) - props.job.started) / 1000 : 0);
const base = (path: string): string => path.split("/").pop() || path;
type Row = [string, string | number | undefined | null | false];
const shown = (rows: Row[]) => rows.filter(([, v]) => v !== undefined && v !== null && v !== false && v !== "");

const time = computed(() => {
    const t = props.timing;
    const left = running.value && t.perStep !== null && t.ended === null ? t.perStep * (t.steps - t.step) : null;
    const drawn = t.started !== null ? ((t.ended ?? elapsed.value * 1000) - t.started) / 1000 : null;
    return shown([
        ["Status", props.status],
        ["Queue position", props.job.status === "queued" && (props.job.queue_position ?? 0)],
        ["Started", props.job.started ? new Date(props.job.started).toLocaleTimeString() : ""],
        ["Elapsed", formatSeconds(elapsed.value)],
        ["Step", t.steps ? `${t.ended !== null && props.job.status !== "cancelled" ? t.steps : t.step} of ${t.steps}` : ""],
        ["Average per step", t.perStep !== null && formatSeconds(t.perStep)],
        ["Time left for steps", left !== null && `about ${formatSeconds(left)}`],
        ["Loading and step 1", t.started !== null && formatSeconds(t.started / 1000)],
        ["Other steps", drawn !== null && t.steps > 1 && formatSeconds(drawn)],
        ["Finishing", t.ended !== null && !running.value && formatSeconds(elapsed.value - t.ended / 1000)],
    ]);
});
const slots: Record<string, string> = { diffusion_model: "Model file", llm: "Text encoder", t5xxl: "Text encoder", vae: "VAE" };
const settings = computed(() => {
    const s = props.submitted;
    if (!s || s.jobId !== props.job.id) return [];
    const r = s.request, p = r.sample_params || {}, g = p.guidance || {};
    return shown([
        ["Recipe", s.recipe],
        ...Object.entries(s.files).filter(([, f]) => f).map(([k, f]): Row => [slots[k] || k, base(f)]),
        ["Size", `${r.width} × ${r.height}`],
        ["Steps", p.sample_steps ?? "set by the recipe"],
        ["CFG", g.txt_cfg],
        ["Sampler", p.sample_method || "default"],
        ["Scheduler", p.scheduler || "default"],
        ["Seed", r.seed],
        ["Pictures", (r.batch_count || 1) > 1 && r.batch_count],
        ["Input", s.inputs],
        ["Strength", Boolean(r.init_image) && r.strength],
        ["Style", s.style],
        ["LoRAs", (r.lora || []).map((l: any) => `${base(l.path).replace(/\.safetensors$/, "")} (${l.multiplier})`).join(", ")],
    ]);
});
const prompt = computed(() => props.submitted?.jobId === props.job.id ? props.submitted.request : null);
</script>

<template>
    <div class="job-details">
        <p v-if="job.error?.message" class="job-details__error">{{ job.error.message }}</p>
        <h3>Time</h3>
        <dl><template v-for="[name, value] in time" :key="name"><dt>{{ name }}</dt><dd>{{ value }}</dd></template></dl>
        <template v-if="settings.length">
            <h3>Settings</h3>
            <dl><template v-for="[name, value] in settings" :key="name"><dt>{{ name }}</dt><dd>{{ value }}</dd></template></dl>
        </template>
        <template v-if="prompt">
            <h3>Prompt sent</h3>
            <p class="job-details__text">{{ prompt.prompt }}</p>
            <template v-if="prompt.negative_prompt"><h3>Negative prompt</h3><p class="job-details__text">{{ prompt.negative_prompt }}</p></template>
        </template>
        <template v-if="saved"><h3>Saved file</h3><p class="job-details__text">{{ folder }}/{{ saved }}</p></template>
    </div>
</template>

<style scoped>
.job-details { font-size: 13px; line-height: 20px; }
.job-details h3 { margin: 18px 0 6px; font-size: 13px; }
.job-details h3:first-child { margin-top: 0; }
dl { display: grid; grid-template-columns: 150px minmax(0, 1fr); gap: 4px 12px; margin: 0; font-variant-numeric: tabular-nums; }
dt { color: var(--muted); }
dd, .job-details__text { margin: 0; overflow-wrap: anywhere; user-select: text; }
.job-details__text { white-space: pre-wrap; }
.job-details__error { margin: 0 0 16px; color: var(--danger, #b42318); overflow-wrap: anywhere; }
</style>
