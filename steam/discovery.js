// Zero-config Steam lobby discovery helper: UDP LAN beacon (subnet broadcast + multicast)
// paired with primary TLS MQTT index so Spacewar's 50-lobby global cap never hides rooms.
const dgram = require("dgram");
const os = require("os");
const tls = require("tls");

const UDP_PORT = 41234;
const MCAST_ADDR = "239.255.77.88";
const MQTT_HOSTS = ["broker.emqx.io", "broker.hivemq.com"];
const MQTT_TOPIC_PREFIX = "ktl2/stm/";

const lanMap = new Map();  // code -> { code, lobbyId, name, players, map, ts, rxAt }
const mqttMap = new Map(); // code -> { code, lobbyId, name, players, map, ts, rxAt }

let udpSock = null;
let myHostMeta = null; // { code, lobbyId, name, players, map }
let beatTimer = null;
let onListChanged = null;

// --- Minimal MQTT 3.1.1 over TLS client (sequential primary -> fallback) ---
let mqSock = null;
let mqReady = false;
let mqConnecting = false;
let mqRx = Buffer.alloc(0);
let mqPingTimer = null;
let mqPktId = 1;
const mqPendPub = [];

function mqPushStr(arr, str) {
  const buf = Buffer.from(String(str), "utf8");
  arr.push((buf.length >> 8) & 0xff, buf.length & 0xff);
  for (let i = 0; i < buf.length; i++) arr.push(buf[i]);
}

function mqPushRemLen(arr, len) {
  let n = len;
  do {
    let b = n % 128;
    n = Math.floor(n / 128);
    if (n > 0) b |= 128;
    arr.push(b);
  } while (n > 0);
}

function mqWrite(bytes) {
  if (!mqSock || mqSock.destroyed) return false;
  try {
    mqSock.write(Buffer.from(bytes));
    return true;
  } catch (_) {
    return false;
  }
}

function mqPublish(topic, payload, retain) {
  const body = [];
  mqPushStr(body, topic);
  const pl = Buffer.from(payload || "", "utf8");
  for (let i = 0; i < pl.length; i++) body.push(pl[i]);
  const pkt = [0x30 | (retain ? 1 : 0)];
  mqPushRemLen(pkt, body.length);
  for (let i = 0; i < body.length; i++) pkt.push(body[i]);
  if (mqReady) return mqWrite(pkt);
  if (mqPendPub.length < 16) mqPendPub.push(pkt);
  ensureMqtt();
  return false;
}

function mqSubscribe(filter) {
  if (!mqReady) return;
  mqPktId = (mqPktId % 65000) + 1;
  const body = [(mqPktId >> 8) & 0xff, mqPktId & 0xff];
  mqPushStr(body, filter);
  body.push(0x00);
  const pkt = [0x82];
  mqPushRemLen(pkt, body.length);
  for (let i = 0; i < body.length; i++) pkt.push(body[i]);
  mqWrite(pkt);
}

function handleMqttPkt(hdr, payload) {
  const ptype = hdr & 0xf0;
  if (ptype === 0x20) {
    if (payload.length >= 2 && payload[1] === 0) {
      mqReady = true;
      mqSubscribe(MQTT_TOPIC_PREFIX + "+");
      while (mqPendPub.length > 0) mqWrite(mqPendPub.shift());
    }
    return;
  }
  if (ptype === 0x30) {
    if (payload.length < 2) return;
    const tLen = (payload[0] << 8) | payload[1];
    let pos = 2 + tLen;
    if (pos > payload.length) return;
    const topic = payload.slice(2, pos).toString("utf8");
    if ((hdr & 0x06) !== 0) pos += 2;
    if (pos > payload.length || !topic.startsWith(MQTT_TOPIC_PREFIX)) return;
    const code = topic.slice(MQTT_TOPIC_PREFIX.length);
    const bodyStr = payload.slice(pos).toString("utf8");
    const isRetained = (hdr & 0x01) !== 0;
    if (!bodyStr) {
      mqttMap.delete(code);
    } else {
      try {
        const it = JSON.parse(bodyStr);
        if (it && it.code && it.lobbyId) {
          const clockDiff = Math.abs(Date.now() - (it.ts || 0));
          if (!isRetained || !it.ts || clockDiff < 1800000) {
            mqttMap.set(code, { ...it, rxAt: Date.now() });
          }
        }
      } catch (_) {}
    }
    if (typeof onListChanged === "function") onListChanged();
  }
}

