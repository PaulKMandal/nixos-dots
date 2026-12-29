<script setup lang="ts">
import { computed, ref } from "vue";
import { OWN, allStyles, currentStyle, filterStyles, ownStyles, styleId } from "../lib/styles";

const search = ref("");
const group = ref("");
const name = ref("");
const text = ref("");
const groups = computed(() => [...new Set(allStyles.value.map((s) => s.group))]);
const shown = computed(() => filterStyles(allStyles.value, search.value, groups.value.includes(group.value) ? group.value : ""));

function add(): void {
    if (!name.value.trim() || !text.value.trim()) return;
    const id = `own-${Date.now()}`;
    ownStyles.value = [...ownStyles.value, { id, name: name.value.trim(), group: OWN, text: text.value.trim() }];
    styleId.value = id;
    name.value = text.value = "";
}

function remove(id: string): void {
    ownStyles.value = ownStyles.value.filter((s) => s.id !== id);
    if (styleId.value === id) styleId.value = "";
}
</script>

<template>
    <section class="styles" aria-label="Styles">
        <div class="hint">Added to your prompt. With a reference picture, it redraws that picture in the style, and the prompt can be empty.</div>
        <input v-model="search" type="search" aria-label="Search styles" placeholder="Search styles, e.g. ink, neon, soft" />
        <div class="styles__groups" role="group" aria-label="Filter by kind">
            <button v-for="g in ['', ...groups]" :key="g" type="button" class="composer-chip" :aria-pressed="group === g" @click="group = g">{{ g || 'All' }}</button>
        </div>
        <div class="styles__list">
            <button type="button" class="styles__item" :aria-pressed="!currentStyle" @click="styleId = ''"><b>No style</b><span>Use the prompt as written</span></button>
            <div v-for="s in shown" :key="s.id" class="styles__cell">
                <button type="button" class="styles__item" :aria-pressed="styleId === s.id" @click="styleId = styleId === s.id ? '' : s.id"><b>{{ s.name }}</b><span>{{ s.text }}</span></button>
                <button v-if="s.group === OWN" type="button" class="styles__remove" :aria-label="`Delete ${s.name}`" @click="remove(s.id)">Delete</button>
            </div>
        </div>
        <div v-if="!shown.length" class="hint" role="status">No style matches. Add your own below.</div>
        <form class="styles__add" @submit.prevent="add">
            <input v-model="name" aria-label="Name of your style" placeholder="Your own: name" />
            <input v-model="text" aria-label="Description of your style" placeholder="Description, e.g. a chalk drawing on a blackboard" />
            <button type="submit" class="btn-ghost" :disabled="!name.trim() || !text.trim()">Add</button>
        </form>
    </section>
</template>

<style>
.styles { display: grid; gap: 12px; }
.styles__groups { display: flex; flex-wrap: wrap; gap: 6px; }
.styles input { width: 100%; min-width: 0; height: 40px; padding: 8px 12px; border: 1px solid var(--border); border-radius: var(--radius-sm); background: var(--input-bg); color: var(--text); font-size: 14px; }
.styles input:focus { outline: none; border-color: var(--focus-border); box-shadow: 0 0 0 3px var(--focus-ring); }
.styles [aria-pressed="true"] { border-color: var(--primary); background: var(--primary-soft); box-shadow: inset 0 0 0 1px var(--primary); }
.styles__list { display: grid; grid-template-columns: repeat(auto-fill, minmax(190px, 1fr)); gap: 8px; }
.styles__cell { position: relative; display: grid; }
.styles__item { display: flex; flex-direction: column; justify-content: flex-start; gap: 3px; padding: 10px 12px; border: 1px solid var(--border); border-radius: 10px; background: var(--panel-subtle); color: var(--text); text-align: left; font-size: 14px; }
.styles__item span { color: var(--muted); font-size: 12px; font-weight: 400; line-height: 1.4; }
.styles__item:hover { border-color: var(--border-strong); }
.styles__remove { position: absolute; top: 6px; right: 6px; padding: 2px 6px; border: 0; background: transparent; color: var(--danger); font-size: 12px; }
.styles__add { display: grid; grid-template-columns: 1fr 2fr auto; gap: 8px; }
@media (max-width: 560px) { .styles__add { grid-template-columns: 1fr; } }
</style>
