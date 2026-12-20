const { app, BrowserWindow, ipcMain, session, clipboard, dialog } = require("electron");
const path = require("path");
const fs = require("fs");
const steamworks = require("steamworks.js");
const discovery = require("./discovery");
const { createModManager } = require("./mod_manager");

const GAME_TAG = "killthelight_v1";
const PKT_GAME = 0x01;
const PKT_VOICE = 0x02;

function resolveAsset(rel, resName) {
  const resPath = path.join(process.resourcesPath || "", resName);
  if (fs.existsSync(resPath)) return resPath;
  return path.join(__dirname, rel);
}

function readAppId() {
  try {
    const p = resolveAsset("steam_appid.txt", "steam_appid.txt");
    if (fs.existsSync(p)) {
      const n = parseInt(fs.readFileSync(p, "utf8").trim(), 10);
      if (n > 0) return n;
    }
  } catch (_) {}
  return 480;
}

const appId = readAppId();
let steam = null;
let steamErr = "";

try {
  process.env.SteamAppId = String(appId);
  process.env.SteamGameId = String(appId);
  steam = steamworks.init(appId);
  steamworks.electronEnableSteamOverlay();
} catch (err) {
  steamErr = String((err && err.message) || err || "Steam init failed");
}

app.commandLine.appendSwitch("enable-unsafe-webgpu");
app.commandLine.appendSwitch("disable-gpu-sandbox");

let win = null;
let modManager = null;
let myLobby = null;
let role = ""; // "" | "host" | "guest"
let hostSteamId = null; // bigint when guest
let mySlot = 1;
let roomCode = "";
const hostGuests = new Map(); // steamIdStr -> { steamId: bigint, slot: number }
let lobbyBeatTimer = null;

function sendToRenderer(channel, payload) {
  if (win && !win.isDestroyed() && win.webContents) {
    win.webContents.send(channel, payload);
  }
}

function setStatus(s) {
  sendToRenderer("steam-status", s);
}

function enqueueIn(msg) {
  sendToRenderer("steam-net-in", String(msg));
}

function freeSlot() {
  const used = new Set();
  for (const g of hostGuests.values()) used.add(g.slot);
  for (let s = 2; s <= 30; s++) {
    if (!used.has(s)) return s;
  }
  return 0;
}

function sendGamePkt(targetId, text) {
  if (!steam) return;
  const payload = Buffer.from(String(text), "utf8");
  const pkt = Buffer.allocUnsafe(1 + payload.length);
  pkt[0] = PKT_GAME;
  payload.copy(pkt, 1);
  try {
    steam.networking.sendP2PPacket(targetId, steam.networking.SendType.Reliable, pkt);
  } catch (_) {}
}

function sendVoiceRaw(targetId, fromSlot, pcmBytes) {
  if (!steam || !pcmBytes || pcmBytes.length === 0) return;
  const pkt = Buffer.allocUnsafe(2 + pcmBytes.length);
  pkt[0] = PKT_VOICE;
  pkt[1] = fromSlot & 0xff;
  Buffer.from(pcmBytes).copy(pkt, 2);
  try {
    steam.networking.sendP2PPacket(targetId, steam.networking.SendType.UnreliableNoDelay, pkt);
  } catch (_) {}
}

function updateLobbyPlayerMeta() {
  if (!myLobby || role !== "host") return;
  try {
    myLobby.setData("players", String(1 + hostGuests.size));
    myLobby.setData("ts", String(Date.now()));
  } catch (_) {}
  discovery.updateHostCount(1 + hostGuests.size);
}

function leaveSession() {
  discovery.clearHost();
  if (lobbyBeatTimer) {
    clearInterval(lobbyBeatTimer);
    lobbyBeatTimer = null;
  }
  if (myLobby) {
    try { myLobby.leave(); } catch (_) {}
    myLobby = null;
  }
  hostGuests.clear();
  hostSteamId = null;
  role = "";
  mySlot = 1;
  roomCode = "";
  if (steam) {
    try { steam.localplayer.setRichPresence("status", "In Menus"); } catch (_) {}
  }
  setStatus("offline");
}

function dropGuest(steamIdStr) {
  const g = hostGuests.get(steamIdStr);
  if (!g) return;
  hostGuests.delete(steamIdStr);
  enqueueIn("LEFT;" + g.slot);
  enqueueIn("CNT;" + hostGuests.size);
  updateLobbyPlayerMeta();
  if (hostGuests.size === 0 && role === "host") {
    setStatus("waiting");
  }
}