async function ensureMqtt() {
  if (mqReady && mqSock && !mqSock.destroyed) return true;
  if (mqConnecting) return false;
  mqConnecting = true;
  for (const host of MQTT_HOSTS) {
    const ok = await new Promise((resolve) => {
      let settled = false;
      let sock = null;
      const done = (good) => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        if (good) {
          mqSock = sock;
          if (mqPingTimer) clearInterval(mqPingTimer);
          mqPingTimer = setInterval(() => {
            if (mqSock === sock && mqReady) mqWrite([0xc0, 0x00]);
          }, 22000);
        } else {
          try { if (sock) sock.destroy(); } catch (_) {}
          if (mqSock === sock) mqSock = null;
          mqReady = false;
        }
        resolve(good);
      };
      const timer = setTimeout(() => done(false), 2600);
      try {
        sock = tls.connect({ host, port: 8883, servername: host });
      } catch (_) { done(false); return; }
      mqRx = Buffer.alloc(0);
      sock.on("secureConnect", () => {
        const vh = [0x00, 0x04, 0x4d, 0x51, 0x54, 0x54, 0x04, 0x02, 0x00, 0x3c];
        const pl = [];
        mqPushStr(pl, "ktls_" + Math.random().toString(36).slice(2, 10));
        const pkt = [0x10];
        mqPushRemLen(pkt, vh.length + pl.length);
        for (const x of vh) pkt.push(x);
        for (const x of pl) pkt.push(x);
        try { sock.write(Buffer.from(pkt)); } catch (_) { done(false); }
      });
      sock.on("data", (chunk) => {
        mqRx = Buffer.concat([mqRx, chunk]);
        let pos = 0;
        while (pos + 2 <= mqRx.length) {
          const hdr = mqRx[pos];
          let mult = 1, rem = 0, idx = pos + 1, complete = false;
          while (idx < mqRx.length) {
            const b = mqRx[idx++];
            rem += (b & 0x7f) * mult;
            mult *= 128;
            if ((b & 0x80) === 0) { complete = true; break; }
            if (mult > 2097152) break;
          }
          if (!complete || idx + rem > mqRx.length) break;
          if (!settled) {
            mqSock = sock;
            handleMqttPkt(hdr, mqRx.slice(idx, idx + rem));
            if (mqReady) {
              mqRx = mqRx.slice(idx + rem);
              done(true);
              return;
            }
          } else if (mqSock === sock) {
            handleMqttPkt(hdr, mqRx.slice(idx, idx + rem));
          }
          pos = idx + rem;
        }
        mqRx = pos < mqRx.length ? mqRx.slice(pos) : Buffer.alloc(0);
      });
      const onEnd = () => {
        if (!settled) { done(false); return; }
        if (mqSock === sock) {
          mqSock = null;
          mqReady = false;
          if (mqPingTimer) { clearInterval(mqPingTimer); mqPingTimer = null; }
        }
      };
      sock.on("error", onEnd);
      sock.on("close", onEnd);
    });
    if (ok) { mqConnecting = false; return true; }
  }
  mqConnecting = false;
  return false;
}

// --- Local UDP Broadcast + Multicast LAN Discovery ---
function subnetBroadcasts() {
  const out = new Set(["255.255.255.255", MCAST_ADDR]);
  const ifaces = os.networkInterfaces();
  for (const list of Object.values(ifaces)) {
    if (!Array.isArray(list)) continue;
    for (const ni of list) {
      if (!ni || ni.family !== "IPv4" || ni.internal || !ni.address || !ni.netmask) continue;
      const a = ni.address.split(".").map((n) => parseInt(n, 10));
      const m = ni.netmask.split(".").map((n) => parseInt(n, 10));
      if (a.length === 4 && m.length === 4) {
        const bcast = a.map((x, i) => ((x & m[i]) | (~m[i] & 0xff))).join(".");
        out.add(bcast);
      }
    }
  }
  return Array.from(out);
}

function sendUdpPacket(obj) {
  if (!udpSock) return;
  const buf = Buffer.from(JSON.stringify(obj), "utf8");
  for (const addr of subnetBroadcasts()) {
    try { udpSock.send(buf, 0, buf.length, UDP_PORT, addr); } catch (_) {}
  }
}

