// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
import { existsSync, lstatSync, readdirSync, rmSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");

export function validateTree(path) {
  const info = lstatSync(path);
  if (info.isSymbolicLink()) throw new Error(`Symlinks must not be published: ${path}`);
  if (info.isDirectory()) {
    for (const item of readdirSync(path)) validateTree(join(path, item));
  } else if (!info.isFile()) {
    throw new Error(`Expected a regular documentation file: ${path}`);
  }
}

export function validateWorkshopInputs(repositoryRoot = root) {
  const workshop = join(repositoryRoot, "workshop");
  if (!lstatSync(workshop).isDirectory()) throw new Error("Expected a documentation directory: workshop");
  const generated = new Set(["dist", "node_modules"]);
  for (const item of readdirSync(workshop)) {
    if (!generated.has(item)) validateTree(join(workshop, item));
  }
}

export function validatePublicInputs(repositoryRoot = root) {
  for (const directory of ["docs", "site"]) {
    const path = join(repositoryRoot, directory);
    if (!lstatSync(path).isDirectory()) throw new Error(`Expected a documentation directory: ${directory}`);
    validateTree(path);
  }
  validateWorkshopInputs(repositoryRoot);
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  validatePublicInputs();
  if (process.argv.includes("--clean")) {
    const output = join(root, "_site");
    if (existsSync(output)) {
      if (lstatSync(output).isSymbolicLink()) throw new Error("Refusing to clean a symlinked output directory.");
      rmSync(output, { recursive: true });
    }
  }
}