async function hostLobby(code, hostName, mapPreset) {
  leaveSession();
  if (!steam) {
    setStatus("err:nosteam");
    return;
  }
  role = "host";
  mySlot = 1;
  roomCode = code;
  setStatus("waiting");
  try {
    const lob = await steam.matchmaking.createLobby(steam.matchmaking.LobbyType.Public, 30);
    myLobby = lob;
    const pName = hostName || steam.localplayer.getName() || "HOST";
    lob.mergeFullData({
      ktl_game: GAME_TAG,
      code: code,
      name: String(pName).slice(0, 18),
      map: String(mapPreset || 1),
      players: "1",
      ts: String(Date.now()),
    });
    steam.localplayer.setRichPresence("connect", String(lob.id));
    steam.localplayer.setRichPresence("status", "Hosting Lobby (" + code + ")");
    discovery.announceHost({
      code,
      lobbyId: String(lob.id),
      name: String(pName).slice(0, 18),
      players: 1,
      map: Number(mapPreset) || 1,
    });
    if (lobbyBeatTimer) clearInterval(lobbyBeatTimer);
    lobbyBeatTimer = setInterval(updateLobbyPlayerMeta, 5000);
  } catch (_) {
    setStatus("err:sig");
  }
}

async function listLobbies() {
  discovery.refresh();
  const steamRows = [];
  if (steam) {
    try {
      const all = await steam.matchmaking.getLobbies();
      const mySid = steam.localplayer.getSteamId().steamId64;
      for (const l of all) {
        try {
          if (l.getData("ktl_game") !== GAME_TAG) continue;
          const owner = l.getOwner();
          if (owner && owner.steamId64 === mySid) continue;
          const code = (l.getData("code") || "").replace(/[,|~]/g, "");
          if (!code) continue;
          const name = (l.getData("name") || "HOST").replace(/[,|~]/g, " ");
          const players = parseInt(l.getData("players") || "1", 10) || Number(l.getMemberCount()) || 1;
          const map = parseInt(l.getData("map") || "1", 10) || 1;
          steamRows.push({ code, name, players, map, lobbyId: String(l.id) });
        } catch (_) {}
      }
    } catch (_) {}
  }
  const merged = discovery.pruneAndMerge(steamRows);
  const rows = merged.map((it) => `${it.code},${String(it.name || "HOST").replace(/[,|~]/g, " ")},${it.players || 1},${it.map || 1}`);
  enqueueIn("LANLIST|" + rows.join("~"));
}

function finishJoinedLobby(joined, fromInvite = false) {
  myLobby = joined;
  const owner = joined.getOwner();
  hostSteamId = owner.steamId64;
  roomCode = (joined.getData("code") || "STML").toUpperCase();
  sendToRenderer("steam-room", roomCode);
  if (fromInvite) {
    enqueueIn("STEAMJOIN|" + roomCode);
  }
  steam.networking.acceptP2PSession(hostSteamId);
  sendGamePkt(hostSteamId, "HELLO");
  try { steam.localplayer.setRichPresence("status", "In Co-op Lobby"); } catch (_) {}
}

async function joinLobbyObj(lob, fromInvite = false) {
  try {
    const joined = await lob.join();
    finishJoinedLobby(joined, fromInvite);
  } catch (_) {
    setStatus("err:sig");
  }
}

async function joinByCode(code) {
  leaveSession();
  if (!steam) {
    setStatus("err:nosteam");
    return;
  }
  role = "guest";
  roomCode = code;
  setStatus("connecting");
  try {
    const clean = code.trim().toUpperCase();
    // Instant join via direct lobbyId from local UDP beacon or MQTT index (bypasses AppID 480 global cap)
    const directId = discovery.findLobbyId(clean);
    if (directId) {
      try {
        const joined = await steam.matchmaking.joinLobby(BigInt(directId));
        if (joined) {
          finishJoinedLobby(joined, false);
          return;
        }
      } catch (_) {}
    }
    const all = await steam.matchmaking.getLobbies();
    const target = all.find((l) => {
      try {
        return l.getData("ktl_game") === GAME_TAG && (l.getData("code") || "").toUpperCase() === clean;
      } catch (_) {
        return false;
      }
    });
    if (!target) {
      setStatus("err:notfound");
      return;
    }
    await joinLobbyObj(target, false);
  } catch (_) {
    setStatus("err:sig");
  }
}