function ensureUdp() {
  if (udpSock) return;
  try {
    const s = dgram.createSocket({ type: "udp4", reuseAddr: true });
    s.on("error", () => {});
    s.on("message", (msg) => {
      try {
        const data = JSON.parse(msg.toString("utf8"));
        if (!data || !data.code) return;
        const code = String(data.code).toUpperCase();
        if (data.clear) {
          lanMap.delete(code);
        } else if (data.lobbyId) {
          lanMap.set(code, {
            code,
            lobbyId: String(data.lobbyId),
            name: String(data.name || "HOST"),
            players: Number(data.players) || 1,
            map: Number(data.map) || 1,
            ts: Number(data.ts) || Date.now(),
            rxAt: Date.now(),
          });
        }
        if (typeof onListChanged === "function") onListChanged();
      } catch (_) {}
    });
    s.bind(UDP_PORT, () => {
      try { s.setBroadcast(true); } catch (_) {}
      try { s.addMembership(MCAST_ADDR); } catch (_) {}
      try { s.setMulticastTTL(4); } catch (_) {}
      try { s.setMulticastLoopback(true); } catch (_) {}
    });
    udpSock = s;
  } catch (_) {}
}

function init(cb) {
  onListChanged = cb || null;
  ensureUdp();
  ensureMqtt();
}

function announceHost(meta, retainMqtt = true) {
  if (!meta || !meta.code || !meta.lobbyId) return;
  ensureUdp();
  const payload = {
    v: 1,
    code: String(meta.code).toUpperCase(),
    lobbyId: String(meta.lobbyId),
    name: String(meta.name || "HOST").slice(0, 12),
    players: Number(meta.players) || 1,
    map: Number(meta.map) || 1,
    ts: Date.now(),
  };
  const isNew = !myHostMeta || myHostMeta.code !== payload.code;
  myHostMeta = payload;
  sendUdpPacket(payload);
  mqPublish(MQTT_TOPIC_PREFIX + payload.code, JSON.stringify(payload), isNew || !!retainMqtt);
  if (!beatTimer) {
    beatTimer = setInterval(() => {
      if (!myHostMeta) return;
      myHostMeta.ts = Date.now();
      sendUdpPacket(myHostMeta);
      mqPublish(MQTT_TOPIC_PREFIX + myHostMeta.code, JSON.stringify(myHostMeta), false);
    }, 1400);
  }
}

function updateHostCount(players) {
  if (!myHostMeta) return;
  myHostMeta.players = Number(players) || 1;
  announceHost(myHostMeta, false);
}

function clearHost() {
  if (beatTimer) { clearInterval(beatTimer); beatTimer = null; }
  if (!myHostMeta) return;
  const code = myHostMeta.code;
  myHostMeta = null;
  sendUdpPacket({ code, clear: true });
  mqPublish(MQTT_TOPIC_PREFIX + code, "", true);
}

function pruneAndMerge(steamRows) {
  const now = Date.now();
  const byCode = new Map();
  // 1. Local UDP LAN hosts first
  for (const [k, v] of lanMap.entries()) {
    if (now - v.rxAt > 10000) { lanMap.delete(k); continue; }
    byCode.set(k, { ...v, isLan: true });
  }
  // 2. Steam native getLobbies results
  for (const s of steamRows || []) {
    const k = String(s.code || "").toUpperCase();
    if (!k || byCode.has(k)) continue;
    byCode.set(k, { ...s, code: k, isLan: false });
  }
  // 3. MQTT index entries (rescues lobbies pushed off Spacewar's 50-lobby global cap)
  for (const [k, v] of mqttMap.entries()) {
    if (now - v.rxAt > 35000) { mqttMap.delete(k); continue; }
    if (!byCode.has(k)) byCode.set(k, { ...v, isLan: false });
  }
  return Array.from(byCode.values()).slice(0, 24);
}

function findLobbyId(code) {
  const c = String(code || "").toUpperCase().trim();
  const now = Date.now();
  const lan = lanMap.get(c);
  if (lan && now - lan.rxAt <= 12000 && lan.lobbyId) return lan.lobbyId;
  const mq = mqttMap.get(c);
  if (mq && now - mq.rxAt <= 45000 && mq.lobbyId) return mq.lobbyId;
  return "";
}

function refresh() {
  ensureUdp();
  ensureMqtt();
  if (mqReady) mqSubscribe(MQTT_TOPIC_PREFIX + "+");
}

module.exports = {
  init,
  announceHost,
  updateHostCount,
  clearHost,
  pruneAndMerge,
  findLobbyId,
  refresh,
};
