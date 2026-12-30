<script setup lang="ts">
import { onBeforeUnmount, ref } from "vue";
import { shownNames } from "../lib/api";
import { readPictureSettings, settingsRows, settingsText, type PictureSettings } from "../lib/picture-settings";

// Shows how a saved picture was made and puts its settings back into the form.
const props = defineProps<{ busy: boolean; baseUrl: string }>();
const emit = defineEmits<{ (event: "use", settings: PictureSettings): void }>();

const dialog = ref<HTMLDialogElement | null>(null);
const picker = ref<HTMLInputElement | null>(null);
const settings = ref<PictureSettings | null>(null);
const name = ref("");
const preview = ref("");
const message = ref("");
const copied = ref("");

function showPreview(url: string): void {
    if (preview.value) URL.revokeObjectURL(preview.value);
    preview.value = url;
}

async function open(files: FileList | null | undefined): Promise<void> {
    const file = files?.[0];
    if (!file) return;
    settings.value = null;
    message.value = copied.value = "";
    name.value = file.name;
    showPreview(URL.createObjectURL(file));
    try {
        const read = await readPictureSettings(file);
        if (read) {
            const [model, textEncoder, vision, vae, ...loras] = await shownNames(props.baseUrl, [read.model, read.textEncoder, read.vision, read.vae, ...read.loras.map((l) => l.file)]);
            Object.assign(read, { model, textEncoder, vision, vae, loras: read.loras.map((l, i) => ({ ...l, file: loras[i] })) });
        }
        settings.value = read;
        if (!settings.value) message.value = "This picture has no settings inside. The dashboard writes them into its PNG files; pictures from the chat and copies exported without metadata have none.";
    } catch {
        message.value = "This file could not be read.";
    }
    if (picker.value) picker.value.value = "";
}

// For browsers that refuse the clipboard to a page without asking.
function copyOldWay(text: string): boolean {
    const field = document.createElement("textarea");
    field.value = text;
    dialog.value?.append(field); // outside the open dialog nothing can be selected
    field.select();
    const done = document.execCommand("copy");
    field.remove();
    return done;
}

async function copy(what: string, text: string): Promise<void> {
    const done = await navigator.clipboard?.writeText(text).then(() => true, () => false) || copyOldWay(text);
    copied.value = done ? `${what} copied.` : "Copying is blocked here. Select the text instead.";
}

function use(): void {
    if (!settings.value) return;
    emit("use", settings.value);
    dialog.value?.close();
}

defineExpose({ show: () => dialog.value?.showModal() });
onBeforeUnmount(() => showPreview(""));
</script>

<template>
    <dialog ref="dialog" class="generation-details picture-settings" aria-labelledby="picture-settings-title"
        @dragover.prevent.stop @drop.prevent.stop="open($event.dataTransfer?.files)" @paste.stop="open($event.clipboardData?.files)">
        <div class="generation-details__header">
            <h2 id="picture-settings-title">Picture settings</h2>
            <form method="dialog"><button class="btn-ghost">Close</button></form>
        </div>
        <div class="generation-details__body">
            <p class="hint">Open a picture made with this dashboard to see how it was made. Drop it here, or:</p>
            <input ref="picker" type="file" accept="image/png" hidden @change="open(($event.target as HTMLInputElement).files)" />
            <button class="btn-secondary" type="button" @click="picker?.click()">Choose a picture</button>
            <p v-if="message" class="status-message" role="status">{{ message }}</p>
            <div v-if="preview" class="picture-settings__file"><img :src="preview" alt="" /><span>{{ name }}</span></div>
            <template v-if="settings">
                <div class="picture-settings__actions">
                    <button class="btn-secondary" type="button" :disabled="busy" @click="use">Use these settings</button>
                    <button class="btn-ghost" type="button" @click="copy('Prompt', settings.prompt)">Copy prompt</button>
                    <button class="btn-ghost" type="button" @click="copy('Everything', settingsText(settings))">Copy everything</button>
                    <span class="hint" role="status">{{ copied }}</span>
                </div>
                <h3>Prompt</h3>
                <p class="picture-settings__text">{{ settings.prompt }}</p>
                <template v-if="settings.negative"><h3>Negative prompt</h3><p class="picture-settings__text">{{ settings.negative }}</p></template>
                <h3>Settings</h3>
                <dl><template v-for="[key, value] in settingsRows(settings)" :key="key"><dt>{{ key }}</dt><dd>{{ value }}</dd></template></dl>
            </template>
        </div>
    </dialog>
</template>

<style scoped>
.picture-settings { font-size: 13px; line-height: 20px; }
.picture-settings h3 { margin: 18px 0 6px; font-size: 13px; }
.picture-settings__file { display: flex; align-items: center; gap: 12px; margin-top: 16px; overflow-wrap: anywhere; }
.picture-settings__file img { max-width: 120px; max-height: 120px; border-radius: 8px; }
.picture-settings__actions { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; margin-top: 16px; }
.picture-settings__text, dd { margin: 0; overflow-wrap: anywhere; user-select: text; white-space: pre-wrap; }
dl { display: grid; grid-template-columns: 150px minmax(0, 1fr); gap: 4px 12px; margin: 0; }
dt { color: var(--muted); }
</style>
