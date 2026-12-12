"use strict";

const crypto = require("crypto");
const fs = require("fs");
const path = require("path");
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = require("fengari");
const {
  artifact,
  includePattern,
  relativeLabel,
  renderArtifact,
  root,
} = require("./build");

const packageMetadata = require(path.join(root, "package.json"));

const expectedPages = ["Setup", "Operation", "Layers", "Inputs", "Diagnostics", "Shortcuts", "Help"];
const expectedControls = {
  IPAddress: { pinStyle: "Both" },
  Connect: { pinStyle: "Both" },
  Connected: { pinStyle: "Output" },
  DetectedModel: { pinStyle: "Output" },
  ModeID: { pinStyle: "Output" },
  Refresh: { pinStyle: "Input" },
  LastSeen: { pinStyle: "Output" },
  Status: { pinStyle: "Output" },
  Brightness: { pinStyle: "Both" },
  Normal: { pinStyle: "Input" },
  Freeze: { pinStyle: "Input" },
  Blackout: { pinStyle: "Input" },
  TestPattern: { pinStyle: "Both" },
  ApplyTestPattern: { pinStyle: "Input" },
  PresetRecall: { pinStyle: "Input", count: 10 },
  Layer: { pinStyle: "Both" },
  Input: { pinStyle: "Both" },
  ApplyInput: { pinStyle: "Input" },
  InputName: { pinStyle: "Output", count: 8 },
  InputSignalPresent: { pinStyle: "Output", count: 8 },
  InputResolution: { pinStyle: "Output", count: 8 },
  InputFrameRate: { pinStyle: "Output", count: 8 },
  InputScanType: { pinStyle: "Output", count: 8 },
  LastCommand: { pinStyle: "Output" },
  LastTX: { pinStyle: "Output" },
  LastRX: { pinStyle: "Output" },
  LastError: { pinStyle: "Output" },
  AckLatencyMs: { pinStyle: "Output" },
  QueueDepth: { pinStyle: "Output" },
  TxCount: { pinStyle: "Output" },
  RxCount: { pinStyle: "Output" },
  TimeoutCount: { pinStyle: "Output" },
  ChecksumErrorCount: { pinStyle: "Output" },
  Shortcut: { pinStyle: "Input", count: 12 },
  ShortcutEditMode: { userPin: false },
  ShortcutSelectedSlot: { userPin: false },
  ShortcutAction: { userPin: false },
  ShortcutLayer: { userPin: false },
  ShortcutInput: { userPin: false },
  ShortcutPreset: { userPin: false },
  ShortcutPattern: { userPin: false },
  ShortcutBrightness: { userPin: false },
  ShortcutLabel: { userPin: false },
  ShortcutApply: { userPin: false },
  ShortcutClear: { userPin: false },
  ShortcutEditorStatus: { userPin: false },
  ShortcutConfigAction: { userPin: false, count: 12 },
  ShortcutConfigLayer: { userPin: false, count: 12 },
  ShortcutConfigInput: { userPin: false, count: 12 },
  ShortcutConfigPreset: { userPin: false, count: 12 },
  ShortcutConfigPattern: { userPin: false, count: 12 },
  ShortcutConfigBrightness: { userPin: false, count: 12 },
  ShortcutConfigLabel: { userPin: false, count: 12 },
  ShortcutConfigVersion: { userPin: false },
};

function verifyLuaSyntax(name, source) {
  const state = lauxlib.luaL_newstate();
  lualib.luaL_openlibs(state);
  const status = lauxlib.luaL_loadbuffer(
    state,
    to_luastring(source),
    null,
    to_luastring(name),
  );
  if (status !== lua.LUA_OK) {
    throw new Error(`Lua syntax error: ${to_jsstring(lua.lua_tostring(state, -1))}`);
  }
}

function readQuotedField(block, field) {
  const match = block.match(new RegExp(`\\b${field}\\s*=\\s*"([^"]+)"`));
  return match ? match[1] : null;
}

function verifyPluginMetadata(source) {
  const metadataMatch = source.match(/PluginInfo\s*=\s*\{([\s\S]*?)\n\}/);
  if (!metadataMatch) throw new Error("PluginInfo metadata table was not found.");

  const metadata = metadataMatch[1];
  const name = readQuotedField(metadata, "Name");
  const version = readQuotedField(metadata, "Version");
  const buildVersion = readQuotedField(metadata, "BuildVersion");
  const id = readQuotedField(metadata, "Id");
  if (name !== "Video~NovaStar~VX Series") {
    throw new Error(`Unexpected PluginInfo.Name: ${name || "missing"}`);
  }
  if (version !== packageMetadata.version) {
    throw new Error(`Plugin version ${version || "missing"} differs from package version ${packageMetadata.version}.`);
  }
  if (buildVersion !== `${packageMetadata.version}.0`) {
    throw new Error(`Plugin build version ${buildVersion || "missing"} differs from expected ${packageMetadata.version}.0.`);
  }
  if (id !== "eaeb202d-477f-42f6-b0d5-afd856adca1a") {
    throw new Error(`PluginInfo.Id changed unexpectedly: ${id || "missing"}.`);
  }
}

