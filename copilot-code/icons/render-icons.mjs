// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
// SPDX-License-Identifier: MIT
//
// Renders the two Copilot Code app icons from the official HVE Squad marks, so
// the package always carries the same artwork as the documentation site:
//   docs/assets/logo.svg    -> copilot-code/icons/color.png    192 x 192: the badge
//                              mark centred in the 120 px safe area of a full-bleed
//                              white square (the mark is drawn for light backgrounds)
//   docs/assets/favicon.svg -> copilot-code/icons/outline.png  32 x 32: the flat
//                              micro mark, recoloured white on transparent
// Microsoft 365 icon rules:
// https://learn.microsoft.com/microsoftteams/platform/concepts/design/design-teams-app-icon-store-appbar
//
// sharp is not a repository dependency. From the repository root:
//   npm install --no-save sharp && node copilot-code/icons/render-icons.mjs
// Commit the two PNGs: the package build copies them as they are, and
// tests/copilot-code/icons.test.mjs checks them.

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const ICONS = path.dirname(fileURLToPath(import.meta.url));
const ASSETS = path.resolve(ICONS, "..", "..", "docs", "assets");
const COLOR = { file: "logo.svg", size: 192, safeArea: 120, background: "#FFFFFF" };
const OUTLINE = { file: "favicon.svg", size: 32 };
const PNG = { compressionLevel: 9, adaptiveFiltering: true, palette: false };

let sharp;
try {
  ({ default: sharp } = await import("sharp"));
} catch {
  console.error("sharp is not installed. Run `npm install --no-save sharp` at the repository root, then rerun.");
  process.exit(1);
}

// Rasterises a square SVG as vectors at `size` px and returns straight RGBA bytes.
async function rasterise(file, size) {
  const svg = fs.readFileSync(path.join(ASSETS, file));
  const { width, height } = await sharp(svg).metadata();
  if (width !== height) throw new Error(`${file} is not square (${width}x${height})`);
  const { data, info } = await sharp(svg, { density: (72 * size) / width })
    .ensureAlpha()
    .raw()
    .toBuffer({ resolveWithObject: true });
  if (info.width !== size || info.height !== size) {
    throw new Error(`${file} rendered at ${info.width}x${info.height}, expected ${size}x${size}`);
  }
  return data;
}

const mark = await rasterise(COLOR.file, COLOR.safeArea);
const offset = (COLOR.size - COLOR.safeArea) / 2;
const tile = await sharp({ create: { width: COLOR.size, height: COLOR.size, channels: 4, background: COLOR.background } })
  .composite([{ input: mark, raw: { width: COLOR.safeArea, height: COLOR.safeArea, channels: 4 }, left: offset, top: offset }])
  .png()
  .toBuffer();
await sharp(tile).flatten({ background: COLOR.background }).png(PNG).toFile(path.join(ICONS, "color.png"));

const micro = await rasterise(OUTLINE.file, OUTLINE.size);
for (let i = 0; i < micro.length; i += 4) micro.fill(255, i, i + 3); // white; the alpha channel keeps the shape
await sharp(micro, { raw: { width: OUTLINE.size, height: OUTLINE.size, channels: 4 } })
  .png(PNG)
  .toFile(path.join(ICONS, "outline.png"));

console.log("Wrote copilot-code/icons/color.png and copilot-code/icons/outline.png");
