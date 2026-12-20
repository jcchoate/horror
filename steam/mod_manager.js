const fs = require("fs/promises");
const path = require("path");

const API_VERSION = 1;
const MAX_MANIFEST_BYTES = 256 * 1024;
const MAX_MOD_BYTES = 128 * 1024 * 1024;
const MAX_MOD_FILES = 2048;
const MAX_RUNTIME_BYTES = 60 * 1024;
const MAX_SOUND_BYTES = 8 * 1024 * 1024;
const MAX_SOUND_RESPONSE_BYTES = 16 * 1024 * 1024;
const ID_RE = /^[a-z0-9][a-z0-9._-]{0,63}$/;
const VERSION_RE = /^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$/;
const MATERIALS = new Set(["floor", "wall", "ceiling", "pillar", "closet", "door", "fallenTile", "frame"]);
const EVENTS = new Set(["run.start", "menu.mods.open"]);
const MATERIAL_IDS = {
  floor: 0,
  wall: 1,
  ceiling: 2,
  pillar: 3,
  closet: 4,
  door: 5,
  fallenTile: 6,
  frame: 7,
};

function isObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function cleanText(value, maxLength = 180) {
  return String(value == null ? "" : value).replace(/[|~\r\n\t]/g, " ").trim().slice(0, maxLength);
}

function finiteNumber(value, min, max) {
  return typeof value === "number" && Number.isFinite(value) && value >= min && value <= max;
}

function normalizePosition(value) {
  if (Array.isArray(value) && value.length === 3 && value.every((n) => finiteNumber(n, -500, 500))) {
    return { x: value[0], y: value[1], z: value[2] };
  }
  if (isObject(value) && finiteNumber(value.x, -500, 500)
    && finiteNumber(value.y, -500, 500) && finiteNumber(value.z, -500, 500)) {
    return { x: value.x, y: value.y, z: value.z };
  }
  throw new Error("position must be [x, y, z] within -500..500");
}

function normalizeSize(value) {
  if (!Array.isArray(value) || value.length !== 3 || !value.every((n) => finiteNumber(n, 0.05, 12))) {
    throw new Error("size must be [width, height, depth] within 0.05..12");
  }
  return value;
}

function normalizeProp(raw) {
  if (!isObject(raw)) throw new Error("prop must be an object");
  const pos = normalizePosition(raw.position);
  const size = normalizeSize(raw.size);
  const material = String(raw.material || "frame");
  if (!MATERIALS.has(material)) throw new Error(`unknown material "${material}"`);
  const floor = raw.floor == null ? Math.max(1, Math.min(4, Math.floor(pos.y / 3.6) + 1)) : raw.floor;
  if (!Number.isInteger(floor) || floor < 1 || floor > 4) throw new Error("floor must be an integer from 1 to 4");
  const map = raw.map == null ? "all" : raw.map;
  if (!(map === "all" || (Number.isInteger(map) && map >= 1 && map <= 3))) {
    throw new Error("map must be \"all\" or preset 1, 2, or 3");
  }
  return { pos, size, material, floor, map };
}

