import { computed } from "vue";
import list from "../styles.json";
import { createStoredRef } from "./settings";

export interface Style { id: string; name: string; group: string; text: string }

export const OWN = "My styles";
const isStyle = (s: any): s is Style => Boolean(s) && [s.id, s.name, s.text].every((v) => typeof v === "string" && v);

// Styles added in this browser. In private-ai its profile, and so these, are in the vault.
export const ownStyles = createStoredRef<Style[]>("sdcpp-webui-own-styles", [], (value: unknown) =>
    Array.isArray(value) && value.every(isStyle) ? value : []);
export const styleId = createStoredRef<string>("sdcpp-webui-style", "", (value: unknown) => String(value || ""));
export const allStyles = computed<Style[]>(() => [...ownStyles.value.map((s) => ({ ...s, group: OWN })), ...list]);
export const currentStyle = computed(() => allStyles.value.find((s) => s.id === styleId.value));

export function filterStyles(styles: Style[], search: string, group: string): Style[] {
    const words = search.toLowerCase().split(/\s+/).filter(Boolean);
    return styles.filter((s) => (!group || s.group === group) &&
        words.every((w) => `${s.name} ${s.group} ${s.text}`.toLowerCase().includes(w)));
}

// Keep the wording in step with apply_style() in ../local-ai/sensenova_server.py.
export function applyStyle(prompt: string, style: Style | undefined, editing: boolean): string {
    prompt = prompt.trim();
    if (!style) return prompt;
    if (!editing) return prompt ? `${prompt.replace(/[\s.,]+$/, "")}. Style: ${style.text}` : "";
    return `${prompt ? `${prompt.replace(/[\s.,]+$/, "")}. ` : ""}Redraw the whole picture as ${style.text}. Keep the same subjects, poses and composition.`;
}
