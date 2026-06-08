#!/usr/bin/env node

/**
 * resolve-manifest.mjs — minimal glob resolver for the minas kit.
 *
 * Reads manifest.json (include / merge / copyIfMissing) and emits the flat
 * file list the installer copies. Zero dependencies; Node >= 20.
 *
 * Usage:
 *   node resolve-manifest.mjs --root <kit-dir>          # newline file list
 *   node resolve-manifest.mjs --root <kit-dir> --json   # { files, merge, copyIfMissing }
 */

import fs from "node:fs";
import path from "node:path";

const args = process.argv.slice(2);
const rootDir = path.resolve(
  args.includes("--root") ? args[args.indexOf("--root") + 1] : process.cwd(),
);
const jsonMode = args.includes("--json");

const manifestPath = path.join(rootDir, "manifest.json");
if (!fs.existsSync(manifestPath)) {
  console.error(`Error: manifest.json not found at ${manifestPath}`);
  process.exit(1);
}

let manifest;
try {
  manifest = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
} catch (err) {
  console.error(`Error: failed to parse manifest.json: ${err.message}`);
  process.exit(1);
}

/** Recursively collect every file under a directory, dotfiles included. */
function walk(dirAbs, relBase) {
  const out = [];
  let entries;
  try {
    entries = fs.readdirSync(dirAbs, { withFileTypes: true });
  } catch {
    return out;
  }
  for (const e of entries) {
    const rel = path.join(relBase, e.name);
    if (e.isDirectory()) out.push(...walk(path.join(dirAbs, e.name), rel));
    else if (e.isFile()) out.push(rel);
  }
  return out;
}

/** Resolve one include pattern to relative file paths. */
function resolvePattern(pattern) {
  if (pattern.endsWith("/**")) {
    const base = pattern.slice(0, -3);
    return walk(path.join(rootDir, base), base);
  }
  // Literal path (no glob): include if it exists and is a file.
  const abs = path.join(rootDir, pattern);
  return fs.existsSync(abs) && fs.statSync(abs).isFile() ? [pattern] : [];
}

const files = new Set();
for (const pattern of manifest.include || []) {
  for (const f of resolvePattern(pattern)) files.add(f);
}

const sorted = [...files].sort();

if (jsonMode) {
  console.log(
    JSON.stringify(
      {
        name: manifest.name || "minas",
        version: manifest.version || "0.0.0",
        files: sorted,
        merge: manifest.merge || [],
        copyIfMissing: manifest.copyIfMissing || [],
      },
      null,
      2,
    ),
  );
} else {
  console.log(sorted.join("\n"));
}
