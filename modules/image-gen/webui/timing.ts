import { reactive, watch, type Ref } from "vue";
import type { Job } from "./types";

// sd-server starts the sampling clock when the first step ends. That step includes loading the
// model, so the average leaves it out.
export function useJobTiming(job: Ref<Job | null>) {
    const timing = reactive({ perStep: null as number | null, step: 0, steps: 0, started: null as number | null, ended: null as number | null });
    let id = "";
    let seen = "";
    watch(job, (now) => {
        if (now && now.id !== id) {
            id = now.id;
            seen = "";
            Object.assign(timing, { perStep: null, step: 0, steps: 0, started: null, ended: null });
        }
        const p = now?.progress;
        if (!p) return;
        if (p.stage !== "sampling") {
            if (timing.step && timing.ended === null) timing.ended = p.elapsed_ms - p.stage_elapsed_ms;
            return;
        }
        if (!p.completed) return;
        timing.ended = null;
        timing.started ??= p.elapsed_ms - p.stage_elapsed_ms;
        timing.step = p.completed;
        timing.steps = p.total || 0;
        const step = `${p.pass}:${p.completed}`;
        if (step === seen) return;
        seen = step;
        if (p.completed > 1) timing.perStep = p.stage_elapsed_ms / 1000 / (p.completed - 1);
    }, { immediate: true });
    return timing;
}

export function formatSeconds(seconds: number): string {
    const s = Math.max(0, seconds);
    return s < 60 ? `${s.toFixed(1)} s` : `${Math.floor(Math.round(s) / 60)} min ${Math.round(s) % 60} s`;
}
