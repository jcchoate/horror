const assert = require("node:assert/strict");
const fs = require("node:fs/promises");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const { createModManager, validateManifest } = require("./mod_manager");

function manifest(id, overrides = {}) {
  return {
    id,
    name: id,
    description: "Test mod",
    author: "Test",
    version: "1.0.0",
    apiVersion: 1,
    gameVersion: "1.x",
    dependencies: [],
    content: {},
    ...overrides,
  };
}

async function fixture(t, bundled = {}) {
  const root = await fs.mkdtemp(path.join(os.tmpdir(), "kill-the-light-mods-"));
  t.after(() => fs.rm(root, { recursive: true, force: true }));
  const userModsPath = path.join(root, "user-data", "mods");
  const bundledModsPath = path.join(root, "bundled");
  await fs.mkdir(bundledModsPath, { recursive: true });
  for (const [id, value] of Object.entries(bundled)) {
    const folder = path.join(bundledModsPath, id);
    await fs.mkdir(folder, { recursive: true });
    await fs.writeFile(path.join(folder, "manifest.json"), JSON.stringify(value));
  }
  const createManager = (showImportDialog = async () => null) => createModManager({
    userModsPath,
    bundledModsPath,
    showImportDialog,
  });
  return { root, userModsPath, createManager };
}

test("validates API version and supported content fields", () => {
  const example = require("../mods/field-notes/manifest.json");
  assert.equal(validateManifest(example).id, "field-notes");
  const normalized = validateManifest(manifest("sample", {
    content: { textures: [{ material: "wall", color: "#aabbcc" }] },
  }));
  assert.equal(normalized.content.textures[0].color, "#aabbcc");
  assert.throws(() => validateManifest(manifest("bad", { apiVersion: 2 })), /API version/);
  assert.throws(() => validateManifest(manifest("bad", {
    content: { sounds: [{ event: "run.start", file: "../outside.wav" }] },
  })), /inside the mod folder/);
});

test("persists enabled content and remembers removal of bundled mods", async (t) => {
  const sample = manifest("field-notes", {
    content: {
      props: [{
        position: [1, 2, 3],
        size: [0.2, 0.3, 0.4],
        material: "frame",
        floor: 1,
      }],
      easterEggs: [{
        text: "mark",
        position: [1, 2, 3],
        floor: 1,
        color: "#9e3026",
        strokes: [[0, 0, 0.1, 0]],
      }],
    },
  });
  const { createManager } = await fixture(t, { "field-notes": sample });
  const manager = createManager();
  const listed = await manager.handle({ action: "list" });
  assert.equal(listed.mods[0].enabled, false);

  const enabled = await manager.handle({ action: "toggle", id: "field-notes", enabled: true });
  assert.deepEqual(enabled.active, ["field-notes"]);
  assert.match(enabled.wire, /P\|field-notes\|all\|1\|2\|3/);
  assert.match(enabled.wire, /E\|field-notes\|all\|1\|2\|3\|0\|1\|mark\|#9e3026\|0\|0\|0\.1\|0/);

  const restarted = createManager();
  assert.deepEqual((await restarted.handle({ action: "list" })).enabled, ["field-notes"]);
  await restarted.handle({ action: "remove", id: "field-notes" });
  assert.equal((await restarted.handle({ action: "list" })).mods.length, 0);
});

test("blocks enabling a mod with a missing dependency", async (t) => {
  const imported = manifest("dependent", { dependencies: ["required-mod"] });
  const { root, createManager } = await fixture(t);
  const source = path.join(root, "import", "dependent");
  await fs.mkdir(source, { recursive: true });
  await fs.writeFile(path.join(source, "manifest.json"), JSON.stringify(imported));
  const manager = createManager(async () => source);
  await manager.handle({ action: "import" });
  await assert.rejects(
    manager.handle({ action: "toggle", id: "dependent", enabled: true }),
    /install dependency "required-mod" first/,
  );
});
