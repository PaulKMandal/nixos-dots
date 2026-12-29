import { onBeforeUnmount, onMounted, ref } from "vue";

// Behind llama-swap this server is stopped when another model needs the GPU, and a request to it then
// waits, without a word, until it can start again. llama-swap's list of running models tells why,
// and reading it does not start anything.
const own = window.location.pathname.match(/\/upstream\/([^/]+)/)?.[1];

export function useServerState() {
    const ready = ref<boolean | null>(null); // null: not behind llama-swap, or unknown
    const starting = ref(false);
    const others = ref<string[]>([]);
    async function look(): Promise<void> {
        if (!own) return;
        try {
            const response = await fetch(`${window.location.origin}/running`, { cache: "no-store", signal: AbortSignal.timeout(5000) });
            const running = (await response.json()).running as { model: string; state: string }[];
            const state = running.find((m) => m.model === own)?.state;
            ready.value = state === "ready";
            starting.value = state === "starting";
            others.value = running.filter((m) => m.model !== own && m.model !== "prompt-writer").map((m) => m.model === "comfyui_auto" ? "ComfyUI" : m.model);
        } catch {
            ready.value = null;
        }
    }
    let timer = 0;
    onMounted(() => { void look(); timer = window.setInterval(() => { if (!document.hidden) void look(); }, 5000); });
    onBeforeUnmount(() => window.clearInterval(timer));

    function waitingFor(): string {
        if (ready.value !== false) return "Sending your request";
        if (starting.value || !others.value.length) return "Starting the image server";
        return `Waiting for ${others.value.join(" and ")} to finish and free the GPU`;
    }
    // Stops every model and this server, which starts again when it is needed.
    async function unload(drawing: boolean, cancelDrawing: () => Promise<void>): Promise<void> {
        await look();
        const names = [...others.value, ...(ready.value ? ["the image model"] : [])];
        if (!names.length) { window.alert("Nothing is loaded."); return; }
        if (!window.confirm(`Unload ${names.join(", ")}?` + (drawing ? "\n\nThis cancels the picture being drawn." : "")
            + "\n\nAnswers and pictures in progress stop. Models load again when you use them.")) return;
        if (drawing) await cancelDrawing();
        const response = await fetch(`${window.location.origin}/unload`, { signal: AbortSignal.timeout(60000) }).catch(() => null);
        if (!response?.ok) window.alert("Unloading failed. See llama-swap.log.");
        await look();
    }
    return { ready, look, waitingFor, unload, behindSwap: Boolean(own) };
}
