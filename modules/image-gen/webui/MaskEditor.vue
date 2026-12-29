<script setup lang="ts">
// Marks the part of a picture that may change, with boxes or a brush. The mark is only shown as a
// see-through colour; what leaves here is a black and white picture, white where it may change.
import { computed, onMounted, ref, useTemplateRef } from "vue";
import { createStoredRef } from "../lib/settings";

const props = defineProps<{ image: string; mask?: string }>();
const emit = defineEmits<{ (event: "apply", mask: string): void; (event: "clear"): void; (event: "close"): void }>();

const COLORS = [{ name: "Pink", value: "#ff1fd1" }, { name: "Cyan", value: "#00e1ff" }, { name: "Orange", value: "#ff8000" }];
const TOOLS = [["box", "Box"], ["brush", "Brush"], ["eraser", "Eraser"]] as const;
const color = createStoredRef<string>("sdcpp-webui-mask-color", COLORS[0].value, (v: unknown) => COLORS.find((c) => c.value === v)?.value ?? COLORS[0].value);
const tool = ref<"box" | "brush" | "eraser">("box");
const brush = ref(8); // percent of the shorter side
const dialog = useTemplateRef<HTMLDialogElement>("dialog");
const view = useTemplateRef<HTMLCanvasElement>("view");
const size = ref({ width: 0, height: 0 });
const cursor = ref<{ x: number; y: number } | null>(null);
const undo = ref<ImageData[]>([]);
const empty = ref(true);
const marked = document.createElement("canvas"); // opaque where marked
const pen = marked.getContext("2d", { willReadFrequently: true })!;
let from: { x: number; y: number } | null = null;
let last = { x: 0, y: 0 };

const radius = computed(() => Math.max(2, brush.value / 200 * Math.min(size.value.width, size.value.height)));
const ring = computed(() => cursor.value && tool.value !== "box" ? {
    left: `${cursor.value.x / size.value.width * 100}%`, top: `${cursor.value.y / size.value.height * 100}%`,
    width: `${radius.value * 2 / size.value.width * 100}%`, aspectRatio: "1",
} : null);

function load(src: string): Promise<HTMLImageElement> {
    return new Promise((resolve, reject) => { const i = new Image(); i.onload = () => resolve(i); i.onerror = reject; i.src = src; });
}

function show(box?: { x: number; y: number }): void {
    const c = view.value!.getContext("2d")!, { width, height } = size.value;
    c.globalCompositeOperation = "source-over";
    c.clearRect(0, 0, width, height);
    c.drawImage(marked, 0, 0);
    if (from && box) c.fillRect(from.x, from.y, box.x - from.x, box.y - from.y);
    c.globalCompositeOperation = "source-in";
    c.fillStyle = color.value;
    c.fillRect(0, 0, width, height);
}

function check(): void {
    const d = pen.getImageData(0, 0, size.value.width, size.value.height).data;
    empty.value = true;
    for (let i = 3; i < d.length; i += 4) if (d[i] > 127) { empty.value = false; break; }
}

function remember(): void {
    undo.value = [...undo.value.slice(-9), pen.getImageData(0, 0, size.value.width, size.value.height)];
}

function at(e: PointerEvent): { x: number; y: number } {
    const r = view.value!.getBoundingClientRect(), { width, height } = size.value;
    return { x: Math.min(width, Math.max(0, (e.clientX - r.left) / r.width * width)), y: Math.min(height, Math.max(0, (e.clientY - r.top) / r.height * height)) };
}

function stroke(to: { x: number; y: number }): void {
    pen.globalCompositeOperation = tool.value === "eraser" ? "destination-out" : "source-over";
    pen.lineCap = pen.lineJoin = "round";
    pen.lineWidth = radius.value * 2;
    pen.beginPath();
    pen.moveTo(last.x, last.y);
    pen.lineTo(to.x + 0.01, to.y);
    pen.stroke();
    pen.globalCompositeOperation = "source-over";
    last = to;
}

function down(e: PointerEvent): void {
    if (e.button) return;
    view.value!.setPointerCapture(e.pointerId);
    remember();
    from = last = at(e);
    if (tool.value !== "box") { stroke(last); show(); }
}

function move(e: PointerEvent): void {
    cursor.value = at(e);
    if (!from) return;
    if (tool.value === "box") show(cursor.value);
    else { stroke(cursor.value); show(); }
}

function up(e: PointerEvent): void {
    if (!from) return;
    const to = at(e);
    if (tool.value === "box") pen.fillRect(Math.round(from.x), Math.round(from.y), Math.round(to.x - from.x), Math.round(to.y - from.y));
    from = null;
    show();
    check();
}

function cancel(): void {
    if (from) { from = null; back(); }
}

function back(): void {
    const previous = undo.value[undo.value.length - 1];
    if (!previous) return;
    pen.putImageData(previous, 0, 0);
    undo.value = undo.value.slice(0, -1);
    show();
    check();
}

function all(change: "invert" | "clear"): void {
    remember();
    const { width, height } = size.value;
    if (change === "clear") pen.clearRect(0, 0, width, height);
    else {
        pen.globalCompositeOperation = "source-out";
        pen.fillRect(0, 0, width, height);
        pen.globalCompositeOperation = "source-over";
    }
    show();
    check();
}

function pick(value: string): void {
    color.value = value;
    show();
}

