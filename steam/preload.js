const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("steamBridge", {
  getBootInfo: () => ipcRenderer.invoke("steam-boot-info"),
  readRiv: () => ipcRenderer.invoke("read-riv"),
  manageMods: (request) => ipcRenderer.invoke("manage-mods", request),
  sendCmd: (cmd) => ipcRenderer.send("steam-cmd", cmd),
  sendNetOut: (msg) => ipcRenderer.send("steam-net-out", msg),
  sendVoiceOut: (pcm) => ipcRenderer.send("steam-voice-out", pcm),
  onStatus: (cb) => ipcRenderer.on("steam-status", (_ev, s) => cb(s)),
  onRoom: (cb) => ipcRenderer.on("steam-room", (_ev, r) => cb(r)),
  onNetIn: (cb) => ipcRenderer.on("steam-net-in", (_ev, msg) => cb(msg)),
  onVoiceIn: (cb) => ipcRenderer.on("steam-voice-in", (_ev, pkt) => cb(pkt)),
});