function normalizeContent(raw) {
  if (raw == null) raw = {};
  if (!isObject(raw)) throw new Error("content must be an object");

  const textures = (raw.textures || []).map((item) => {
    if (!isObject(item) || !MATERIALS.has(item.material) || !/^#[0-9a-f]{6}$/i.test(item.color || "")) {
      throw new Error("textures entries need a supported material and #RRGGBB color");
    }
    return { material: item.material, color: item.color.toLowerCase() };
  });
  const props = (raw.props || []).map(normalizeProp);
  const entities = (raw.entities || []).map((item) => {
    if (!isObject(item) || item.type !== "prop") throw new Error("entities currently support only type \"prop\"");
    return normalizeProp(item);
  });
  const maps = (raw.maps || []).flatMap((map) => {
    if (!isObject(map) || !Number.isInteger(map.preset) || map.preset < 1 || map.preset > 3
      || !Array.isArray(map.props)) {
      throw new Error("maps entries need preset 1..3 and a props array");
    }
    return map.props.map((prop) => ({ ...normalizeProp({ ...prop, map: map.preset }), map: map.preset }));
  });
  const easterEggs = (raw.easterEggs || []).map((egg) => {
    if (!isObject(egg) || typeof egg.text !== "string" || egg.text.length > 48) {
      throw new Error("easterEggs entries need text of at most 48 characters");
    }
    const pos = normalizePosition(egg.position);
    const color = egg.color == null ? "#9e3026" : egg.color;
    if (typeof color !== "string" || !/^#[0-9a-f]{6}$/i.test(color)) {
      throw new Error("easter egg color must use #RRGGBB");
    }
    const floor = egg.floor == null ? Math.max(1, Math.min(4, Math.floor(pos.y / 3.6) + 1)) : egg.floor;
    if (!Number.isInteger(floor) || floor < 1 || floor > 4) throw new Error("easter egg floor must be 1..4");
    if (!Array.isArray(egg.strokes) || egg.strokes.length < 1 || egg.strokes.length > 256) {
      throw new Error("easter eggs need 1..256 line strokes");
    }
    const strokes = egg.strokes.map((line) => {
      if (!Array.isArray(line) || line.length !== 4 || !line.every((n) => finiteNumber(n, -2, 2))) {
        throw new Error("easter egg strokes must be [x1, y1, x2, y2] within -2..2");
      }
      return line;
    });
    const map = egg.map == null ? "all" : egg.map;
    if (!(map === "all" || (Number.isInteger(map) && map >= 1 && map <= 3))) {
      throw new Error("easter egg map must be \"all\" or preset 1, 2, or 3");
    }
    return {
      text: cleanText(egg.text, 48), pos, floor, map, yaw: finiteNumber(egg.yaw, -6.3, 6.3) ? egg.yaw : 0,
      color: color.toLowerCase(), strokes,
    };
  });

  const mechanics = {};
  const allowedMechanics = ["walkSpeedMultiplier", "sprintSpeedMultiplier", "monsterSpeedMultiplier"];
  if (raw.mechanics != null && !isObject(raw.mechanics)) throw new Error("mechanics must be an object");
  for (const key of allowedMechanics) {
    if (raw.mechanics && raw.mechanics[key] != null) {
      if (!finiteNumber(raw.mechanics[key], 0.5, 2.0)) throw new Error(`${key} must be within 0.5..2.0`);
      mechanics[key] = raw.mechanics[key];
    }
  }

  const sounds = (raw.sounds || []).map((sound) => {
    if (!isObject(sound) || typeof sound.file !== "string" || !EVENTS.has(sound.event)) {
      throw new Error("sounds need an allowed event and relative file path");
    }
    if (path.isAbsolute(sound.file) || sound.file.split(/[\\/]/).includes("..") || sound.file.includes(":")) {
      throw new Error("sound file paths must stay inside the mod folder");
    }
    const file = sound.file.replace(/\\/g, "/");
    if (![".wav", ".mp3"].includes(path.extname(file).toLowerCase())) {
      throw new Error("mod sounds must be .wav or .mp3 files");
    }
    return { event: sound.event, file };
  });

  return { textures, props, entities, maps, easterEggs, mechanics, sounds };
}

function validateManifest(manifest) {
  if (!isObject(manifest)) throw new Error("manifest root must be an object");
  if (typeof manifest.id !== "string" || !ID_RE.test(manifest.id)) {
    throw new Error("id must use lowercase letters, digits, dot, underscore, or hyphen");
  }
  for (const field of ["name", "description", "author", "version"]) {
    if (typeof manifest[field] !== "string" || manifest[field].trim() === "") {
      throw new Error(`${field} is required`);
    }
  }
  if (!VERSION_RE.test(manifest.version)) throw new Error("version must use MAJOR.MINOR.PATCH");
  if (manifest.apiVersion !== API_VERSION) throw new Error(`unsupported mod API version (expected ${API_VERSION})`);
  const gameVersion = manifest.gameVersion == null ? "*" : String(manifest.gameVersion);
  if (!["*", "1", "1.x", "^1", "1.0.0"].includes(gameVersion)) {
    throw new Error(`incompatible game version requirement "${gameVersion}"`);
  }
  const dependencies = manifest.dependencies == null ? [] : manifest.dependencies;
  if (!Array.isArray(dependencies) || dependencies.some((id) => typeof id !== "string" || !ID_RE.test(id))) {
    throw new Error("dependencies must be an array of mod IDs");
  }
  return {
    id: manifest.id,
    name: cleanText(manifest.name, 64),
    description: cleanText(manifest.description, 180),
    author: cleanText(manifest.author, 64),
    version: manifest.version,
    apiVersion: manifest.apiVersion,
    gameVersion,
    dependencies: [...new Set(dependencies)],
    content: normalizeContent(manifest.content),
  };
}

