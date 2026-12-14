-- 3D Proximity Voice Chat Telemetry & Monster Microphone Investigation

local VoiceMod: any = {}
local OPS: any = {}
local COOP: any = {}

VoiceMod.KEY_M = 77
VoiceMod.KEY_V = 86

VoiceMod.MODE_OPEN = 0
VoiceMod.MODE_PTT = 1
VoiceMod.MODE_MUTED = 2

VoiceMod.voiceVol = 1.0
VoiceMod.micThresh = 0.24
VoiceMod.micMode = VoiceMod.MODE_OPEN
VoiceMod.prevActiveMode = VoiceMod.MODE_OPEN

local vmVoicePos: any = nil
local vmMicNoise: any = nil
local vmVoiceStatus: any = nil
local voiceCoolT = 0
local txAcc = 0
local curMicNoise = 0
local curVoiceStatus = "off"

function VoiceMod.bind(ops: any, coop: any)
    OPS = ops
    COOP = coop
end

function VoiceMod.bindVM(vm: any)
    if vm == nil then return end
    vmVoicePos = vm:getString("voicePos")
    vmMicNoise = vm:getNumber("micNoise")
    vmVoiceStatus = vm:getString("voiceStatus")
end

function VoiceMod.cycleMode(): number
    VoiceMod.micMode = (VoiceMod.micMode + 1) % 3
    if VoiceMod.micMode ~= VoiceMod.MODE_MUTED then
        VoiceMod.prevActiveMode = VoiceMod.micMode
    end
    return VoiceMod.micMode
end

function VoiceMod.modeLabel(): string
    if VoiceMod.micMode == VoiceMod.MODE_PTT then
        return "MIC MODE: PUSH-TO-TALK [V]"
    elseif VoiceMod.micMode == VoiceMod.MODE_MUTED then
        return "MIC MODE: MUTED [M]"
    end
    return "MIC MODE: OPEN MIC"
end

function VoiceMod.handlePlayKey(self: any, key: number): boolean
    if key == VoiceMod.KEY_M then
        if VoiceMod.micMode == VoiceMod.MODE_MUTED then
            VoiceMod.micMode = VoiceMod.prevActiveMode
        else
            VoiceMod.prevActiveMode = VoiceMod.micMode
            VoiceMod.micMode = VoiceMod.MODE_MUTED
        end
        self.netWarnText = VoiceMod.modeLabel()
        self.netWarnT = 1.4
        return true
    end
    return false
end

local function b2i(b: boolean?): number
    return if b then 1 else 0
end

function VoiceMod.micLevel(): number
    return curMicNoise
end

function VoiceMod.status(): string
    return curVoiceStatus
end

function VoiceMod.hudInfo(self: any): (string, number, number)
    local st = curVoiceStatus
    local lvl = curMicNoise
    local pttHeld = self.keys ~= nil and self.keys[VoiceMod.KEY_V] == true
    if VoiceMod.micMode == VoiceMod.MODE_MUTED then
        return "MIC: MUTED [M]", 0, 0
    elseif st == "denied" then
        return "MIC: BLOCKED", 0, -1
    elseif VoiceMod.micMode == VoiceMod.MODE_PTT and not pttHeld then
        return "MIC: HOLD [V]", 0, 0
    elseif st == "off" and not self.coopMode then
        return "", 0, 0
    elseif lvl >= (VoiceMod.micThresh or 0.24) then
        return "MIC: HEARD BY THREATS!", lvl, 2
    elseif VoiceMod.micMode == VoiceMod.MODE_PTT then
        return "MIC: PTT LIVE", lvl, 1
    end
    return "MIC: LIVE [M MUTE]", lvl, 1
end

function VoiceMod.step(self: any, dt: number)
    if vmMicNoise ~= nil then
        curMicNoise = math.clamp(tonumber(vmMicNoise.value) or 0, 0, 1)
    else
        curMicNoise = 0
    end
    if vmVoiceStatus ~= nil then
        curVoiceStatus = tostring(vmVoiceStatus.value or "off")
    end

    if voiceCoolT > 0 then
        voiceCoolT = math.max(0, voiceCoolT - dt)
    end

    local pttHeld = self.keys ~= nil and self.keys[VoiceMod.KEY_V] == true
    local gateOpen = VoiceMod.micMode == VoiceMod.MODE_OPEN
        or (VoiceMod.micMode == VoiceMod.MODE_PTT and pttHeld)

    if self.phase == OPS.PHASE.play and not self.downed and gateOpen then
        local thresh = math.clamp(VoiceMod.micThresh or 0.24, 0.08, 0.85)
        if curMicNoise > thresh then
            local excess = math.clamp((curMicNoise - thresh) / math.max(0.12, 1.0 - thresh), 0, 1)
            local boost = 0.28 + excess * 0.72
            self.noiseLevel = math.max(self.noiseLevel or 0, boost)
            self.noisePulseT = math.max(self.noisePulseT or 0, 0.35)
            self.noisePulseAmt = math.max(self.noisePulseAmt or 0, 0.30 + excess * 0.55)
            if voiceCoolT <= 0 then
                voiceCoolT = 0.55
                if self.netRole ~= "guest" then
                    local radius = (11.0 + excess * 22.0) * (if self.hidden then 0.48 else 1.0)
                    OPS.loudSound(self, self.pos.x, self.pos.z, radius, self.pos.y)
                end
            end
        end
    end

    txAcc += dt
    if vmVoicePos ~= nil and txAcc >= 0.045 then
        txAcc = 0
        local myIdFn: ((any) -> number)? = COOP.myId
        local myId: number = if myIdFn ~= nil then myIdFn(self) else 1
        local pParts: { string } = {}
        local remFn: ((any) -> { any })? = COOP.remotePlayers
        if self.coopMode and remFn ~= nil then
            for _, rp in remFn(self) do
                local pos = rp.smoothPos or rp.pos
                pParts[#pParts + 1] = string.format("%d,%.2f,%.2f,%.2f,%d",
                    tonumber(rp.id) or 0, tonumber(pos.x) or 0, tonumber(pos.y) or 0, tonumber(pos.z) or 0, b2i(rp.hidden))
            end
        end
        vmVoicePos.value = string.format("%d|%d|%.2f,%.2f,%.2f,%.3f,%d|%.2f|%.2f|%d|%d|%.2f|%s",
            math.floor(tonumber(self.phase) or 0), myId,
            tonumber(self.pos.x) or 0, tonumber(self.pos.y) or 0, tonumber(self.pos.z) or 0, tonumber(self.yaw) or 0, b2i(self.hidden),
            tonumber(VoiceMod.voiceVol) or 1, tonumber(VoiceMod.micThresh) or 0.24, math.floor(VoiceMod.micMode or 0), b2i(pttHeld),
            tonumber(self.masterVol) or 1.0, table.concat(pParts, "~"))
    end
end

return VoiceMod
