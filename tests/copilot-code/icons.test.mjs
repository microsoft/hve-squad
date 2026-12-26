// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT
//
// Checks the Copilot Code app icons against the Microsoft 365 icon rules:
// a full-bleed 192 x 192 colour icon and a 32 x 32 white-on-transparent outline
// icon. Both are rendered from docs/assets by copilot-code/icons/render-icons.mjs.
// Run: node --test tests/copilot-code/*.test.mjs

import { test } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { fileURLToPath } from "node:url";

const ICONS = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "..", "copilot-code", "icons");
const RERENDER = "re-render with `node copilot-code/icons/render-icons.mjs`";

// Decodes an 8-bit, non-interlaced RGB or RGBA PNG (what render-icons.mjs writes).
function readPng(file) {
  const buf = fs.readFileSync(path.join(ICONS, file));
  assert.ok(buf.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10])), `${file} is not a PNG`);
  let header;
  const idat = [];
  for (let off = 8; off < buf.length;) {
    const len = buf.readUInt32BE(off);
    const type = buf.toString("latin1", off + 4, off + 8);
    const data = buf.subarray(off + 8, off + 8 + len);
    if (type === "IHDR") header = { width: data.readUInt32BE(0), height: data.readUInt32BE(4), depth: data[8], colorType: data[9], interlace: data[12] };
    else if (type === "IDAT") idat.push(data);
    else if (type === "IEND") break;
    off += 12 + len;
  }
  const channels = { 2: 3, 6: 4 }[header.colorType];
  assert.ok(channels && header.depth === 8 && header.interlace === 0, `${file}: unexpected PNG format ${JSON.stringify(header)}; ${RERENDER}`);
  const raw = zlib.inflateSync(Buffer.concat(idat));
  const stride = header.width * channels;
  const px = Buffer.alloc(stride * header.height);
  for (let y = 0; y < header.height; y++) {
    const filter = raw[y * (stride + 1)];
    for (let x = 0; x < stride; x++) {
      const a = x >= channels ? px[y * stride + x - channels] : 0;
      const b = y > 0 ? px[(y - 1) * stride + x] : 0;
      const c = x >= channels && y > 0 ? px[(y - 1) * stride + x - channels] : 0;
      const p = a + b - c;
      const predictor = [0, a, b, (a + b) >> 1,
        Math.abs(p - a) <= Math.abs(p - b) && Math.abs(p - a) <= Math.abs(p - c) ? a : Math.abs(p - b) <= Math.abs(p - c) ? b : c][filter];
      assert.notEqual(predictor, undefined, `${file}: bad filter type ${filter}`);
      px[y * stride + x] = (raw[y * (stride + 1) + 1 + x] + predictor) & 255;
    }
  }
  const pixel = (i) => [px[i * channels], px[i * channels + 1], px[i * channels + 2], channels === 4 ? px[i * channels + 3] : 255];
  return { ...header, count: header.width * header.height, pixel };
}

test("colour icon: full-bleed, opaque 192 x 192 square with the brand mark", () => {
  const icon = readPng("color.png");
  assert.deepEqual([icon.width, icon.height], [192, 192]);
  const colours = new Set();
  for (let i = 0; i < icon.count; i++) {
    const [r, g, b, alpha] = icon.pixel(i);
    assert.equal(alpha, 255, `color.png must be opaque (pixel ${i}); ${RERENDER}`);
    colours.add((r << 16) | (g << 8) | b);
  }
  const corners = [0, 191, 191 * 192, 192 * 192 - 1].map((i) => icon.pixel(i).join());
  assert.equal(new Set(corners).size, 1, "corners must share the background: Microsoft 365 rounds them, the file must not");
  assert.ok(colours.size > 16, "color.png is a flat placeholder, not the brand mark");
});

test("outline icon: 32 x 32, white on transparent only", () => {
  const icon = readPng("outline.png");
  assert.deepEqual([icon.width, icon.height], [32, 32]);
  assert.equal(icon.colorType, 6, "outline.png needs an alpha channel");
  let shown = 0;
  for (let i = 0; i < icon.count; i++) {
    const [r, g, b, alpha] = icon.pixel(i);
    if (alpha === 0) continue;
    shown++;
    assert.deepEqual([r, g, b], [255, 255, 255], `outline.png pixel ${i} is not white; ${RERENDER}`);
  }
  assert.ok(shown > 0 && shown < icon.count, "outline.png must have both a mark and a transparent background");
});
