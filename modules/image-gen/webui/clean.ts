// Leaves out everything in a picture file that is not needed to show it: prompt, settings, model
// file names, folders, EXIF. The picture data is copied as it is, so no quality is lost.

const ascii = (bytes: Uint8Array, start: number, length: number): string => String.fromCharCode(...bytes.subarray(start, start + length));

function join(parts: Uint8Array[]): Uint8Array {
    const result = new Uint8Array(parts.reduce((sum, part) => sum + part.length, 0));
    let at = 0;
    for (const part of parts) {
        result.set(part, at);
        at += part.length;
    }
    return result;
}

function cleanPng(bytes: Uint8Array): Uint8Array {
    const keep = ["IHDR", "PLTE", "tRNS", "gAMA", "cHRM", "sRGB", "IDAT", "IEND"];
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    const parts = [bytes.subarray(0, 8)];
    for (let at = 8; at + 12 <= bytes.length;) {
        const end = at + 12 + view.getUint32(at);
        const type = ascii(bytes, at + 4, 4);
        if (end > bytes.length) break;
        if (keep.includes(type)) parts.push(bytes.subarray(at, end));
        if (type === "IEND") return join(parts); // drops anything appended to the file
        at = end;
    }
    throw new Error("the PNG file is incomplete");
}

function cleanJpeg(bytes: Uint8Array): Uint8Array {
    const parts = [bytes.subarray(0, 2)];
    for (let at = 2; at + 4 <= bytes.length;) {
        const marker = bytes[at + 1];
        if (bytes[at] !== 0xff) break;
        if (marker === 0xda) return join([...parts, bytes.subarray(at)]); // the picture itself, to the end
        const end = at + 2 + bytes[at + 2] * 256 + bytes[at + 3];
        // APP0 and APP14 say how to read the colours; the other APPn and comments are metadata.
        const metadata = marker === 0xfe || (marker > 0xe0 && marker <= 0xef && marker !== 0xee);
        if (!metadata) parts.push(bytes.subarray(at, end));
        at = end;
    }
    throw new Error("the JPEG file is incomplete");
}

function cleanWebp(bytes: Uint8Array): Uint8Array {
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    const parts: Uint8Array[] = [];
    for (let at = 12; at + 8 <= bytes.length;) {
        const size = view.getUint32(at + 4, true);
        const chunk = bytes.slice(at, at + 8 + size + (size % 2));
        const type = ascii(bytes, at, 4);
        if (type === "VP8X") chunk[8] &= ~0x2c; // no colour profile, EXIF or XMP
        if (["VP8X", "VP8 ", "VP8L", "ALPH", "ANIM", "ANMF"].includes(type)) parts.push(chunk);
        at += chunk.length;
    }
    if (!parts.length) throw new Error("the WebP file is incomplete");
    const result = join([bytes.slice(0, 12), ...parts]);
    new DataView(result.buffer).setUint32(4, result.length - 8, true);
    return result;
}

export function withoutMetadata(bytes: Uint8Array): { bytes: Uint8Array; type: string; extension: string } {
    if (ascii(bytes, 0, 4) === "\x89PNG") return { bytes: cleanPng(bytes), type: "image/png", extension: "png" };
    if (bytes[0] === 0xff && bytes[1] === 0xd8) return { bytes: cleanJpeg(bytes), type: "image/jpeg", extension: "jpg" };
    if (ascii(bytes, 0, 4) === "RIFF" && ascii(bytes, 8, 4) === "WEBP") return { bytes: cleanWebp(bytes), type: "image/webp", extension: "webp" };
    throw new Error("only PNG, JPEG and WebP pictures can be exported");
}