async function joinByLobbyId(lobbyIdBigInt) {
  leaveSession();
  if (!steam) {
    setStatus("err:nosteam");
    return;
  }
  role = "guest";
  setStatus("connecting");
  try {
    const joined = await steam.matchmaking.joinLobby(lobbyIdBigInt);
    finishJoinedLobby(joined, true);
  } catch (_) {
    setStatus("err:sig");
  }
}

if (steam) {
  steam.callback.register(steam.callback.SteamCallback.P2PSessionRequest, (ev) => {
    try { steam.networking.acceptP2PSession(ev.remote); } catch (_) {}
  });
  steam.callback.register(steam.callback.SteamCallback.P2PSessionConnectFail, (ev) => {
    const sidStr = String(ev.remote);
    if (role === "host") dropGuest(sidStr);
    else if (role === "guest" && hostSteamId === ev.remote) setStatus("err:ice");
  });
  steam.callback.register(steam.callback.SteamCallback.GameLobbyJoinRequested, (ev) => {
    if (ev && ev.lobby_steam_id) {
      joinByLobbyId(BigInt(ev.lobby_steam_id));
    }
  });
  steam.callback.register(steam.callback.SteamCallback.LobbyChatUpdate, (ev) => {
    if (role === "host" && myLobby && BigInt(ev.lobby) === myLobby.id) {
      try {
        const curMembers = new Set(myLobby.getMembers().map((m) => String(m.steamId64)));
        for (const sidStr of Array.from(hostGuests.keys())) {
          if (!curMembers.has(sidStr)) dropGuest(sidStr);
        }
      } catch (_) {}
    }
  });
}

function pumpSteam() {
  if (!steam) return;
  try {
    let sz;
    while ((sz = steam.networking.isP2PPacketAvailable()) > 0) {
      const pkt = steam.networking.readP2PPacket(sz);
      if (!pkt || !pkt.data || pkt.data.length < 1) continue;
      const fromId = pkt.steamId.steamId64;
      const fromStr = String(fromId);
      const kind = pkt.data[0];

      if (kind === PKT_GAME) {
        const raw = pkt.data.subarray(1).toString("utf8");
        if (role === "host") {
          if (raw === "HELLO") {
            let g = hostGuests.get(fromStr);
            if (!g) {
              const slot = freeSlot();
              if (slot === 0) continue;
              g = { steamId: fromId, slot };
              hostGuests.set(fromStr, g);
              enqueueIn("CNT;" + hostGuests.size);
              updateLobbyPlayerMeta();
              setStatus("connected");
            }
            sendGamePkt(fromId, "W;" + g.slot);
            continue;
          }
          const g = hostGuests.get(fromStr);
          if (!g) continue;
          if (raw.startsWith("G;")) enqueueIn("G" + g.slot + ";" + raw.slice(2));
          else enqueueIn(raw);
        } else if (role === "guest" && fromId === hostSteamId) {
          if (raw.startsWith("W;")) {
            mySlot = Math.max(2, Math.min(30, parseInt(raw.slice(2), 10) || 2));
            enqueueIn("ID;" + mySlot);
            setStatus("connected");
          } else {
            enqueueIn(raw);
          }
        }
      } else if (kind === PKT_VOICE && pkt.data.length > 2) {
        const senderSlot = pkt.data[1];
        const pcm = pkt.data.subarray(2);
        if (role === "host") {
          const g = hostGuests.get(fromStr);
          if (!g) continue;
          sendToRenderer("steam-voice-in", { slot: g.slot, pcm: Uint8Array.from(pcm) });
          for (const other of hostGuests.values()) {
            if (other.slot !== g.slot) {
              sendVoiceRaw(other.steamId, g.slot, pcm);
            }
          }
        } else if (role === "guest" && fromId === hostSteamId) {
          sendToRenderer("steam-voice-in", { slot: senderSlot, pcm: Uint8Array.from(pcm) });
        }
      }
    }
  } catch (_) {}
}