function verifyPages(source) {
  const pageMatch = source.match(/NovaStarPageNames\s*=\s*\{([^}]*)\}/);
  if (!pageMatch) throw new Error("NovaStarPageNames was not found.");
  const pages = [...pageMatch[1].matchAll(/"([^"]+)"/g)].map((match) => match[1]);
  if (JSON.stringify(pages) !== JSON.stringify(expectedPages)) {
    throw new Error(`Unexpected page contract: ${pages.join(", ") || "none"}`);
  }
}

function verifyControls(source) {
  const controls = new Map();
  const blockPattern = /AddControl\(controls,\s*\{([\s\S]*?)\}\s*\)/g;
  for (const match of source.matchAll(blockPattern)) {
    const block = match[1];
    const name = readQuotedField(block, "Name");
    if (!name) throw new Error("A control definition is missing Name.");
    if (controls.has(name)) throw new Error(`Duplicate control definition: ${name}`);
    controls.set(name, block);
  }

  const expectedNames = Object.keys(expectedControls);
  const actualNames = [...controls.keys()];
  const missing = expectedNames.filter((name) => !controls.has(name));
  const unexpected = actualNames.filter((name) => !expectedControls[name]);
  if (missing.length || unexpected.length) {
    throw new Error(`Control contract mismatch (missing: ${missing.join(", ") || "none"}; unexpected: ${unexpected.join(", ") || "none"}).`);
  }

  for (const [name, expected] of Object.entries(expectedControls)) {
    const block = controls.get(name);
    const isUserPin = /\bUserPin\s*=\s*true\b/.test(block);
    if (expected.userPin === false) {
      if (isUserPin) throw new Error(`${name} must remain internal and not expose a Q-SYS user pin.`);
    } else {
      if (!isUserPin) throw new Error(`${name} must be exposed as a Q-SYS user pin.`);
      const pinStyle = readQuotedField(block, "PinStyle");
      if (pinStyle !== expected.pinStyle) {
        throw new Error(`${name} has PinStyle ${pinStyle || "missing"}; expected ${expected.pinStyle}.`);
      }
    }
    const countMatch = block.match(/\bCount\s*=\s*(\d+)/);
    const count = countMatch ? Number(countMatch[1]) : 1;
    if (count !== (expected.count || 1)) {
      throw new Error(`${name} has Count ${count}; expected ${expected.count || 1}.`);
    }
  }
}

function verifySafetyDefaults(source) {
  const ipControl = source.match(/AddControl\(controls,\s*\{[^{}]*\bName\s*=\s*"IPAddress"[^{}]*\}\s*\)/);
  if (!ipControl || !/\bDefaultValue\s*=\s*""/.test(ipControl[0])) {
    throw new Error("IPAddress must have an empty distribution default.");
  }
  if (!/\bPort\s*=\s*5200\b/.test(source)) {
    throw new Error("The fixed NovaStar VX TCP port (5200) was not found.");
  }
}

function verify() {
  if (!fs.existsSync(artifact)) {
    throw new Error("Artifact missing. Run npm run build first.");
  }

  const built = fs.readFileSync(artifact, "utf8");
  const expected = renderArtifact();
  if (built !== expected) {
    throw new Error("Artifact differs from src/. Run npm run build and verify again.");
  }
  if (built.charCodeAt(0) === 0xfeff) {
    throw new Error("Artifact contains a UTF-8 BOM.");
  }
  if (built.includes("\r")) {
    throw new Error("Artifact contains non-deterministic CRLF line endings.");
  }

  includePattern.lastIndex = 0;
  if (includePattern.test(built)) {
    throw new Error("Artifact still contains an include directive.");
  }
  if (!built.trim()) {
    throw new Error("Artifact is empty.");
  }

  verifyLuaSyntax(relativeLabel(artifact), built);
  verifyPluginMetadata(built);
  verifyPages(built);
  verifyControls(built);
  verifySafetyDefaults(built);

  const bytes = Buffer.from(built, "utf8");
  const hash = crypto.createHash("sha256").update(bytes).digest("hex").toUpperCase();
  console.log(`Verified ${relativeLabel(artifact)} (${bytes.length} bytes)`);
  console.log(`SHA-256 ${hash}`);
  return hash;
}

if (require.main === module) {
  try {
    verify();
  } catch (error) {
    console.error(`Verification failed: ${error.message}`);
    process.exitCode = 1;
  }
}

module.exports = {
  expectedControls,
  expectedPages,
  verify,
  verifyControls,
  verifyLuaSyntax,
  verifyPages,
  verifyPluginMetadata,
  verifySafetyDefaults,
};