function colorToFloats(hex) {
  return [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255);
}

function wireField(value) {
  return cleanText(value, 180).replace(/[|~]/g, " ");
}

function modActionId(folder) {
  return ID_RE.test(folder) ? folder : `broken-${Buffer.from(folder).toString("hex").slice(0, 24)}`;
}

function isInsideDirectory(root, target) {
  const relative = path.relative(root, target);
  return relative !== "" && relative !== ".." && !relative.startsWith(`..${path.sep}`) && !path.isAbsolute(relative);
}

async function resolveModAsset(rootPath, relativePath) {
  const root = await fs.realpath(rootPath);
  const target = path.resolve(root, relativePath);
  if (!isInsideDirectory(root, target)) throw new Error("asset path escapes its mod folder");
  let current = root;
  for (const part of relativePath.split("/")) {
    if (!part || part === ".") continue;
    current = path.join(current, part);
    if ((await fs.lstat(current)).isSymbolicLink()) throw new Error("mod assets cannot be symbolic links");
  }
  const realTarget = await fs.realpath(target);
  if (!isInsideDirectory(root, realTarget)) throw new Error("asset path escapes its mod folder");
  return realTarget;
}

function createModManager({ userModsPath, bundledModsPath, showImportDialog }) {
  const enabledPath = path.join(path.dirname(userModsPath), "enabled-mods.json");

  async function ensureInitialized() {
    await fs.mkdir(userModsPath, { recursive: true });
    const state = await readState();
    try {
      const entries = await fs.readdir(bundledModsPath, { withFileTypes: true });
      for (const entry of entries) {
        if (!entry.isDirectory() || !ID_RE.test(entry.name) || state.removedBundled.has(entry.name)) continue;
        const destination = path.join(userModsPath, entry.name);
        try {
          await fs.access(destination);
        } catch {
          await copyModDirectory(path.join(bundledModsPath, entry.name), destination);
        }
      }
    } catch (error) {
      if (error.code !== "ENOENT") throw error;
    }
  }

  async function copyModDirectory(source, destination) {
    const root = await fs.realpath(source);
    let totalBytes = 0;
    let fileCount = 0;
    async function inspectDirectory(directory) {
      for (const entry of await fs.readdir(directory, { withFileTypes: true })) {
        const item = path.join(directory, entry.name);
        const stat = await fs.lstat(item);
        if (stat.isSymbolicLink()) continue;
        if (stat.isDirectory()) {
          await inspectDirectory(item);
        } else if (stat.isFile()) {
          fileCount += 1;
          totalBytes += stat.size;
          if (fileCount > MAX_MOD_FILES || totalBytes > MAX_MOD_BYTES) {
            throw new Error("mod folder exceeds the 2,048-file or 128 MB import limit");
          }
        }
      }
    }
    await inspectDirectory(root);
    await fs.cp(root, destination, {
      recursive: true,
      errorOnExist: true,
      force: false,
      filter: async (item) => !(await fs.lstat(item)).isSymbolicLink(),
    });
  }

  async function readState() {
    try {
      const parsed = JSON.parse(await fs.readFile(enabledPath, "utf8"));
      if (!isObject(parsed) || !Array.isArray(parsed.enabled)
        || parsed.enabled.some((id) => typeof id !== "string" || !ID_RE.test(id))
        || (parsed.removedBundled != null && (!Array.isArray(parsed.removedBundled)
          || parsed.removedBundled.some((id) => typeof id !== "string" || !ID_RE.test(id))))) {
        throw new Error("enabled-mods.json has an invalid shape");
      }
      return {
        enabled: new Set(parsed.enabled),
        removedBundled: new Set(parsed.removedBundled || []),
      };
    } catch (error) {
      if (error.code === "ENOENT") return { enabled: new Set(), removedBundled: new Set() };
      throw error;
    }
  }

  async function writeState(state) {
    const temp = `${enabledPath}.tmp`;
    await fs.writeFile(temp, JSON.stringify({
      enabled: [...state.enabled].sort(),
      removedBundled: [...state.removedBundled].sort(),
    }, null, 2), "utf8");
    await fs.rename(temp, enabledPath);
  }

  async function readEnabled() {
    return (await readState()).enabled;
  }

  async function writeEnabled(enabled) {
    const state = await readState();
    state.enabled = enabled;
    await writeState(state);
  }

  async function readRecord(folder) {
    const folderPath = path.join(userModsPath, folder);
    try {
      const manifestPath = path.join(folderPath, "manifest.json");
      const stat = await fs.lstat(manifestPath);
      if (stat.isSymbolicLink() || !stat.isFile() || stat.size > MAX_MANIFEST_BYTES) {
        throw new Error("manifest.json is missing, linked, or exceeds size limit");
      }
      const manifest = validateManifest(JSON.parse(await fs.readFile(manifestPath, "utf8")));
      if (manifest.id !== folder) throw new Error("manifest id must match its mod folder name");
      await validateSoundAssets(folderPath, manifest);
      return { folder, actionId: manifest.id, manifest, error: "" };
    } catch (error) {
      return {
        folder,
        actionId: modActionId(folder),
        manifest: {
          id: modActionId(folder),
          name: `BROKEN MOD: ${cleanText(folder, 48)}`,
          description: "This mod could not be loaded.",
          author: "UNKNOWN",
          version: "0.0.0",
          dependencies: [],
          content: { textures: [], props: [], entities: [], maps: [], easterEggs: [], mechanics: {}, sounds: [] },
        },
        error: String(error.message || error),
      };
    }
  }

  async function validateSoundAssets(rootPath, manifest) {
    for (const sound of manifest.content.sounds) {
      const realTarget = await resolveModAsset(rootPath, sound.file);
      const stat = await fs.stat(realTarget);
      if (!stat.isFile() || stat.size > MAX_SOUND_BYTES) {
        throw new Error(`sound "${sound.file}" is missing or exceeds 8 MB`);
      }
    }
  }

  async function scan() {
    const names = await fs.readdir(userModsPath, { withFileTypes: true });
    const records = [];
    for (const entry of names.sort((a, b) => a.name.localeCompare(b.name))) {
      if (entry.isDirectory()) records.push(await readRecord(entry.name));
    }
    return records;
  }

  function dependencyError(record, byId, enabled, visiting = new Set()) {
    if (record.error) return record.error;
    if (record.manifest.apiVersion !== API_VERSION) return `requires mod API ${record.manifest.apiVersion}`;
    if (visiting.has(record.manifest.id)) return "dependency cycle detected";
    visiting.add(record.manifest.id);
    for (const dependencyId of record.manifest.dependencies) {
      const dependency = byId.get(dependencyId);
      if (!dependency) return `missing dependency: ${dependencyId}`;
      if (!enabled.has(dependencyId)) return `dependency is disabled: ${dependencyId}`;
      const error = dependencyError(dependency, byId, enabled, visiting);
      if (error) return `dependency ${dependencyId}: ${error}`;
    }
    visiting.delete(record.manifest.id);
    return "";
  }

  async function buildState() {
    await ensureInitialized();
    const enabled = await readEnabled();
    const records = await scan();
    const byId = new Map(records.map((record) => [record.manifest.id, record]));
    const mods = records.map((record) => {
      const isEnabled = enabled.has(record.manifest.id);
      const error = isEnabled ? dependencyError(record, byId, enabled) : record.error;
      return {
        id: record.actionId,
        name: record.manifest.name,
        description: record.manifest.description,
        author: record.manifest.author,
        version: record.manifest.version,
        enabled: isEnabled,
        status: error ? "ERROR" : isEnabled ? "ENABLED" : "DISABLED",
        error,
        removable: true,
      };
    });

    const wire = [];
    for (const item of mods) {
      wire.push([
        "M", item.id, item.name, item.version, item.author, item.description,
        item.enabled ? "1" : "0", item.status, item.error, "1",
      ].map(wireField).join("|"));
    }
    for (const record of records) {
      const isEnabled = enabled.has(record.manifest.id);
      if (!isEnabled || dependencyError(record, byId, enabled)) continue;
      const modId = record.manifest.id;
      const content = record.manifest.content;
      for (const tint of content.textures) {
        wire.push(["T", modId, MATERIAL_IDS[tint.material], ...colorToFloats(tint.color)].join("|"));
      }
      for (const prop of [...content.props, ...content.entities, ...content.maps]) {
        wire.push([
          "P", modId, prop.map, prop.pos.x, prop.pos.y, prop.pos.z,
          prop.size[0], prop.size[1], prop.size[2], MATERIAL_IDS[prop.material], prop.floor,
        ].join("|"));
      }
      for (const egg of content.easterEggs) {
        for (const stroke of egg.strokes) {
          wire.push([
            "E", modId, egg.map, egg.pos.x, egg.pos.y, egg.pos.z, egg.yaw, egg.floor,
            wireField(egg.text), egg.color, ...stroke,
          ].map(wireField).join("|"));
        }
      }
      for (const [key, value] of Object.entries(content.mechanics)) {
        wire.push(["G", modId, key, value].join("|"));
      }
      for (const sound of content.sounds) {
        wire.push(["S", modId, sound.event, wireField(sound.file)].join("|"));
      }
    }
    const state = wire.join("~");
    if (Buffer.byteLength(state, "utf8") > MAX_RUNTIME_BYTES) {
      throw new Error("mod state sent to the game exceeds the 60 KB transfer limit");
    }
    const active = records
      .filter((record) => enabled.has(record.manifest.id) && !dependencyError(record, byId, enabled))
      .map((record) => record.manifest.id);
    return { mods, wire: state, enabled: [...enabled], active };
  }

  async function importDirectory(source) {
    if (!source) return null;
    await ensureInitialized();
    const sourcePath = path.resolve(source);
    const sourceStat = await fs.lstat(sourcePath);
    if (!sourceStat.isDirectory() || sourceStat.isSymbolicLink()) throw new Error("select a real mod folder");
    const manifestStat = await fs.lstat(path.join(sourcePath, "manifest.json"));
    if (manifestStat.isSymbolicLink() || !manifestStat.isFile() || manifestStat.size > MAX_MANIFEST_BYTES) {
      throw new Error("manifest.json is missing, linked, or exceeds size limit");
    }
    const manifest = validateManifest(JSON.parse(await fs.readFile(path.join(sourcePath, "manifest.json"), "utf8")));
    await validateSoundAssets(sourcePath, manifest);
    const destination = path.resolve(userModsPath, manifest.id);
    if (!destination.startsWith(`${path.resolve(userModsPath)}${path.sep}`)) throw new Error("invalid mod destination");
    try {
      await fs.access(destination);
      throw new Error(`mod "${manifest.id}" is already installed`);
    } catch (error) {
      if (error.code !== "ENOENT") throw error;
    }
    await copyModDirectory(sourcePath, destination);
    return manifest.id;
  }

  async function findRecord(id) {
    if (typeof id !== "string" || !id) throw new Error("mod ID is required");
    await ensureInitialized();
    const records = await scan();
    const found = records.find((record) => record.actionId === id);
    if (!found) throw new Error(`mod "${id}" is not installed`);
    return found;
  }

  async function setEnabled(id, value) {
    const record = await findRecord(id);
    const enabled = await readEnabled();
    const records = await scan();
    const byId = new Map(records.map((item) => [item.manifest.id, item]));
    if (value) {
      if (record.error) throw new Error(record.error);
      if (record.manifest.apiVersion !== API_VERSION) throw new Error(`mod requires API ${record.manifest.apiVersion}`);
      for (const dependencyId of record.manifest.dependencies) {
        const dependency = byId.get(dependencyId);
        if (!dependency) throw new Error(`install dependency "${dependencyId}" first`);
        if (!enabled.has(dependencyId)) throw new Error(`enable dependency "${dependencyId}" first`);
        const dependencyIssue = dependencyError(dependency, byId, enabled);
        if (dependencyIssue) throw new Error(dependencyIssue);
      }
      enabled.add(record.manifest.id);
    } else {
      for (const candidate of records) {
        if (!enabled.has(candidate.manifest.id) || candidate.manifest.id === record.manifest.id) continue;
        if (candidate.manifest.dependencies.includes(record.manifest.id)) {
          throw new Error(`disable "${candidate.manifest.name}" before disabling this dependency`);
        }
      }
      enabled.delete(record.manifest.id);
    }
    await writeEnabled(enabled);
  }

  async function remove(id) {
    const record = await findRecord(id);
    const state = await readState();
    for (const candidate of await scan()) {
      if (state.enabled.has(candidate.manifest.id) && candidate.manifest.dependencies.includes(record.manifest.id)) {
        throw new Error(`disable "${candidate.manifest.name}" before removing this dependency`);
      }
    }
    const root = await fs.realpath(userModsPath);
    const target = await fs.realpath(path.join(root, record.folder));
    if (target === root || !target.startsWith(`${root}${path.sep}`)) throw new Error("refusing to remove a path outside the mods folder");
    state.enabled.delete(record.manifest.id);
    try {
      await fs.access(path.join(bundledModsPath, record.folder));
      state.removedBundled.add(record.folder);
    } catch (error) {
      if (error.code !== "ENOENT") throw error;
    }
    await writeState(state);
    await fs.rm(target, { recursive: true, force: false });
  }

  async function rollbackImportedDirectory(id) {
    const root = await fs.realpath(userModsPath);
    const target = await fs.realpath(path.join(root, id));
    if (!isInsideDirectory(root, target)) throw new Error("refusing to roll back a path outside the mods folder");
    await fs.rm(target, { recursive: true, force: false });
  }

  async function soundsFor(eventName) {
    if (!EVENTS.has(eventName)) throw new Error("unknown mod sound event");
    const state = await buildState();
    const active = new Set(state.active);
    const records = await scan();
    const files = [];
    let responseBytes = 0;
    for (const record of records) {
      if (!active.has(record.manifest.id)) continue;
      for (const sound of record.manifest.content.sounds) {
        if (sound.event !== eventName) continue;
        const realTarget = await resolveModAsset(path.join(userModsPath, record.folder), sound.file);
        const stat = await fs.stat(realTarget);
        if (!stat.isFile() || stat.size > MAX_SOUND_BYTES) throw new Error("mod sound is missing or exceeds 8 MB");
        responseBytes += stat.size;
        if (files.length >= 8 || responseBytes > MAX_SOUND_RESPONSE_BYTES) {
          throw new Error("mod sound event exceeds the eight-file or 16 MB playback limit");
        }
        files.push({ mime: sound.file.toLowerCase().endsWith(".wav") ? "audio/wav" : "audio/mpeg", data: await fs.readFile(realTarget) });
      }
    }
    return files;
  }

  async function handle(request) {
    if (!isObject(request) || typeof request.action !== "string") throw new Error("invalid mod manager request");
    if (request.action === "list" || request.action === "reload") return buildState();
    if (request.action === "import") {
      const source = await showImportDialog();
      const importedId = await importDirectory(source);
      try {
        return await buildState();
      } catch (error) {
        if (importedId) await rollbackImportedDirectory(importedId);
        throw error;
      }
    }
    if (request.action === "toggle") {
      const previous = await readEnabled();
      await setEnabled(request.id, request.enabled === true);
      try {
        return await buildState();
      } catch (error) {
        try {
          await writeEnabled(previous);
        } catch (restoreError) {
          throw new Error(`mod change failed and could not restore enable state: ${restoreError.message || restoreError}`);
        }
        throw error;
      }
    }
    if (request.action === "remove") {
      await remove(request.id);
      return buildState();
    }
    if (request.action === "play") return { sounds: await soundsFor(request.event) };
    throw new Error(`unsupported mod manager action "${request.action}"`);
  }

  return { ensureInitialized, handle };
}

module.exports = { createModManager, validateManifest, API_VERSION };