function createWindow() {
  win = new BrowserWindow({
    width: 1280,
    height: 720,
    backgroundColor: "#000000",
    title: "Kill the Light",
    autoHideMenuBar: true,
    webPreferences: {
      preload: path.join(__dirname, "preload.js"),
      contextIsolation: true,
      nodeIntegration: false,
      backgroundThrottling: false,
    },
  });
  win.loadFile(path.join(__dirname, "index.html"));
  win.on("closed", () => {
    leaveSession();
    win = null;
  });
}

app.whenReady().then(() => {
  modManager = createModManager({
    userModsPath: path.join(app.getPath("userData"), "mods"),
    bundledModsPath: resolveAsset(path.join("..", "mods"), "mods"),
    showImportDialog: async () => {
      if (!win) return null;
      const result = await dialog.showOpenDialog(win, {
        title: "Import a Kill the Light mod folder",
        properties: ["openDirectory"],
      });
      return result.canceled ? null : result.filePaths[0];
    },
  });
  const allowedPerms = new Set(["media", "pointerLock", "fullscreen", "clipboard-read", "clipboard-sanitized-write"]);
  session.defaultSession.setPermissionCheckHandler((_wc, permission) => allowedPerms.has(permission));
  session.defaultSession.setPermissionRequestHandler((_wc, permission, cb) => {
    cb(allowedPerms.has(permission));
  });

  ipcMain.handle("steam-boot-info", () => {
    const name = steam ? (steam.localplayer.getName() || "PLAYER") : "PLAYER";
    return {
      steamOk: Boolean(steam),
      steamErr,
      appId,
      playerName: name,
    };
  });

  ipcMain.handle("read-riv", async () => {
    const p = resolveAsset(path.join("..", "docs", "horror.riv"), "horror.riv");
    return fs.promises.readFile(p);
  });

  ipcMain.handle("manage-mods", async (_event, request) => {
    try {
      return await modManager.handle(request);
    } catch (error) {
      return { error: String((error && error.message) || error || "Mod manager request failed") };
    }
  });

  ipcMain.on("steam-cmd", (_ev, cmdRaw) => {
    const cmd = String(cmdRaw || "");
    if (!cmd) return;
    if (cmd.startsWith("lanhost:")) {
      const parts = cmd.slice(8).split("|");
      hostLobby((parts[0] || "").trim().toUpperCase(), parts[1] || "HOST", parseInt(parts[2] || "1", 10) || 1);
    } else if (cmd.startsWith("host:")) {
      const pName = steam ? (steam.localplayer.getName() || "HOST") : "HOST";
      hostLobby(cmd.slice(5).trim().toUpperCase(), pName, 1);
    } else if (cmd.startsWith("lanjoin:")) {
      joinByCode(cmd.slice(8));
    } else if (cmd.startsWith("join:")) {
      joinByCode(cmd.slice(5));
    } else if (cmd === "lanlist") {
      listLobbies();
    } else if (cmd.startsWith("copy:")) {
      const code = cmd.slice(5).trim();
      try { clipboard.writeText(code); } catch (_) {}
      if (steam && myLobby) {
        try { steam.overlay.activateInviteDialog(myLobby.id); } catch (_) {}
      }
    } else if (cmd === "leave") {
      leaveSession();
    }
  });

  ipcMain.on("steam-net-out", (_ev, body) => {
    if (!steam || !body) return;
    if (role === "host") {
      for (const g of hostGuests.values()) sendGamePkt(g.steamId, body);
    } else if (role === "guest" && hostSteamId) {
      sendGamePkt(hostSteamId, body);
    }
  });

  ipcMain.on("steam-voice-out", (_ev, pcm) => {
    if (!steam || !pcm) return;
    if (role === "host") {
      for (const g of hostGuests.values()) sendVoiceRaw(g.steamId, 1, pcm);
    } else if (role === "guest" && hostSteamId) {
      sendVoiceRaw(hostSteamId, mySlot, pcm);
    }
  });

  createWindow();
  discovery.init(() => {
    if (role !== "host") listLobbies();
  });
  setInterval(pumpSteam, 16);

  // Support launching straight into a friend's lobby via Steam (+connect_lobby <lobbyId>)
  const idx = process.argv.indexOf("+connect_lobby");
  if (idx >= 0 && process.argv[idx + 1] && steam) {
    try {
      const lid = BigInt(process.argv[idx + 1]);
      setTimeout(() => joinByLobbyId(lid), 1200);
    } catch (_) {}
  }
});

app.on("window-all-closed", () => {
  leaveSession();
  app.quit();
});
