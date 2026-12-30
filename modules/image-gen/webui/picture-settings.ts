// Reads the settings that stable-diffusion.cpp writes into its pictures: PNG text chunks, of which
// "dgl" is the script that drew the picture and has every value. Nothing leaves the page.

export interface PictureSettings {
    prompt: string; negative: string; seed?: number; steps?: number; sampler: string; scheduler: string; cfg?: number;
    width?: number; height?: number; eta?: number; model: string; textEncoder: string; vision: string; vae: string; weights: string;
    loras: { file: string; strength: number }[]; sigmas: number[]; edited: boolean; partly: boolean;
}

async function inflate(bytes: Uint8Array): Promise<Uint8Array> {
    const stream = new Blob([bytes as BlobPart]).stream().pipeThrough(new DecompressionStream("deflate"));
    return new Uint8Array(await new Response(stream).arrayBuffer());
}

async function pngText(bytes: Uint8Array): Promise<Record<string, string>> {
    const found: Record<string, string> = {};
    if (String.fromCharCode(...bytes.subarray(1, 4)) !== "PNG") return found;
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    const text = new TextDecoder();
    for (let at = 8; at + 12 <= bytes.length;) {
        const size = view.getUint32(at);
        const type = String.fromCharCode(...bytes.subarray(at + 4, at + 8));
        const body = bytes.subarray(at + 8, at + 8 + size);
        const end = body.indexOf(0);
        if (["tEXt", "zTXt", "iTXt"].includes(type) && end > 0) {
            let value = body.subarray(end + 1);
            let packed = type === "zTXt";
            if (packed) value = value.subarray(1);
            if (type === "iTXt") {
                packed = value[0] === 1;
                value = value.subarray(2);
                for (let skip = 0; skip < 2; skip++) value = value.subarray(value.indexOf(0) + 1); // language, translated name
            }
            found[text.decode(body.subarray(0, end))] = text.decode(packed ? await inflate(value) : value);
        }
        at += size + 12;
    }
    return found;
}

export async function readPictureSettings(file: Blob): Promise<PictureSettings | null> {
    const script = (await pngText(new Uint8Array(await file.arrayBuffer()))).dgl || "";
    const block = script.match(/var \{\n([\s\S]*?)\n\s*\}/)?.[1];
    if (!block) return null;
    const values: Record<string, any> = {};
    for (const [, name, value] of block.matchAll(/^    (\w+) = (.*)$/gm)) {
        try { values[name] = JSON.parse(value); } catch { values[name] = value; }
    }
    const quoted = (name: string): string => {
        const value = script.match(new RegExp(`${name} = ("(?:[^"\\\\]|\\\\.)*")`))?.[1];
        return value ? JSON.parse(value) : "";
    };
    const strengths = [...script.matchAll(/apply_lora\(.*?weight = ([-\d.]+)/g)].map((m) => Math.round(Number(m[1]) * 1000) / 1000);
    return {
        prompt: values.prompt || "", negative: values.negative_prompt || "", seed: values.seed, steps: values.steps,
        sampler: values.method || "", scheduler: values.scheduler || "", cfg: values.cfg_scale, width: values.width, height: values.height,
        eta: values.eta, model: values.model_path || "", textEncoder: values.text_path || "", vision: quoted("vision_path"), vae: values.vae_path || "",
        weights: quoted("tensor_type_rules"),
        loras: [...script.matchAll(/load_lora\("(.*?)"/g)].map((m, i) => ({ file: m[1], strength: strengths[i] ?? 1 })),
        sigmas: Array.isArray(values.custom_sigmas) ? values.custom_sigmas : [],
        edited: script.includes("reference_0"),
        partly: /\b(init_image|mask|mask_image)\b/.test(script.match(/fn main\((.*?)\)/)?.[1] || ""),
    };
}

export const fileName = (path: string): string => (path.split("/").pop() || path).replace(/^[a-z0-9]{32}-/, "");

// Models can be linked under a slightly different name: another case, or without a version like v0.2.
export const sameFile = (a: string, b: string): boolean => {
    const plain = (path: string) => fileName(path).toLowerCase().replace(/[-_]v\d+\.\d+/, "").replace(/[^a-z0-9.]/g, "");
    return Boolean(a && b) && plain(a) === plain(b);
};

export function settingsRows(s: PictureSettings): [string, string][] {
    const rows: [string, unknown][] = [
        ["Seed", s.seed], ["Steps", s.steps], ["CFG", s.cfg], ["Sampler", s.sampler], ["Scheduler", s.scheduler],
        ["Own noise steps", s.sigmas.join(", ")], ["Size", s.width && `${s.width} × ${s.height}`], ["Model file", fileName(s.model)],
        ["Text encoder", fileName(s.textEncoder)], ["Picture encoder", fileName(s.vision)], ["VAE", fileName(s.vae)], ["Weights stored as", s.weights],
        ["LoRAs", s.loras.map((l) => `${fileName(l.file)} (${l.strength})`).join(", ")], ["Made from", s.edited ? "another picture (which one is not stored)" : "the prompt alone"],
    ];
    return rows.filter(([, v]) => v !== undefined && v !== null && v !== "").map(([k, v]) => [k, String(v)]);
}

export const settingsText = (s: PictureSettings): string =>
    [`Prompt: ${s.prompt}`, s.negative && `Negative prompt: ${s.negative}`, ...settingsRows(s).map(([k, v]) => `${k}: ${v}`)].filter(Boolean).join("\n");
