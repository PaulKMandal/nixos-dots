import { computed } from "vue";
import list from "../styles.json";
import { createStoredRef } from "./settings";

// loras: for models that draw the style better with a LoRA, by LoRA folder. The file is
// <folder>/style-<id>.safetensors (styleLoras in models.nix); start goes before the prompt.
export interface StyleLora { strength: number; start?: string }
export interface Style { id: string; name: string; group: string; text: string; loras?: Record<string, StyleLora | undefined> }

export const OWN = "My styles";
const isStyle = (s: any): s is Style => Boolean(s) && [s.id, s.name, s.text].every((v) => typeof v === "string" && v);

// Styles added in this browser. In private-ai its profile, and so these, are in the vault.
export const ownStyles = createStoredRef<Style[]>("sdcpp-webui-own-styles", [], (value: unknown) =>
    Array.isArray(value) && value.every(isStyle) ? value : []);
export const styleId = createStoredRef<string>("sdcpp-webui-style", "", (value: unknown) => String(value || ""));
export const allStyles = computed<Style[]>(() => [...ownStyles.value.map((s) => ({ ...s, group: OWN })), ...(list as Style[])]);
export const currentStyle = computed(() => allStyles.value.find((s) => s.id === styleId.value));

export function filterStyles(styles: Style[], search: string, group: string): Style[] {
    const words = search.toLowerCase().split(/\s+/).filter(Boolean);
    return styles.filter((s) => (!group || s.group === group) &&
        words.every((w) => `${s.name} ${s.group} ${s.text}`.toLowerCase().includes(w)));
}

// The LoRA of this style for the chosen model, if it is installed. "folder" is where the model's LoRAs are.
export function styleLora(style: Style | undefined, folder: string | undefined, installed: { path: string }[]): (StyleLora & { path: string }) | undefined {
    const lora = folder ? style?.loras?.[folder] : undefined;
    const file = installed.find((l) => l.path.startsWith(`${folder}/`) && l.path.endsWith(`/style-${style?.id}.safetensors`));
    return lora && file ? { ...lora, path: file.path } : undefined;
}

// Keep the wording in step with apply_style() in ../local-ai/sensenova_server.py.
export function applyStyle(prompt: string, style: Style | undefined, editing: boolean, start = ""): string {
    prompt = prompt.trim();
    if (start && (editing || prompt)) return `${start} ${applyStyle(prompt, style, editing)}`;
    if (!style) return prompt;
    if (!editing) return prompt ? `${prompt.replace(/[\s.,]+$/, "")}. Style: ${style.text}` : "";
    return `${prompt ? `${prompt.replace(/[\s.,]+$/, "")}. ` : ""}Redraw the whole picture as ${style.text}. Keep the same subjects, poses and composition.`;
}
