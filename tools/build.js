"use strict";

const fs = require("fs");
const path = require("path");

const root = path.resolve(__dirname, "..");
const sourceRoot = path.join(root, "src");
const entry = path.join(sourceRoot, "plugin.lua");
const outputDirectory = path.join(root, "dist");
const artifact = path.join(outputDirectory, "NovaStar VX Series.qplug");
const banner = "-- Generated file. Edit src/, then run npm run build.\n";
const includePattern = /^\s*--\[\[\s*#include\s+"([^"\r\n]+)"\s*\]\]\s*$/gm;

function normalizeSource(source) {
  return source.replace(/^\uFEFF/, "").replace(/\r\n?/g, "\n");
}

function relativeLabel(file) {
  return path.relative(root, file).split(path.sep).join("/");
}

function assertInsideSourceTree(file, parent) {
  const relative = path.relative(sourceRoot, file);
  if (relative === "" || (!relative.startsWith(`..${path.sep}`) && relative !== ".." && !path.isAbsolute(relative))) {
    return;
  }
  throw new Error(`Include outside src/ is not allowed: ${relativeLabel(file)} (from ${relativeLabel(parent)})`);
}

function expandIncludes(file, stack = []) {
  const absolute = path.resolve(file);
  assertInsideSourceTree(absolute, stack[stack.length - 1] || entry);

  if (stack.includes(absolute)) {
    const chain = [...stack, absolute].map(relativeLabel).join(" -> ");
    throw new Error(`Circular include: ${chain}`);
  }
  if (!fs.existsSync(absolute)) {
    throw new Error(`Missing source file: ${relativeLabel(absolute)}`);
  }

  const source = normalizeSource(fs.readFileSync(absolute, "utf8"));
  return source.replace(includePattern, (_directive, relative) => {
    const child = path.resolve(path.dirname(absolute), relative);
    assertInsideSourceTree(child, absolute);
    if (!fs.existsSync(child)) {
      throw new Error(`Missing include "${relative}" from ${relativeLabel(absolute)}`);
    }
    const label = relativeLabel(child);
    return `\n-- BEGIN INCLUDE: ${label}\n${expandIncludes(child, [...stack, absolute])}\n-- END INCLUDE: ${label}\n`;
  });
}

function renderArtifact() {
  if (!fs.existsSync(entry)) {
    throw new Error(`Entry point not found: ${relativeLabel(entry)}`);
  }
  const expanded = expandIncludes(entry);
  return banner + expanded.replace(/\n*$/, "\n");
}

function build() {
  const rendered = renderArtifact();
  fs.mkdirSync(outputDirectory, { recursive: true });

  const previous = fs.existsSync(artifact) ? fs.readFileSync(artifact, "utf8") : null;
  if (previous !== rendered) {
    fs.writeFileSync(artifact, rendered, "utf8");
  }

  const changed = previous === rendered ? "unchanged" : "written";
  console.log(`${relativeLabel(artifact)} (${Buffer.byteLength(rendered, "utf8")} bytes, ${changed})`);
  return artifact;
}

if (require.main === module) {
  try {
    build();
  } catch (error) {
    console.error(`Build failed: ${error.message}`);
    process.exitCode = 1;
  }
}

module.exports = {
  artifact,
  banner,
  build,
  entry,
  expandIncludes,
  includePattern,
  normalizeSource,
  relativeLabel,
  renderArtifact,
  root,
  sourceRoot,
};