function apply(): void {
    if (empty.value) emit("clear");
    else {
        const out = document.createElement("canvas"), { width, height } = size.value;
        Object.assign(out, { width, height });
        const c = out.getContext("2d")!, d = pen.getImageData(0, 0, width, height);
        for (let i = 0; i < d.data.length; i += 4) {
            d.data[i] = d.data[i + 1] = d.data[i + 2] = d.data[i + 3] > 127 ? 255 : 0;
            d.data[i + 3] = 255;
        }
        c.putImageData(d, 0, 0);
        emit("apply", out.toDataURL("image/png"));
    }
}

onMounted(async () => {
    dialog.value!.showModal();
    const picture = await load(props.image);
    size.value = { width: picture.naturalWidth, height: picture.naturalHeight };
    for (const c of [marked, view.value!]) Object.assign(c, size.value);
    if (props.mask) {
        pen.drawImage(await load(props.mask), 0, 0, size.value.width, size.value.height);
        const d = pen.getImageData(0, 0, size.value.width, size.value.height);
        for (let i = 0; i < d.data.length; i += 4) d.data[i + 3] = d.data[i] > 127 ? 255 : 0;
        pen.putImageData(d, 0, 0);
    }
    show();
    check();
});
</script>

<template>
    <dialog ref="dialog" class="mask-editor" aria-labelledby="mask-editor-title" @cancel.prevent="emit('close')" @keydown.ctrl.z.prevent="back">
        <div class="mask-editor__bar">
            <h2 id="mask-editor-title">Mark what may change</h2>
            <div role="group" aria-label="Tool" class="mask-editor__group">
                <button v-for="[id, label] in TOOLS" :key="id" type="button" class="composer-chip" :aria-pressed="tool === id" @click="tool = id">{{ label }}</button>
            </div>
            <label v-if="tool !== 'box'" class="mask-editor__group">Size <input v-model.number="brush" type="range" min="1" max="40" aria-label="Brush size" /></label>
            <div role="group" aria-label="Colour of the mark" class="mask-editor__group">
                <button v-for="c in COLORS" :key="c.value" type="button" class="mask-editor__color" :style="{ background: c.value }" :aria-label="c.name"
                    :title="`${c.name}: only how the mark looks`" :aria-pressed="color === c.value" @click="pick(c.value)"></button>
            </div>
            <div class="mask-editor__group">
                <button type="button" class="btn-ghost" :disabled="!undo.length" @click="back">Undo</button>
                <button type="button" class="btn-ghost" @click="all('invert')">Invert</button>
                <button type="button" class="btn-ghost" :disabled="empty" @click="all('clear')">Clear</button>
            </div>
        </div>
        <div class="mask-editor__stage">
            <div class="mask-editor__picture">
                <img :src="image" alt="Picture to edit" draggable="false" />
                <canvas ref="view" @pointerdown="down" @pointermove="move" @pointerup="up" @pointercancel="cancel" @pointerleave="cursor = null"></canvas>
                <span v-if="ring" class="mask-editor__ring" :style="ring"></span>
            </div>
        </div>
        <div class="mask-editor__bar mask-editor__bar--end">
            <span class="hint">Mark a little more than the thing itself, so there is room for the new one.</span>
            <button type="button" class="btn-secondary" @click="emit('close')">Cancel</button>
            <button type="button" class="mask-editor__apply" @click="apply">{{ empty ? "Use the whole picture" : "Use this area" }}</button>
        </div>
    </dialog>
</template>

<style scoped>
.mask-editor { width: min(1200px, 96vw); max-width: none; height: 94dvh; max-height: none; margin: auto; padding: 14px; border: 1px solid var(--border); border-radius: var(--radius-lg); background: var(--panel); color: var(--text); }
.mask-editor[open] { display: flex; flex-direction: column; gap: 12px; }
.mask-editor::backdrop { background: rgba(0, 0, 0, 0.5); }
.mask-editor h2 { margin: 0; font-size: 16px; }
.mask-editor__bar { display: flex; flex-wrap: wrap; align-items: center; gap: 8px 18px; }
.mask-editor__bar--end { justify-content: flex-end; }
.mask-editor__bar--end .hint { margin-right: auto; }
.mask-editor__group { display: flex; align-items: center; gap: 6px; }
.mask-editor .composer-chip[aria-pressed="true"] { background: var(--primary); color: var(--primary-text); }
.mask-editor__color { width: 28px; height: 28px; padding: 0; border: 2px solid var(--border-strong); border-radius: 50%; cursor: pointer; }
.mask-editor__color[aria-pressed="true"] { outline: 3px solid var(--text); outline-offset: 2px; }
.mask-editor__apply { padding: 10px 18px; border: 0; border-radius: 999px; background: var(--primary); color: var(--primary-text); font: inherit; font-weight: 600; cursor: pointer; }
.mask-editor__stage { flex: 1; min-height: 0; display: grid; place-items: center; container-type: size; }
.mask-editor__picture { position: relative; overflow: hidden; line-height: 0; }
.mask-editor__picture img { display: block; max-width: 100cqw; max-height: 100cqh; user-select: none; }
.mask-editor__picture canvas { position: absolute; inset: 0; width: 100%; height: 100%; opacity: 0.5; cursor: crosshair; touch-action: none; }
.mask-editor__ring { position: absolute; transform: translate(-50%, -50%); border: 2px solid #fff; border-radius: 50%; box-shadow: 0 0 0 1px #000; pointer-events: none; }
</style>
