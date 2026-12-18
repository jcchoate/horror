-- Level 4: Clean Clinical Human-Research Hospital Wing, Live CCTV Feeds,
-- 1-Fuse Bio-Containment Gates, 4 Enemy Archetypes, Randomizer & Cure Endgame.

local HospMod: any = {}
local OPS: any = {}
local COOP: any = {}
local Anim: any = require("anim_mod")

local CELL = 3.0
local WALLH = 3.0
local FLOOR_H = 3.6
local _CCTV_W, _CCTV_H = 256, 144

HospMod.KIND = {
	wraith = 0,     -- Fast ceiling/wall Wraith + broken-window ambush
	crawler = 1,    -- Paralyzed back-legs Drag-Crawler (slow corridor denial + snitch)
	limper = 2,     -- Infected Staff / Blind Limper (noise-only, opens SECURITY & doors)
	stalker = 3,    -- Pitch-black Shadow Stalker (freezes in light, surges in darkness)
}

local function v3(x: number, y: number, z: number): { x: number, y: number, z: number }
	return { x = x, y = y, z = z }
end

local function clampN(x: number, lo: number, hi: number): number
	if x < lo then return lo elseif x > hi then return hi else return x end
end

local function dist2(ax: number, az: number, bx: number, bz: number): number
	local dx, dz = bx - ax, bz - az
	return math.sqrt(dx * dx + dz * dz)
end

-- Seeded deterministic float 0..1 from runSeed + integer salt
local function hrand(seed: number, salt: number): number
	local x = math.sin((seed or 1) * 12.9898 + salt * 78.233) * 43758.5453
	return x - math.floor(x)
end

local function hpick(seed: number, salt: number, n: number): number
	return math.clamp(math.floor(hrand(seed, salt) * n) + 1, 1, n)
end

function HospMod.bind(ops: any, coop: any)
	OPS = ops
	COOP = coop
end

HospMod.propMeshes = {}

function HospMod.loadPropMesh(name: string, blobData: buffer)
	if blobData == nil then return end
	local vCount = buffer.readu32(blobData, 0)
	local tCount = buffer.readu32(blobData, 4)
	local vBase = 8
	local iBase = vBase + vCount * 32
	local eBase = iBase + tCount * 6
	local verts: { number } = table.create(tCount * 24, 0)
	local mf: { number } = table.create(tCount * 2, 0)
	for t = 0, tCount - 1 do
		local em = buffer.readu8(blobData, eBase + t)
		mf[t * 2 + 1] = 18.0
		mf[t * 2 + 2] = if em > 0 then 1.0 else 0.0
		for k = 0, 2 do
			local vi = buffer.readu16(blobData, iBase + (t * 3 + k) * 2)
			local vo = vBase + vi * 32
			local o = t * 24 + k * 8
			verts[o + 1] = buffer.readf32(blobData, vo + 0)
			verts[o + 2] = buffer.readf32(blobData, vo + 4)
			verts[o + 3] = buffer.readf32(blobData, vo + 8)
			verts[o + 4] = buffer.readf32(blobData, vo + 12)
			verts[o + 5] = buffer.readf32(blobData, vo + 16)
			verts[o + 6] = buffer.readf32(blobData, vo + 20)
			verts[o + 7] = buffer.readf32(blobData, vo + 24)
			verts[o + 8] = buffer.readf32(blobData, vo + 28)
		end
	end
	HospMod.propMeshes[name] = { v = verts, mf = mf, count = tCount }
end

function HospMod.isHospZ(self: any, z: number): boolean
	if self == nil or self.cfg == nil or self.cfg.hospZ0 == nil then
		return false
	end
	return z >= self.cfg.hospZ0 - 0.5
end

function HospMod.initRunState(self: any)
	local seed = self.runSeed or 1
	local variant = hpick(seed, 101, 3)
	local brokenBay = hpick(seed, 102, 3) -- 1..3 among Containment Bays 401..403
	local morgueWake = hpick(seed, 103, 4) -- 1..4 disturbed white-sheet bed in Morgue
	local codeD1 = math.floor(hrand(seed, 104) * 9) + 1
	local codeD2 = math.floor(hrand(seed, 105) * 9) + 1
	local codeD3 = math.floor(hrand(seed, 106) * 9) + 1
	local startFuse = hpick(seed, 107, 4)
	local hospNeedCards = if (self.cfg and self.cfg.coop) then 3 else 2

	self.hosp = {
		variant = variant,
		brokenBay = brokenBay,
		morgueWake = morgueWake,
		brokenTriggered = false,
		startFuse = startFuse,
		activeFuse = startFuse, -- 1..4 which Bio-Containment Gate holds the 1 intact fuse (or 0 while player holds it)
		secDoorOpen = false,
		vaultOpen = false,
		vaultNeedCards = hospNeedCards,
		vaultCards = 0,
		vaultCode = string.format("%d%d%d", codeD1, codeD2, codeD3),
		vaultCodeVerified = false,
		cureSpawned = false,
		curePickedAny = false,
		cureShotT = 0,
		cureReloadT = 0,
		cureReloadDur = 2.1,
		cureBeamT = 0,
		cureBeamFrom = v3(0, 0, 0),
		cureBeamTo = v3(0, 0, 0),
		curedDoctorSaved = false,
		facilityCleared = false,
		frontDoorOpen = false,
		hospCards = {},
		hospNotes = {},
		hospDoors = {},       -- closeable patient/utility/OR/morgue doors
		hospGates = {},       -- 4 bio-containment gates controlled by activeFuse
		secDoorBox = -1,
		secDoorPos = v3(0, 0, 0),
		secDoorBashT = 0,
		vaultDoorBox = -1,
		vaultDoorPos = v3(0, 0, 0),
		vaultPanelPos = v3(0, 0, 0),
		fuseBoxes = {},       -- 4 physical fuse boxes in SECURITY room
		fuseCoreBox = -1,
		cureRackPos = v3(0, 0, 0),
		curePickups = {},
		lights = {},          -- 8 staggered ceiling lights (5-7 flickers -> 7-10s blackout)
		glassPatches = {},    -- shattered glass tiles (crunch unless Hold Space slow-walk)
		cctvCams = {},        -- 4 ceiling camera mounts { pos, yaw, pitch, label }
		cctvMonitors = {},    -- 4 physical 3D screen quads in SECURITY room
		staticBodies = {},    -- { kind, pos, yaw, pitch, roll, skinIdx, poseMode }
		propMeshes = {},      -- 3D medical equipment instances { kind, x, y, z, ca, sa, scale }
		glassShards = {},     -- jagged broken window shard boxes for visual framing
		frontDoorPos = v3(0, 0, 0),
		frontDoorBox = -1,
		frontSignBox = -1,
		secretCurableIdx = 0,
	}
end

local function hospDoorStateOpen(self: any, b: any): boolean
	local h = self.hosp
	if h == nil then return false end
	if b.tag == "hospSecDoor" then return h.secDoorOpen end
	if b.tag == "hospVaultDoor" then return h.vaultOpen end
	if b.tag == "hospFrontExit" then return h.frontDoorOpen end
	if string.sub(b.tag, 1, 8) == "hospGate" then
		local gi = tonumber(string.sub(b.tag, 9))
		-- Failsafe: gate is ONLY closed when that specific gate holds the 1 working fuse!
		return gi ~= h.activeFuse
	end
	if string.sub(b.tag, 1, 9) == "hospDoor_" then
		local di = tonumber(string.sub(b.tag, 10))
		local dr = if di ~= nil then h.hospDoors[di] else nil
		return dr ~= nil and dr.open
	end
	return false
end
HospMod.doorOpen = hospDoorStateOpen

local function addWall(self: any, x: number, z: number, sx: number, sz: number, flagOpt: number?, collideOpt: boolean?, tagOpt: string?)
	local fy = FLOOR_H
	local flag = flagOpt or 1
	local col = if collideOpt == nil then true else collideOpt
	return OPS.addBox(self, x, fy + WALLH * 0.5, z, sx, WALLH + 0.10, sz, 1.0, flag, col, tagOpt or "", 4)
end

-- Sleek modern floor-to-ceiling observation window: 0.10m aluminum curb + 2.68m clear glass + slim mullions + 0.22m lintel
local function addWindowWall(self: any, cx: number, cz: number, span: number, horiz: boolean, broken: boolean, statusGreen: boolean)
	local fy = FLOOR_H
	local thick = 0.22
	local sillH = if broken then 0.06 else 0.10
	local topH = 0.22
	local midH = WALLH - sillH - topH
	local midY = fy + sillH + midH * 0.5
	local h = self.hosp
	if horiz then
		-- Broken windows leave bottom sill non-colliding so ambush Wraith can burst straight through
		OPS.addBox(self, cx, fy + sillH * 0.5, cz, span, sillH, thick, 1.0, 3, not broken, "", 4)
		OPS.addBox(self, cx, fy + WALLH - topH * 0.5, cz, span, topH, thick, 1.0, 1, not broken, "", 4)
		if broken then
			-- Perimeter shattered glass shards (sides, bottom & top frame) with wide clear opening in center
			OPS.addBox(self, cx - span * 0.46, midY, cz, span * 0.08, midH, 0.04, 15.0, 12, false, "", 4)
			OPS.addBox(self, cx + span * 0.46, midY, cz, span * 0.08, midH, 0.04, 15.0, 12, false, "", 4)
			for k = -2, 2 do
				local sx = cx + k * (span * 0.19)
				OPS.addBox(self, sx, fy + sillH + 0.14 + (math.abs(k) % 2) * 0.09, cz, 0.18, 0.28, 0.04, 15.0, 12, false, "", 4)
				OPS.addBox(self, sx + 0.08, fy + WALLH - topH - 0.18, cz, 0.16, 0.34, 0.04, 15.0, 12, false, "", 4)
			end
		else
			OPS.addBox(self, cx, midY, cz, span, midH, 0.02, 1.0, 3, true, "hospPaneInvis", 4)
			for _, mOff in { -span * 0.48, -span * 0.16, span * 0.16, span * 0.48 } do
				OPS.addBox(self, cx + mOff, midY, cz, 0.05, midH, 0.16, 1.0, 3, false, "", 4)
			end
			OPS.addBox(self, cx, fy + sillH + 0.03, cz, span, 0.06, 0.18, 1.0, 3, false, "", 4)
			OPS.addBox(self, cx, fy + WALLH - topH - 0.03, cz, span, 0.06, 0.18, 1.0, 3, false, "", 4)
		end
		OPS.addBox(self, cx + span * 0.38, fy + 2.66, cz - 0.14, 0.07, 0.07, 0.07, 8.0, if statusGreen then 1 else 0, false, "", 4)
	else
		OPS.addBox(self, cx, fy + sillH * 0.5, cz, thick, sillH, span, 1.0, 3, not broken, "", 4)
		OPS.addBox(self, cx, fy + WALLH - topH * 0.5, cz, thick, topH, span, 1.0, 1, not broken, "", 4)
		if broken then
			OPS.addBox(self, cx, midY, cz - span * 0.46, 0.04, midH, span * 0.08, 15.0, 12, false, "", 4)
			OPS.addBox(self, cx, midY, cz + span * 0.46, 0.04, midH, span * 0.08, 15.0, 12, false, "", 4)
			for k = -2, 2 do
				local sz = cz + k * (span * 0.19)
				OPS.addBox(self, cx, fy + sillH + 0.14 + (math.abs(k) % 2) * 0.09, sz, 0.04, 0.28, 0.18, 15.0, 12, false, "", 4)
				OPS.addBox(self, cx, fy + WALLH - topH - 0.18, sz + 0.08, 0.04, 0.34, 0.16, 15.0, 12, false, "", 4)
			end
		else
			OPS.addBox(self, cx, midY, cz, 0.02, midH, span, 1.0, 3, true, "hospGlassCol", 4)
			for _, mOff in { -span * 0.48, -span * 0.16, span * 0.16, span * 0.48 } do
				OPS.addBox(self, cx, midY, cz + mOff, 0.16, midH, 0.05, 1.0, 3, false, "", 4)
			end
			OPS.addBox(self, cx, fy + sillH + 0.03, cz, 0.18, 0.06, span, 1.0, 3, false, "", 4)
			OPS.addBox(self, cx, fy + WALLH - topH - 0.03, cz, 0.18, 0.06, span, 1.0, 3, false, "", 4)
		end
		OPS.addBox(self, cx - 0.14, fy + 2.66, cz + span * 0.38, 0.07, 0.07, 0.07, 8.0, if statusGreen then 1 else 0, false, "", 4)
	end
	local _ = h
end

local function addHospDoor(self: any, cx: number, cz: number, horiz: boolean, startOpen: boolean, locked: boolean, kind: string)
	local fy = FLOOR_H
	local h = self.hosp
	local dw = 1.65
	local thick = 0.14
	local idx = #h.hospDoors + 1
	local tag = "hospDoor_" .. tostring(idx)
	local bIdx: number
	if startOpen then
		if horiz then
			bIdx = OPS.addBox(self, cx - 0.80, fy + 1.25, cz + 0.72, thick, 2.5, 1.48, 5.0, 2, false, tag, 4)
		else
			bIdx = OPS.addBox(self, cx + 0.72, fy + 1.25, cz - 0.80, 1.48, 2.5, thick, 5.0, 2, false, tag, 4)
		end
	else
		if horiz then
			bIdx = OPS.addBox(self, cx, fy + 1.25, cz, dw, 2.5, thick, 5.0, 2, true, tag, 4)
		else
			bIdx = OPS.addBox(self, cx, fy + 1.25, cz, thick, 2.5, dw, 5.0, 2, true, tag, 4)
		end
	end
	-- Overhead door transom & steel frame jambs (collide = false so players & monsters walk cleanly through open doorways)
	if horiz then
		OPS.addBox(self, cx, fy + 2.76, cz, dw + 0.24, 0.52, 0.24, 1.0, 1, false, "", 4)
		OPS.addBox(self, cx - dw * 0.52, fy + 1.25, cz, 0.12, 2.5, 0.26, 1.0, 3, false, "", 4)
		OPS.addBox(self, cx + dw * 0.52, fy + 1.25, cz, 0.12, 2.5, 0.26, 1.0, 3, false, "", 4)
	else
		OPS.addBox(self, cx, fy + 2.76, cz, 0.24, 0.52, dw + 0.24, 1.0, 1, false, "", 4)
		OPS.addBox(self, cx, fy + 1.25, cz - dw * 0.52, 0.26, 2.5, 0.12, 1.0, 3, false, "", 4)
		OPS.addBox(self, cx, fy + 1.25, cz + dw * 0.52, 0.26, 2.5, 0.12, 1.0, 3, false, "", 4)
	end
	h.hospDoors[idx] = {
		pos = v3(cx, fy, cz),
		horiz = horiz,
		open = startOpen,
		locked = locked,
		kind = kind,
		boxIdx = bIdx,
		bashT = 0,
	}
end

local function toggleHospDoor(self: any, dr: any, open: boolean, quiet: boolean?)
	dr.open = open
	dr.bashT = 0
	local bx = self.boxes[dr.boxIdx]
	if bx ~= nil then
		bx.collide = not open
		if open then
			if dr.horiz then
				bx.x = dr.pos.x - 0.80
				bx.z = dr.pos.z + 0.72
				bx.sx = 0.14
				bx.sz = 1.48
			else
				bx.x = dr.pos.x + 0.72
				bx.z = dr.pos.z - 0.80
				bx.sx = 1.48
				bx.sz = 0.14
			end
		else
			bx.x, bx.z = dr.pos.x, dr.pos.z
			bx.sx = if dr.horiz then 1.65 else 0.14
			bx.sz = if dr.horiz then 0.14 else 1.65
		end
	end
	if not quiet then
		OPS.sfxAt(self, "breakerClunk", dr.pos.x, dr.pos.z, 14, 0.40, dr.pos.y)
	end
end

local function toggleSecDoor(self: any, open: boolean, quiet: boolean?)
	local h = self.hosp
	if h == nil then return end
	h.secDoorOpen = open
	h.secDoorBashT = 0
	local bx = self.boxes[h.secDoorBox]
	if bx ~= nil then
		bx.collide = not open
		if open then
			bx.x = h.secDoorPos.x - 0.80
			bx.z = h.secDoorPos.z + 0.72
			bx.sx = 0.14
			bx.sz = 1.48
		else
			bx.x, bx.z = h.secDoorPos.x, h.secDoorPos.z
			bx.sx = 1.65
			bx.sz = 0.14
		end
	end
	if not quiet then
		OPS.sfxAt(self, "breakerClunk", h.secDoorPos.x, h.secDoorPos.z, 16, 0.45, FLOOR_H)
	end
end

local function addMedProp(self: any, kind: string, cx: number, cz: number, yaw: number, scale: number, colSx: number?, colSz: number?)
	local h = self.hosp
	if h == nil then return end
	h.propMeshes[#h.propMeshes + 1] = {
		kind = kind,
		x = cx, y = FLOOR_H, z = cz,
		ca = math.cos(yaw), sa = math.sin(yaw),
		scale = scale,
	}
	if (colSx or 0) > 0 and (colSz or 0) > 0 then
		OPS.addBox(self, cx, FLOOR_H + 0.65, cz, colSx :: number, 1.30, colSz :: number, 7.0, 0, true, "hospPaneInvis", 4)
	end
end

-- Hospital Medical Props (3D Stretchers w/ hide space or white-draped sheets, Operating Stretcher, Vitals/Towers, IV Drip Stands)
local function addHospitalBed(self: any, cx: number, cz: number, horiz: boolean, drapedSheet: boolean, allowHide: boolean)
	local fy = FLOOR_H
	local len, wid = 2.06, 0.90
	local sx = if horiz then len else wid
	local sz = if horiz then wid else len
	local yaw = if horiz then 0 else math.pi * 0.5
	addMedProp(self, "med_stretcher", cx, cz, yaw, 1.12, 0, 0)
	if allowHide == false then
		OPS.addBox(self, cx, fy + 0.44, cz, sx, 0.88, sz, 4.0, 3, true, "hospPaneInvis", 4)
	else
		for _, ox in { -sx * 0.42, sx * 0.42 } do
			for _, oz in { -sz * 0.38, sz * 0.38 } do
				OPS.addBox(self, cx + ox, fy + 0.24, cz + oz, 0.08, 0.48, 0.08, 7.0, 0, true, "hospPaneInvis", 4)
			end
		end
	end
	if drapedSheet then
		-- Draped white body sheet resting atop the stretcher mattress
		OPS.addBox(self, cx, fy + 0.84, cz, sx * 0.72, 0.16, sz * 0.52, 4.0, 2, false, "", 4)
		OPS.addBox(self, cx - (if horiz then 0.58 else 0), fy + 0.88, cz - (if horiz then 0 else 0.58), 0.32, 0.18, 0.32, 4.0, 2, false, "", 4)
	end
	if allowHide then
		-- Register as crouch/hide-under hospital stretcher!
		local exitX = if horiz then cx else cx + 1.25
		local exitZ = if horiz then cz + 1.25 else cz
		self.closets[#self.closets + 1] = {
			pos = v3(cx, fy, cz),
			faceYaw = 0,
			prompt = v3(exitX, fy + 0.55, exitZ),
			kind = "bench",
			sx = sx, sz = sz,
			exitPos = v3(exitX, fy, exitZ),
			floor = 4,
			occupiedBy = 0,
		}
	end
end

local function addMedicalCart(self: any, cx: number, cz: number, bloody: boolean, kindOpt: string?, yawOpt: number?)
	local fy = FLOOR_H
	if kindOpt == "tray" then
		-- Compact flat surgical tray table (keeps keycards & patient file notes clean and legible!)
		OPS.addBox(self, cx, fy + 0.46, cz, 0.86, 0.88, 0.52, 4.0, 3, true, "", 4)
		OPS.addBox(self, cx, fy + 0.92, cz, 0.90, 0.05, 0.56, 7.0, 0, false, "", 4)
		OPS.addBox(self, cx - 0.16, fy + 1.00, cz, 0.32, 0.12, 0.30, 4.0, if bloody then 2 else 3, false, "", 4)
		addMedProp(self, "med_drip", cx + 0.62, cz - 0.16, 0.0, 0.95, 0.36, 0.36)
		return
	end
	local k = kindOpt or (if bloody then "med_tower" else "med_vitals1")
	local yw = yawOpt or (if bloody then 0.3 else -0.4)
	if k == "med_tower" then
		addMedProp(self, "med_tower", cx, cz, yw, 0.82, 1.15, 0.88)
	elseif k == "med_vitals2" then
		addMedProp(self, "med_vitals2", cx, cz, yw, 1.20, 1.48, 2.28)
	elseif k == "med_drip" then
		addMedProp(self, "med_drip", cx, cz, yw, 0.95, 0.42, 0.42)
	else
		addMedProp(self, "med_vitals1", cx, cz, yw, 0.84, 0.80, 0.80)
	end
end

local function addHospLocker(self: any, cx: number, cz: number, facing: number)
	-- Clinical pale steel cabinet locker (0=+X,1=-X,2=+Z,3=-Z)
	OPS.addLocker(self, cx, cz, facing, FLOOR_H, 4)
end

local function addCctvMount(self: any, camIdx: number, x: number, z: number, yaw: number, pitch: number, label: string)
	local fy = FLOOR_H
	local cy = fy + WALLH - 0.22
	-- Mount bracket + camera body + blinking red LED
	OPS.addBox(self, x, cy + 0.10, z, 0.10, 0.20, 0.10, 7.0, 0, false, "", 4)
	local fx, fz = math.sin(yaw), math.cos(yaw)
	OPS.addBox(self, x + fx * 0.14, cy, z + fz * 0.14, 0.18, 0.14, 0.28, 4.0, 3, false, "", 4)
	OPS.addBox(self, x + fx * 0.26, cy - 0.02, z + fz * 0.26, 0.06, 0.06, 0.06, 8.0, 0, false, "", 4)
	self.hosp.cctvCams[camIdx] = {
		pos = v3(x + fx * 0.22, cy - 0.06, z + fz * 0.22),
		yaw = yaw, pitch = pitch, label = label,
	}
end

local function addFuseBoxRow(self: any, startX: number, wallZ: number)
	local fy = FLOOR_H
	local h = self.hosp
	local labels = { "GATE 1: NORTH", "GATE 2: WEST OR", "GATE 3: EAST BAY", "GATE 4: SOUTH" }
	for i = 1, 4 do
		local bx = startX - (i - 1) * 0.90
		local by = fy + 1.98
		-- Status LED bezel above each Gate Fuse Box (the detailed 3D steel housing + conduit + brass clips render via meshes["fuseBox"])
		local ledIdx = OPS.addBox(self, bx, by + 0.34, wallZ + 0.04, 0.08, 0.08, 0.04, 8.0 + ((i - 1) % 4), if h.activeFuse == i then 1 else 0, false, "hospFuseLed" .. tostring(i), 4)
		h.fuseBoxes[i] = {
			id = i, label = labels[i],
			pos = v3(bx, by, wallZ),
			ledBox = ledIdx,
		}
	end
	-- Register Cure Dart Gun placeholder (id=9) and removable Control Fuse (id=10) so self.items[1..10] stays dense
	OPS.addItem(self, 9, "CURE DART GUN", v3(0, -25, 0), 0.10, 0.10, 0.10, 4)
	if self.items[9] ~= nil then self.items[9].heldBy = -1 end
	OPS.addItem(self, 10, "CONTROL FUSE", v3(0, -25, 0), 0.14, 0.22, 0.10, 4)
	if self.items[10] ~= nil then self.items[10].heldBy = -1 end
	-- 3 broken/charred dead fuse shards scattered by the slumped security guard + crimson smear
	OPS.addBox(self, startX + 1.00, fy + 0.05, wallZ + 0.85, 0.14, 0.06, 0.08, 7.0, 0, false, "", 4)
	OPS.addBox(self, startX + 1.50, fy + 0.05, wallZ + 1.15, 0.12, 0.06, 0.09, 15.0, 12, false, "", 4)
	OPS.addBox(self, startX + 1.85, fy + 0.05, wallZ + 0.72, 0.15, 0.06, 0.07, 7.0, 0, false, "", 4)
	OPS.addBox(self, startX + 1.35, fy + 0.04, wallZ + 0.95, 1.85, 0.02, 1.55, 0.0, 4, false, "", 4)
end

-- Helper: Wall segment along X or Z with exact clean openings `{ posA, posB }`
local function buildPartitionX(self: any, z: number, xMin: number, xMax: number, openings: { { any } }, flagOpt: number?)
	-- openings items: { centerPos, width, kind ("door"|"window"|"arch"), args... }
	table.sort(openings, function(a: { any }, b: { any }) return (a[1] :: number) < (b[1] :: number) end)
	local cur = xMin
	for _, op in openings do
		local oc: number, ow: number = op[1] :: number, op[2] :: number
		local a, b = oc - ow * 0.5, oc + ow * 0.5
		if a - cur > 0.08 then
			addWall(self, (cur + a) * 0.5, z, a - cur, 0.22, flagOpt, true, "")
		end
		local kind = op[3]
		if kind == "door" then
			addHospDoor(self, oc, z, true, op[4] == true, op[5] == true, (op[6] :: string?) or "patient")
		elseif kind == "window" then
			addWindowWall(self, oc, z, ow, true, op[4] == true, op[5] == true)
		end
		cur = math.max(cur, b)
	end
	if xMax - cur > 0.08 then
		addWall(self, (cur + xMax) * 0.5, z, xMax - cur, 0.22, flagOpt, true, "")
	end
end

local function buildPartitionZ(self: any, x: number, zMin: number, zMax: number, openings: { { any } }, flagOpt: number?)
	table.sort(openings, function(a: { any }, b: { any }) return (a[1] :: number) < (b[1] :: number) end)
	local cur = zMin
	for _, op in openings do
		local oc: number, ow: number = op[1] :: number, op[2] :: number
		local a, b = oc - ow * 0.5, oc + ow * 0.5
		if a - cur > 0.08 then
			addWall(self, x, (cur + a) * 0.5, 0.22, a - cur, flagOpt, true, "")
		end
		local kind = op[3]
		if kind == "door" then
			addHospDoor(self, x, oc, false, op[4] == true, op[5] == true, (op[6] :: string?) or "patient")
		elseif kind == "window" then
			addWindowWall(self, x, oc, ow, false, op[4] == true, op[5] == true)
		end
		cur = math.max(cur, b)
	end
	if zMax - cur > 0.08 then
		addWall(self, x, (cur + zMax) * 0.5, 0.22, zMax - cur, flagOpt, true, "")
	end
end

function HospMod.build(self: any)
	HospMod.initRunState(self)
	local cfg = self.cfg
	local coop = cfg.coop == true
	local h = self.hosp
	local fy = FLOOR_H
	local ceilY = FLOOR_H + WALLH + 0.04
	local hospBaseR = if coop then 41 else 36
	local Z0 = hospBaseR * CELL
	cfg.hospBaseR = hospBaseR
	cfg.hospZ0 = Z0
	cfg.maxX = math.max(cfg.maxX or 60, 72.0)
	cfg.maxZ = Z0 + 74.0

	-- 0. Level 1 Front Exit Door right at Floor 1 Start (opens when Cure clears ALL monsters!)
	local fxDoorX, fxDoorZ = if coop then 1.8 else 1.8, if coop then 22.5 else 13.5
	h.frontDoorPos = v3(fxDoorX, 1.3, fxDoorZ)
	h.frontDoorBox = OPS.addBox(self, fxDoorX, 1.3, fxDoorZ, 0.18, 2.6, 2.8, 5.0, 3, true, "hospFrontExit", 1)
	h.frontSignBox = OPS.addBox(self, fxDoorX + 0.14, 2.75, fxDoorZ, 0.22, 0.34, 2.4, 12.0, 2, false, "hospFrontSign", 1)

	-- 1. Seamless Airlock Bridge connecting Level 3 Exit Door (z = 105 Solo / 117 Coop) -> Hospital Entrance (Z0)
	if coop then
		-- Extend col 9 row 40 (x=27..30) cleanly into Hospital Entry Hall at x=34..38, Z0=123 (zero slab overlap)
		OPS.addBox(self, 33.0, fy - 0.04, 121.5, 12.0, 0.16, 2.98, 0.0, 3, false, "", 4)
		OPS.addBox(self, 33.0, ceilY, 121.5, 12.0, 0.08, 2.98, 2.0, 2, false, "", 4)
		addWall(self, 27.0, 121.5, 0.22, 2.98, 1, true, "")
		addWall(self, 39.0, 121.5, 0.22, 2.98, 1, true, "")
		addWall(self, 34.5, 120.0, 9.0, 0.22, 1, true, "")
	else
		-- Solo L3 Exit col 12 row 35 (x=36..39, z=105..108) -> straight into Foyer at x=37.5, Z0=108
		OPS.addBox(self, 37.5, fy - 0.04, 106.5, 3.0, 0.16, 2.98, 0.0, 3, false, "", 4)
		OPS.addBox(self, 37.5, ceilY, 106.5, 3.0, 0.08, 2.98, 2.0, 2, false, "", 4)
	end

	-- 2. Enlarged Hospital Wing Shell: 66m wide (x = 3..69), 72m deep (z = Z0..Z0+72) tiled in exact 6m bays
	for gx = 0, 10 do
		for gz = 0, 11 do
			local tx = 3.0 + (gx + 0.5) * 6.0
			local tz = Z0 + (gz + 0.5) * 6.0
			OPS.addBox(self, tx, fy - 0.04, tz, 6.04, 0.16, 6.04, 0.0, 3, false, "", 4)
			OPS.addBox(self, tx, ceilY, tz, 6.04, 0.08, 6.04, 2.0, 2, false, "", 4)
		end
	end

	-- Outer Perimeter Hospital Walls (South entry opens cleanly onto the L3 airlock arch)
	local entryArchX = if coop then 36.0 else 37.5
	local entryArchW = if coop then 4.0 else 3.0
	buildPartitionX(self, Z0, 3.0, 69.0, { { entryArchX, entryArchW, "arch" } }, 1)
	addWall(self, 36.0, Z0 + 72.0, 66.2, 0.28, 1, true, "")
	addWall(self, 3.0, Z0 + 36.0, 0.28, 72.2, 1, true, "")
	addWall(self, 69.0, Z0 + 36.0, 0.28, 72.2, 1, true, "")

	-- 3. Double-Width (6.0m wide) Rectangular Hospital Racetrack Corridors & Wing Partitions
	-- West Corridor x=13..19, East Corridor x=53..59, South Corridor zl=9..15, Cross-Hall zl=33..39, North Corridor zl=57..63
	local var = h.variant
	local brokenBay = h.brokenBay

	-- WEST OUTER WING (x=3..13): Patient 401/Util A (0..17), OR Suite (17..39), Patient 402/Closet B (39..54), Recovery 403 (54..72)
	buildPartitionX(self, Z0 + 17.0, 3.0, 13.0, {}, 1)
	buildPartitionX(self, Z0 + 39.0, 3.0, 13.0, {}, 2) -- bloody OR divider
	buildPartitionX(self, Z0 + 54.0, 3.0, 13.0, {}, 1)
	buildPartitionZ(self, 13.0, Z0, Z0 + 72.0, {
		{ Z0 + 6.5,  1.65, "door", true, false, "patient" },               -- Open Patient 401
		{ Z0 + 13.0, 1.65, "door", var == 2, false, "utility" },           -- Utility Closet A
		{ Z0 + 25.0, 7.20, "window", false, true },                        -- Panoramic OR Observation Glass!
		{ Z0 + 35.0, 1.65, "door", true, false, "or" },                    -- Scrub Door into OR Suite
		{ Z0 + 43.0, 1.65, "door", var ~= 3, false, "patient" },           -- Patient 402
		{ Z0 + 49.5, 1.65, "door", false, false, "utility" },              -- Utility Closet B (closed, openable)
		{ Z0 + 60.0, 1.65, "door", true, false, "patient" },               -- NW Recovery 403
		{ Z0 + 66.5, 4.00, "window", false, false },                       -- Recovery window
	}, 1)

	-- EAST OUTER WING (x=59..69): Utility/Records (0..17), Containment Bays 401/402/403 (17..30, 30..43, 43..56), Morgue (56..72)
	buildPartitionX(self, Z0 + 17.0, 59.0, 69.0, {}, 1)
	buildPartitionX(self, Z0 + 30.0, 59.0, 69.0, {}, if brokenBay == 1 or brokenBay == 2 then 2 else 1)
	buildPartitionX(self, Z0 + 43.0, 59.0, 69.0, {}, if brokenBay == 2 or brokenBay == 3 then 2 else 1)
	buildPartitionX(self, Z0 + 56.0, 59.0, 69.0, {}, 1)
	buildPartitionZ(self, 59.0, Z0, Z0 + 72.0, {
		{ Z0 + 6.0,  1.65, "door", true, false, "utility" },               -- Utility Closet C / Nurse Desk
		{ Z0 + 12.5, 1.65, "door", var == 3, false, "patient" },           -- Records Alcove
		{ Z0 + 23.5, 7.50, "window", brokenBay == 1, brokenBay ~= 1 },     -- Containment Bay 1 Window!
		{ Z0 + 36.5, 7.50, "window", brokenBay == 2, brokenBay ~= 2 },     -- Containment Bay 2 Window!
		{ Z0 + 49.5, 7.50, "window", brokenBay == 3, brokenBay ~= 3 },     -- Containment Bay 3 Window!
		{ Z0 + 59.5, 1.65, "door", true, false, "morgue" },                -- Morgue Entry Door
		{ Z0 + 66.0, 6.00, "window", false, false },                       -- Morgue White-Sheet Window!
	}, 1)

	-- SOUTH ANNEX ROOMS (zl=0..9): Cure Bio-Vault (x=19..31), Entry Foyer (x=31..41), Pathology Lab (x=41..53)
	buildPartitionZ(self, 19.0, Z0, Z0 + 9.0, {}, 1)
	buildPartitionZ(self, 31.0, Z0, Z0 + 9.0, {}, 1)
	buildPartitionZ(self, 41.0, Z0, Z0 + 9.0, {}, 1)
	buildPartitionZ(self, 53.0, Z0, Z0 + 9.0, {}, 1)
	-- South Wall of South Hall (zl = Z0 + 9, x=13..59): Vault Door at x=25.0, Foyer Arch at x=36.0, Pathology at x=44.5..51.4
	buildPartitionX(self, Z0 + 9.0, 13.0, 59.0, {
		{ 25.0, 1.65, "arch" },      -- Cure Bio-Vault Blast Door placed separately below!
		{ 36.0, 4.6,  "arch" },      -- Entry foyer opening into 6m South Hall
		{ 44.5, 1.65, "door", true, false, "lab" },                        -- Pathology open door
		{ 49.2, 4.40, "window", false, true },                             -- Pathology observation window (Code Clue!)
	}, 1)
	-- Cure Bio-Vault heavy door (hospVaultDoor) + LEDs
	h.vaultDoorPos = v3(25.0, fy + 1.3, Z0 + 9.0)
	h.vaultDoorBox = OPS.addBox(self, 25.0, fy + 1.3, Z0 + 9.0, 1.72, 2.6, 0.22, 5.0, 3, true, "hospVaultDoor", 4)
	OPS.addBox(self, 25.0, fy + 2.82, Z0 + 9.0, 1.60, 0.30, 0.26, 12.0, 2, false, "hospVaultSign", 4)
	for k = 1, h.vaultNeedCards do
		local lx = 24.45 + (k - 1) * (1.10 / math.max(1, h.vaultNeedCards - 1))
		OPS.addBox(self, lx, fy + 2.48, Z0 + 9.14, 0.08, 0.08, 0.06, 8.0 + ((k - 1) % 4), 0, false, "hospVaultLed" .. tostring(k), 4)
	end
	h.vaultPanelPos = v3(26.6, fy + 1.25, Z0 + 9.15)
	OPS.addBox(self, 26.6, fy + 1.25, Z0 + 9.12, 0.34, 0.44, 0.12, 7.0, 0, false, "", 4)
	OPS.addBox(self, 26.6, fy + 1.32, Z0 + 9.19, 0.22, 0.14, 0.02, 8.0, 0, false, "hospVaultPad", 4)

	-- NORTH OUTER ROOMS (zl=63..72): Patient 404 (19..30), Locked Code Window Lab (30..42), Patient 405 & Closet (42..53)
	buildPartitionZ(self, 19.0, Z0 + 63.0, Z0 + 72.0, {}, 1)
	buildPartitionZ(self, 30.0, Z0 + 63.0, Z0 + 72.0, {}, 1)
	buildPartitionZ(self, 42.0, Z0 + 63.0, Z0 + 72.0, {}, 1)
	buildPartitionZ(self, 53.0, Z0 + 63.0, Z0 + 72.0, {}, 1)
	buildPartitionX(self, Z0 + 63.0, 13.0, 59.0, {
		{ 24.5, 1.65, "door", true, false, "patient" },                    -- Patient 404
		{ 36.0, 5.20, "window", false, false },                            -- Locked Observation Terminal Room (Code Screen inside!)
		{ 46.0, 1.65, "door", var ~= 1, false, "patient" },                -- Patient 405
		{ 50.2, 1.65, "door", false, false, "utility" },                   -- North Utility Closet
	}, 1)

	-- 4. Central Core Island (x=19..53, zl=15..57) split cleanly by 6m Cross-Hall (zl=33..39)
	-- South Core (x=19..53, zl=15..33): Prep Lounge (19..30.5), SECURITY ROOM (30.5..41.5), Linen Closet (41.5..53)
	buildPartitionX(self, Z0 + 15.0, 19.0, 53.0, {
		{ 25.0, 1.65, "door", true, false, "patient" },
		{ 47.0, 1.65, "door", var == 1, false, "utility" },
	}, 1)
	buildPartitionZ(self, 19.0, Z0 + 15.0, Z0 + 33.0, {
		{ Z0 + 24.0, 4.20, "window", false, true }, -- Pharmacy/Core observation window facing West Hall
	}, 1)
	buildPartitionZ(self, 53.0, Z0 + 15.0, Z0 + 33.0, {
		{ Z0 + 24.0, 1.65, "door", true, false, "patient" },
	}, 1)
	buildPartitionZ(self, 30.5, Z0 + 15.0, Z0 + 33.0, {
		{ Z0 + 21.0, 1.65, "door", true, false, "patient" },
	}, 1)
	buildPartitionZ(self, 41.5, Z0 + 15.0, Z0 + 33.0, {
		{ Z0 + 21.0, 1.65, "door", true, false, "utility" },
	}, 1)
	buildPartitionX(self, Z0 + 24.5, 30.5, 41.5, {}, 1) -- Back wall of SECURITY Room
	-- SECURITY ROOM FRONT WALL (zl = Z0 + 33.0, x=19..53): closeable Security Door at x=36.0!
	buildPartitionX(self, Z0 + 33.0, 19.0, 53.0, {
		{ 25.0, 1.65, "door", var == 2, false, "patient" },
		{ 36.0, 1.65, "arch" }, -- SECURITY door placed below with special tag!
		{ 47.0, 1.65, "door", true, false, "patient" },
	}, 1)
	h.secDoorPos = v3(36.0, fy + 1.25, Z0 + 33.0)
	h.secDoorBox = OPS.addBox(self, 36.0, fy + 1.25, Z0 + 33.0, 1.65, 2.5, 0.14, 5.0, 4, true, "hospSecDoor", 4)
	OPS.addBox(self, 36.0, fy + 2.76, Z0 + 33.0, 1.85, 0.48, 0.22, 1.0, 1, false, "", 4)
	-- Crisp "SECURITY" Glowing Header Sign outside & inside SECURITY door
	OPS.addBox(self, 36.0, fy + 2.66, Z0 + 33.15, 1.35, 0.24, 0.08, 12.0, 1, false, "", 4)

	-- North Core (x=19..53, zl=39..57): Inner Patient 406 (19..36), Inner Exam Bay (36..53)
	buildPartitionX(self, Z0 + 39.0, 19.0, 53.0, {
		{ 27.5, 1.65, "door", true, false, "patient" },
		{ 44.5, 1.65, "door", true, false, "patient" },
	}, 1)
	buildPartitionX(self, Z0 + 57.0, 19.0, 53.0, {
		{ 27.5, 1.65, "door", true, false, "patient" },
		{ 44.5, 4.80, "window", false, true },
	}, 1)
	buildPartitionZ(self, 19.0, Z0 + 39.0, Z0 + 57.0, {}, 1)
	buildPartitionZ(self, 53.0, Z0 + 39.0, Z0 + 57.0, {}, 1)
	buildPartitionZ(self, 36.0, Z0 + 39.0, Z0 + 57.0, {
		{ Z0 + 48.0, 1.65, "door", true, false, "patient" },
	}, 1)

	-- 5. The 4 Bio-Containment Fire Gates spanning the full 6.0m Corridors (Controlled by the 1 Fuse!)
	local gateDefs = {
		{ id = 1, x = 36.0, z = Z0 + 60.0, horiz = false, sx = 0.24, sz = 5.88 }, -- Gate 1: North Corridor
		{ id = 2, x = 16.0, z = Z0 + 30.0, horiz = true,  sx = 5.88, sz = 0.24 }, -- Gate 2: West Surgery Corridor
		{ id = 3, x = 56.0, z = Z0 + 30.0, horiz = true,  sx = 5.88, sz = 0.24 }, -- Gate 3: East Observation Corridor
		{ id = 4, x = 42.5, z = Z0 + 12.0, horiz = false, sx = 0.24, sz = 5.88 }, -- Gate 4: South Lab/Exit Corridor
	}
	for _, gd in gateDefs do
		local closedNow = (h.activeFuse == gd.id)
		local gy = if closedNow then (fy + 1.32) else (fy + 2.86)
		local gsy = if closedNow then 2.64 else 0.14
		local tag = "hospGate" .. tostring(gd.id)
		local bIdx = OPS.addBox(self, gd.x, gy, gd.z, gd.sx, gsy, gd.sz, 5.0, 3, closedNow, tag, 4)
		-- Door frame housing + status LED
		if gd.horiz then
			OPS.addBox(self, gd.x - 2.94, fy + 1.5, gd.z, 0.18, 3.0, 0.36, 7.0, 0, false, "", 4)
			OPS.addBox(self, gd.x + 2.94, fy + 1.5, gd.z, 0.18, 3.0, 0.36, 7.0, 0, false, "", 4)
		else
			OPS.addBox(self, gd.x, fy + 1.5, gd.z - 2.94, 0.36, 3.0, 0.18, 7.0, 0, false, "", 4)
			OPS.addBox(self, gd.x, fy + 1.5, gd.z + 2.94, 0.36, 3.0, 0.18, 7.0, 0, false, "", 4)
		end
		local led = OPS.addBox(self, gd.x, fy + 2.75, gd.z, 0.18, 0.12, 0.18, 8.0 + ((gd.id - 1) % 4), if closedNow then 0 else 1, false, "hospGateLed" .. tostring(gd.id), 4)
		h.hospGates[gd.id] = { id = gd.id, x = gd.x, z = gd.z, horiz = gd.horiz, sx = gd.sx, sz = gd.sz, boxIdx = bIdx, ledBox = led }
	end

	-- 6. Inside SECURITY ROOM (x=30.5..41.5, zl=24.5..33.0): Console Desk, Chair, 4 CCTV Monitors, 4 Fuse Boxes
	OPS.addBox(self, 36.0, fy + 0.78, Z0 + 25.15, 3.60, 0.08, 0.72, 4.0, 3, true, "", 4)
	OPS.addBox(self, 34.35, fy + 0.39, Z0 + 25.15, 0.12, 0.78, 0.64, 7.0, 0, true, "", 4)
	OPS.addBox(self, 37.65, fy + 0.39, Z0 + 25.15, 0.12, 0.78, 0.64, 7.0, 0, true, "", 4)
	-- Office Chair tucked neatly in front of desk
	OPS.addBox(self, 36.0, fy + 0.48, Z0 + 26.35, 0.56, 0.08, 0.54, 7.0, 0, false, "", 4)
	OPS.addBox(self, 36.0, fy + 0.85, Z0 + 26.60, 0.52, 0.68, 0.08, 7.0, 0, false, "", 4)
	OPS.addBox(self, 36.0, fy + 0.24, Z0 + 26.35, 0.10, 0.48, 0.10, 7.0, 0, false, "", 4)

	-- 4 Live CCTV Monitors arrayed Left-to-Right (CAM 1..4) on the Security Desk facing North (+Z)!
	for mIdx = 1, 4 do
		local mx = 37.35 - (mIdx - 1) * 0.90
		local my = fy + 1.18
		local mz = Z0 + 25.05
		OPS.addBox(self, mx, my, mz - 0.10, 0.80, 0.56, 0.24, 7.0, 0, false, "", 4) -- Monitor CRT housing
		h.cctvMonitors[mIdx] = { camIdx = mIdx, x = mx, y = my, z = mz + 0.03, w = 0.70, h = 0.44 }
	end

	-- 4 Open Breaker Fuse Boxes directly above Monitors 1..4 along back wall of SECURITY room (only 1 intact fuse!)
	addFuseBoxRow(self, 37.35, Z0 + 24.61)

	-- 4 Real Ceiling CCTV Camera Props mounted high in the 4 Wide Wing Corridors!
	addCctvMount(self, 1, 26.0, Z0 + 60.0, math.pi * 0.5, -0.34, "CAM 1: NORTH WARD")
	addCctvMount(self, 2, 16.0, Z0 + 21.0, 0.0, -0.34, "CAM 2: WEST SURGERY")
	addCctvMount(self, 3, 56.0, Z0 + 45.0, math.pi, -0.34, "CAM 3: EAST CONTAINMENT")
	addCctvMount(self, 4, 28.0, Z0 + 12.0, math.pi * 0.5, -0.34, "CAM 4: SOUTH / VAULT")

	-- 7. Dioramas, Clutter, Stretchers, MRI Suite, Vitals Monitors, Supply Towers & Static Bodies
	-- Operating Suite (x=3..13, zl=17..39): Stretcher + Dead Wraith + Blood + Instrument Trays + Vitals/Anesly Tower
	addMedProp(self, "med_stretcher", 8.0, Z0 + 27.0, math.pi * 0.5, 1.15, 0.92, 2.15)
	OPS.addBox(self, 8.0, fy + 0.04, Z0 + 27.0, 4.20, 0.02, 5.20, 0.0, 4, false, "", 4) -- Bloodstained OR tile
	addMedicalCart(self, 5.5, Z0 + 25.0, true, "tray")
	addMedicalCart(self, 10.5, Z0 + 29.0, true, "tray")
	addMedProp(self, "med_vitals1", 10.4, Z0 + 26.2, -math.pi * 0.5, 0.84, 0.80, 0.80)
	addMedProp(self, "med_tower", 5.6, Z0 + 22.0, 0.4, 0.82, 1.15, 0.88)
	addMedProp(self, "med_drip", 6.6, Z0 + 28.4, 0.0, 0.95, 0.38, 0.38)
	-- Overhead surgical light rig
	OPS.addBox(self, 8.0, ceilY - 0.55, Z0 + 27.0, 0.85, 0.14, 0.85, 4.0, 3, false, "", 4)
	OPS.addBox(self, 8.0, ceilY - 0.25, Z0 + 27.0, 0.12, 0.55, 0.12, 7.0, 0, false, "", 4)
	-- Stretcher mattress sits around fy + 0.82; center dead Wraith flat on its back
	h.staticBodies[#h.staticBodies + 1] = { kind = "wraithDead", pos = v3(8.0, fy + 0.82, Z0 + 27.95), yaw = 0.06 }

	-- Breached Containment Bay ICU beds/stretchers, monitors, drip stands & dead doctors
	local bayZ = { Z0 + 23.5, Z0 + 36.5, Z0 + 49.5 }
	for bi = 1, 3 do
		if bi == brokenBay then
			addHospitalBed(self, 64.8, bayZ[bi], false, false, false)
			addMedicalCart(self, 61.8, bayZ[bi] - 2.8, true, "med_vitals1", -math.pi * 0.45)
		else
			-- Full ICU Bed + Attached Vital Monitor Stand (Silent_Vigil) facing hall window cleanly
			addMedProp(self, "med_vitals2", 64.8, bayZ[bi], 0, 1.22, 1.48, 2.30)
		end
		addMedProp(self, "med_drip", 66.0, bayZ[bi] + 1.5, 0.2, 0.95, 0.38, 0.38)
		if bi == brokenBay then
			OPS.addBox(self, 63.5, fy + 0.04, bayZ[bi], 4.80, 0.02, 5.40, 0.0, 4, false, "", 4)
			-- Broken glass floor hazard outside the breached window on East Hall!
			OPS.addBox(self, 57.6, fy + 0.042, bayZ[bi], 2.40, 0.02, 4.60, 0.0, 5, false, "", 4)
			h.glassPatches[#h.glassPatches + 1] = { x = 57.6, z = bayZ[bi], hx = 1.25, hz = 2.45, armed = true }
			-- Dead doctor slumped on the breached bay stretcher + one on floor
			h.staticBodies[#h.staticBodies + 1] = { kind = "deadDoc", pos = v3(64.8, fy + 0.78, bayZ[bi] + 0.80), yaw = 0.0, skin = 3 }
			h.staticBodies[#h.staticBodies + 1] = { kind = "deadDoc", pos = v3(63.0, fy, bayZ[bi] + 1.5), yaw = 2.3, skin = 4 }
		end
	end
	-- Slumped Dead Security Guard inside SECURITY Office next to smashed fuses
	h.staticBodies[#h.staticBodies + 1] = { kind = "deadDoc", pos = v3(38.6, fy, Z0 + 25.6), yaw = -2.4, skin = 2 }

	-- MRI Imaging Suite in North Core East (x=36..53, zl=39..57): Full-scale MRI Machine visible from North Hall window!
	addMedProp(self, "med_mri", 44.5, Z0 + 48.0, math.pi * 0.5, 1.85, 3.40, 2.05)
	OPS.addBox(self, 44.5, fy + 0.04, Z0 + 48.0, 4.60, 0.02, 5.00, 0.0, 4, false, "", 4)
	addMedProp(self, "med_vitals1", 40.5, Z0 + 53.6, 0.35, 0.84, 0.80, 0.80)
	addMedProp(self, "med_tower", 48.8, Z0 + 44.2, -0.5, 0.82, 1.15, 0.88)
	addMedProp(self, "med_drip", 46.5, Z0 + 50.2, 0.0, 0.95, 0.38, 0.38)
	-- North Core West Exam (x=19..36, zl=39..57)
	addHospitalBed(self, 27.5, Z0 + 48.0, true, false, true)
	addMedicalCart(self, 23.5, Z0 + 46.2, false, "med_vitals1", 0.4)
	addMedProp(self, "med_drip", 29.2, Z0 + 47.0, 0.0, 0.95, 0.38, 0.38)

	-- South Core Prep Lounge & Linen (x=19..53, zl=15..33)
	addMedicalCart(self, 23.5, Z0 + 26.5, false, "med_vitals1", 0.25)
	addMedicalCart(self, 47.0, Z0 + 27.5, true, "med_tower", -0.35)

	-- Morgue & White-Sheet Specimen Ward (x=59..69, zl=56..72): Stretchers replacing old corpse tables
	for mi = 1, 4 do
		local bz = Z0 + 58.5 + (mi - 1) * 3.2
		local isWokenBed = (mi == h.morgueWake)
		addHospitalBed(self, 65.2, bz, true, not isWokenBed, isWokenBed)
		if mi == 1 and not isWokenBed then
			h.staticBodies[#h.staticBodies + 1] = { kind = "deadDoc", pos = v3(64.4, fy + 0.78, bz), yaw = -math.pi * 0.5, skin = 5 }
		end
	end
	addMedicalCart(self, 61.8, Z0 + 59.5, false, "tray")
	OPS.addBox(self, 62.5, fy + 0.04, Z0 + 64.0, 4.0, 0.02, 6.0, 0.0, 4, false, "", 4)
	addHospLocker(self, 60.2, Z0 + 69.0, 2)

	-- Patient Rooms, Utility Closets & Hallway Cover (stretchers you can hide under, vitals, drip stands, lockers)
	addHospitalBed(self, 7.0, Z0 + 6.5, true, false, true)
	addMedicalCart(self, 8.2, Z0 + 10.2, false, "med_vitals1", 0.2)
	addMedProp(self, "med_drip", 5.4, Z0 + 7.2, 0.0, 0.95, 0.38, 0.38)
	addHospLocker(self, 4.0, Z0 + 14.0, 0) -- Utility A
	addHospitalBed(self, 7.0, Z0 + 43.0, true, false, true)
	addMedicalCart(self, 10.2, Z0 + 45.2, false, "med_vitals1", -0.6)
	addMedProp(self, "med_drip", 5.4, Z0 + 43.2, 0.0, 0.95, 0.38, 0.38)
	addHospLocker(self, 4.0, Z0 + 50.0, 0) -- Utility B
	addHospitalBed(self, 7.2, Z0 + 63.0, true, true, false)
	addMedicalCart(self, 10.2, Z0 + 60.0, true, "med_tower", 0.8)
	addMedProp(self, "med_drip", 5.6, Z0 + 63.0, 0.0, 0.95, 0.38, 0.38)

	addHospitalBed(self, 24.5, Z0 + 67.5, false, false, true) -- North 404
	addMedProp(self, "med_drip", 25.8, Z0 + 66.2, 0.0, 0.95, 0.38, 0.38)
	-- Locked Observation Room (x=30..42, zl=63..72): Glowing Code Monitor legible through the glass window!
	OPS.addBox(self, 36.0, fy + 1.12, Z0 + 67.0, 1.50, 0.08, 0.85, 4.0, 3, true, "", 4)
	OPS.addBox(self, 36.0, fy + 1.56, Z0 + 67.0, 0.72, 0.56, 0.14, 12.0, 1, false, "hospCodeScreen", 4)
	addHospitalBed(self, 46.0, Z0 + 67.5, false, false, true) -- North 405
	addMedicalCart(self, 48.8, Z0 + 66.5, false, "med_vitals1", -0.8)
	addHospLocker(self, 50.8, Z0 + 70.6, 3)

	-- Hallway medical clutter tucked against walls leaving > 4.5m open lane to sidestep slow monsters
	addMedicalCart(self, 14.0, Z0 + 22.0, true, "med_tower", math.pi * 0.5)
	addMedProp(self, "med_drip", 13.8, Z0 + 23.6, 0.0, 0.95, 0.38, 0.38)
	addMedicalCart(self, 18.0, Z0 + 44.0, false, "med_vitals1", -math.pi * 0.5)
	addMedicalCart(self, 54.0, Z0 + 18.0, false, "med_vitals1", math.pi * 0.5)
	addMedicalCart(self, 58.0, Z0 + 41.0, true, "med_tower", -math.pi * 0.5)
	addMedProp(self, "med_drip", 58.2, Z0 + 42.6, 0.0, 0.95, 0.38, 0.38)
	addHospitalBed(self, 28.0, Z0 + 57.9, true, false, true) -- Parked stretcher along North Hall south edge
	addMedProp(self, "med_drip", 25.8, Z0 + 57.9, 0.0, 0.95, 0.38, 0.38)
	addHospitalBed(self, 28.0, Z0 + 33.9, true, false, true) -- Cross-hall stretcher tucked south leaving wide aisle
	addHospLocker(self, 26.0, Z0 + 17.0, 2)
	addHospLocker(self, 47.0, Z0 + 53.0, 3)

	-- Extra Broken Glass Vial spills (covering one side of 6m hall so careful players can skirt or slow-walk)
	OPS.addBox(self, 14.6, fy + 0.042, Z0 + 37.5, 2.40, 0.02, 2.50, 0.0, 5, false, "", 4)
	h.glassPatches[#h.glassPatches + 1] = { x = 14.6, z = Z0 + 37.5, hx = 1.30, hz = 1.35, armed = true }
	OPS.addBox(self, 46.0, fy + 0.042, Z0 + 11.5, 2.20, 0.02, 2.50, 0.0, 5, false, "", 4)
	h.glassPatches[#h.glassPatches + 1] = { x = 46.0, z = Z0 + 11.5, hx = 1.20, hz = 1.35, armed = true }

	-- Pathology Lab (x=41..53, zl=0..9)
	OPS.addBox(self, 47.0, fy + 0.85, Z0 + 4.5, 2.4, 0.10, 1.0, 4.0, 3, true, "", 4)
	OPS.addBox(self, 47.0, fy + 0.42, Z0 + 4.5, 2.2, 0.84, 0.85, 7.0, 0, true, "", 4)
	OPS.addBox(self, 47.0, fy + 0.04, Z0 + 4.5, 3.8, 0.02, 3.4, 0.0, 4, false, "", 4)
	addMedicalCart(self, 43.2, Z0 + 3.5, true, "med_tower", 0.3)
	h.staticBodies[#h.staticBodies + 1] = { kind = "deadDoc", pos = v3(49.8, fy, Z0 + 3.2), yaw = 1.5, skin = 5 }

	-- Inside Cure Bio-Vault (x=19..31, zl=0..9): Cure Dart Gun Rack (up to 4 guns so full squad gets armed!)
	h.cureRackPos = v3(25.0, fy + 0.90, Z0 + 3.2)
	OPS.addBox(self, 25.0, fy + 0.86, Z0 + 3.2, 2.8, 0.10, 1.0, 4.0, 3, true, "", 4)
	OPS.addBox(self, 25.0, fy + 0.42, Z0 + 3.2, 2.6, 0.84, 0.84, 7.0, 0, true, "", 4)
	local gunCount = if coop then 4 else 1
	for gi = 1, gunCount do
		local gx = if gunCount == 1 then 25.0 else (23.95 + (gi - 1) * 0.70)
		local gb = OPS.addBox(self, gx, fy + 0.98, Z0 + 3.2, 0.48, 0.14, 0.10, 15.0, 11, false, "hospCureGun", 4)
		h.curePickups[gi] = { id = gi, pos = v3(gx, fy + 0.98, Z0 + 3.2), takenBy = 0, boxIdx = gb }
	end

	-- 8. Randomized Red Hospital Keycards (reachably scattered across open patient/OR/morgue/pathology rooms)
	local cardPools = {
		{ x = 5.5,  y = fy + 0.96, z = Z0 + 25.0 }, -- OR Instrument Cart
		{ x = 7.0,  y = fy + 0.86, z = Z0 + 6.5  }, -- Patient 401 Stretcher
		{ x = 47.0, y = fy + 0.94, z = Z0 + 4.5  }, -- Pathology Lab Bench
		{ x = 61.8, y = fy + 0.96, z = Z0 + 59.5 }, -- Morgue Tray
		{ x = 24.5, y = fy + 0.86, z = Z0 + 67.5 }, -- North Patient 404 Stretcher
		{ x = 7.0,  y = fy + 0.86, z = Z0 + 43.0 }, -- West Patient 402 Stretcher
	}
	-- Shuffle deterministic order via runSeed
	for i = #cardPools, 2, -1 do
		local j = hpick(self.runSeed or 1, 300 + i, i)
		cardPools[i], cardPools[j] = cardPools[j], cardPools[i]
	end
	for ci = 1, h.vaultNeedCards do
		local sp = cardPools[ci]
		local bIdx = OPS.addBox(self, sp.x, sp.y, sp.z, 0.24, 0.05, 0.15, 15.0, 13, false, "hospCard", 4)
		h.hospCards[ci] = { id = ci, pos = v3(sp.x, sp.y, sp.z), taken = false, boxIdx = bIdx }
	end

	-- Extra Glowstick Pickups in Utility Closets & Nurse Stations
	OPS.L3.addGlowPickup(self, 5.2, fy + 0.72, Z0 + 13.0, 3, "")
	OPS.L3.addGlowPickup(self, 64.0, fy + 0.72, Z0 + 6.0, 3, "")
	OPS.L3.addGlowPickup(self, 5.2, fy + 0.72, Z0 + 49.5, 1, "")
	OPS.L3.addGlowPickup(self, 25.0, fy + 0.98, Z0 + 2.6, 5, "") -- Vault bonus 5-pack!

	-- Readable Clinical Lore & Through-the-Glass Code Notes
	self.notes = self.notes or {}
	local hospNotes = {
		{ kind = "PATIENT FILE", title = "SUBJECT #04 AUTOPSY", x = 10.5, y = fy + 0.96, z = Z0 + 29.0, floor = 4, wall = false,
		  msg = "Total optical atrophy confirmed. Subjects hunt vibration, sound, and sudden movement—except Strain S (Shadow), which freezes in direct light." },
		{ kind = "BREACH LOG", title = "SECURITY FUSE REPORT", x = 36.0, y = fy + 0.88, z = Z0 + 26.0, floor = 4, wall = false,
		  msg = "Only ONE intact containment fuse remains. Swap it between Gate Boxes 1–4. WARNING: Infected Staff retain motor memory and can open doors." },
		{ kind = "RESEARCH MEMO", title = "VAULT CLEARANCE CODE", x = 49.0, y = fy + 1.15, z = Z0 + 8.85, floor = 4, wall = false,
		  msg = string.format("Pathology Backup Code visible through observation glass: [ %s ]. Combine with %d Doctor Keycards to open Cure Bio-Vault.", h.vaultCode, h.vaultNeedCards) },
	}
	for _, nt in hospNotes do
		self.notes[#self.notes + 1] = nt
	end

	-- 9. 8 Staggered Flickering Hospital Ceiling Lights (5-7 quick flickers -> 7-10s dead black)
	local lightSpots = {
		{ 36.0, ceilY - 0.14, Z0 + 8.0  }, -- Entry Reception / South Hall
		{ 16.0, ceilY - 0.14, Z0 + 26.0 }, -- West Hall / OR Window
		{ 8.0,  ceilY - 0.14, Z0 + 27.0 }, -- Operating Theater inside
		{ 56.0, ceilY - 0.14, Z0 + 36.0 }, -- East Containment Bays
		{ 36.0, ceilY - 0.14, Z0 + 36.0 }, -- Central Cross-Hall outside SECURITY
		{ 36.0, ceilY - 0.14, Z0 + 60.0 }, -- North Ward Hall
		{ 64.0, ceilY - 0.14, Z0 + 64.0 }, -- Morgue White-Sheet Ward
		{ 36.0, ceilY - 0.14, Z0 + 28.5 }, -- Inside SECURITY Office (stays dim steady/rare flicker!)
	}
	for li, lp in lightSpots do
		-- Fluorescent fixture bar on ceiling
		OPS.addBox(self, lp[1], ceilY - 0.04, lp[3], 1.15, 0.04, 0.28, 2.0, 2, false, "", 4)
		h.lights[li] = {
			x = lp[1], y = lp[2], z = lp[3],
			phase = ((li - 1) * 1.45 + hrand(self.runSeed or 1, 700 + li) * 0.8) % 10.5,
			burstTotal = 5 + (li % 3),
			offDur = 7.0 + hrand(self.runSeed or 1, 720 + li) * 3.0,
			steady = (li == 8),
			intensity = if li == 8 then 0.65 else 0,
		}
	end

	-- Register Hospital patrol waypoints into self.waypoints4
	self.waypoints4 = {}
	local hWps = {
		{ 36.0, Z0 + 4.5 },  { 25.0, Z0 + 12.0 }, { 36.0, Z0 + 12.0 }, { 48.0, Z0 + 12.0 },
		{ 16.0, Z0 + 18.0 }, { 16.0, Z0 + 34.0 }, { 16.0, Z0 + 48.0 }, { 16.0, Z0 + 60.0 },
		{ 56.0, Z0 + 18.0 }, { 56.0, Z0 + 35.0 }, { 56.0, Z0 + 48.0 }, { 56.0, Z0 + 60.0 },
		{ 25.0, Z0 + 36.0 }, { 47.0, Z0 + 36.0 }, { 25.0, Z0 + 60.0 }, { 47.0, Z0 + 60.0 },
		{ 8.0,  Z0 + 6.5 },  { 8.0,  Z0 + 33.0 }, { 8.0,  Z0 + 44.0 }, { 8.0,  Z0 + 63.0 },
		{ 64.0, Z0 + 6.0 },  { 64.0, Z0 + 62.0 }, { 47.0, Z0 + 5.5 },  { 25.0, Z0 + 67.5 },
	}
	for _, wp in hWps do
		self.waypoints4[#self.waypoints4 + 1] = v3(wp[1], fy, wp[2])
	end

	-- 10. Append Hospital Monster Roster (8 in Co-op, 5 in Solo)
	local K = HospMod.KIND
	local brokenZ = bayZ[brokenBay]
	local function spawnH(kind: number, wing: string, x: number, y: number, z: number, tx: number, tz: number, paleVal: number)
		local id = #self.monsters + 1
		local m = OPS.L3.makeMonster(id, paleVal, x, y, z, tx, tz)
		m.hospKind = kind
		if kind == K.stalker then
			m.animCrawl = 0.0
			m.animHunch = 0.14
			m.animStride = 0.0
		end
		m.hospWing = wing -- "north", "west", "east", "south", "core"
		m.hospHome = v3(x, fy, z)
		m.hospSurgeT = 0
		m.hospCured = false
		m.hospDead = false
		m.hospBayWait = (kind == K.wraith and wing == "ambush")
		self.monsters[id] = m
		return id
	end

	local stalkZ1 = if brokenBay == 3 then (Z0 + 18.0) else (Z0 + 50.0)
	local stalkZ2 = if brokenBay == 3 then (Z0 + 28.0) else (Z0 + 60.0)
	if coop then
		-- 8 Monsters total in Hospital Wing for Co-op
		spawnH(K.wraith,  "north",  25.0, fy, Z0 + 60.0, 47.0, Z0 + 60.0, 0.15)
		spawnH(K.wraith,  "ambush", 61.2, fy, brokenZ,   56.0, brokenZ,   0.95) -- Visible behind broken floor-to-ceiling window!
		spawnH(K.crawler, "east",   56.0, fy, Z0 + 19.0, 56.0, Z0 + 48.0, 0.45)
		spawnH(K.crawler, "west",   16.0, fy, Z0 + 48.0, 16.0, Z0 + 18.0, 0.45)
		spawnH(K.crawler, "north",  46.0, fy, Z0 + 36.0, 25.0, Z0 + 36.0, 0.45)
		spawnH(K.limper,  "west",   8.0,  fy, Z0 + 33.0, 16.0, Z0 + 36.0, 0.70) -- Infected Doctor (opens doors!)
		spawnH(K.limper,  "south",  48.0, fy, Z0 + 12.0, 36.0, Z0 + 12.0, 0.70) -- Infected Staff #2 (patrols near SECURITY!)
		spawnH(K.stalker, "east",   56.0, fy, stalkZ1,   56.0, stalkZ2,   -1.0) -- Pitch-Black Shadow Stalker
	else
		-- 5 Monsters in Solo (every archetype represented cleanly & separated)
		spawnH(K.wraith,  "north",  22.0, fy, Z0 + 60.0, 38.0, Z0 + 60.0, 0.15)
		spawnH(K.wraith,  "ambush", 61.2, fy, brokenZ,   56.0, brokenZ,   0.95) -- Visible inside breached bay behind broken glass!
		spawnH(K.crawler, "west",   16.0, fy, Z0 + 44.0, 16.0, Z0 + 18.0, 0.45)
		spawnH(K.limper,  "south",  48.0, fy, Z0 + 12.0, 36.0, Z0 + 12.0, 0.70)
		spawnH(K.stalker, "east",   56.0, fy, stalkZ1,   56.0, stalkZ2,   -1.0) -- Patrols East corridor
	end

	-- Pick 1 secret Curable Doctor among infected/facility targets (invisible visually!)
	local limpers: { number } = {}
	for i, m in self.monsters do
		if m.hospKind == K.limper then
			limpers[#limpers + 1] = i
		end
	end
	if #limpers > 0 then
		h.secretCurableIdx = limpers[hpick(self.runSeed or 1, 909, #limpers)]
	elseif #self.monsters > 0 then
		h.secretCurableIdx = #self.monsters
	end
end

-- Staggered Hospital Lighting Update: 5-7 rapid uneven flickers -> 7-10s dead black
function HospMod.stepLights(self: any, dt: number)
	local h = self.hosp
	if h == nil then return end
	for _, lt in h.lights do
		if lt.steady then
			lt.intensity = 0.52 + 0.04 * math.sin(self.time * 23.0 + lt.phase)
		else
			local burstDur = 2.4
			local cyc = burstDur + lt.offDur
			local ph = (self.time + lt.phase) % cyc
			if ph < burstDur then
				-- Produce 5..7 sharp uneven strobes inside burstDur
				local step = math.floor((ph / burstDur) * (lt.burstTotal * 2))
				if (step % 2) == 0 then
					lt.intensity = 0.78 + 0.22 * math.sin(self.time * 47.0 + lt.phase)
				else
					lt.intensity = 0.0
				end
			else
				lt.intensity = 0.0
			end
		end
	end
end

function HospMod.writeLightsUbo(self: any, uboStag: buffer, baseOff: number)
	local h = self.hosp
	for i = 1, 8 do
		local lt = if h ~= nil then h.lights[i] else nil
		if lt ~= nil then
			Vector.xyz(lt.x, lt.y, lt.z):writeVec4(uboStag, baseOff + (i - 1) * 16, lt.intensity)
		else
			Vector.xyz(0, 0, 0):writeVec4(uboStag, baseOff + (i - 1) * 16, 0)
		end
	end
end

function HospMod.pointLitByCeiling(self: any, x: number, y: number, z: number): boolean
	local h = self.hosp
	if h == nil or y < 3.0 then return false end
	for _, lt in h.lights do
		if lt.intensity > 0.16 and dist2(x, z, lt.x, lt.z) < 13.5 then
			return true
		end
	end
	return false
end

function HospMod.swapFuseToBox(self: any, boxId: number)
	local h = self.hosp
	if h == nil or boxId < 0 or boxId > 4 or h.activeFuse == boxId then
		return
	end
	local oldId = h.activeFuse
	h.activeFuse = boxId
	-- Update 4 fuse LEDs
	for i, fb in h.fuseBoxes do
		local lb = self.boxes[fb.ledBox]
		if lb ~= nil then lb.flag = if i == boxId then 1 else 0 end
	end
	-- Sync the 4 Bio-Containment Gates: ONLY boxId stays slammed shut; if boxId == 0 (fuse pulled out), all 4 retract open!
	local fy = FLOOR_H
	for gid, g in h.hospGates do
		local closed = (gid == boxId)
		local gb = self.boxes[g.boxIdx]
		if gb ~= nil then
			gb.y = if closed then (fy + 1.32) else (fy + 2.86)
			gb.sy = if closed then 2.64 else 0.14
			gb.collide = closed
		end
		local lb = self.boxes[g.ledBox]
		if lb ~= nil then lb.flag = if closed then 0 else 1 end
		if gid == oldId or gid == boxId then
			OPS.playWorldSfx(self, "breakerClunk", g.x, fy + 1.3, g.z, 26, 0.72)
		end
	end
	local refFb = h.fuseBoxes[if boxId >= 1 then boxId else oldId]
	if refFb ~= nil then
		OPS.playWorldSfx(self, "breakerClunk", refFb.pos.x, FLOOR_H + 1.3, refFb.pos.z, 12, 0.6)
	end
end

function HospMod.onReset(self: any)
	local h = self.hosp
	if h == nil then return end
	if self.items ~= nil then
		if self.items[9] ~= nil then self.items[9].heldBy = -1 end
		if self.items[10] ~= nil then self.items[10].heldBy = -1 end
	end
	h.activeFuse = -1
	HospMod.swapFuseToBox(self, h.startFuse or 1)
end

local function fuseBoxAction(self: any, actorId: number, px: number, py: number, pz: number, act: boolean): (string, string)
	local h = self.hosp
	if h == nil or OPS.floorForY(py) ~= 2 or not HospMod.isHospZ(self, pz) then
		return "", ""
	end
	local myId = COOP.myId(self)
	local held = OPS.getHeld(self, actorId)
	local bestFb: any = nil
	local bestScore = -1e9
	local yaw = if actorId == myId then (self.yaw or 0) else (COOP.getPartner(self, actorId).yaw or 0)
	local fx, fz = math.sin(yaw), math.cos(yaw)
	for _, fb in h.fuseBoxes do
		local dx, dz = fb.pos.x - px, fb.pos.z - pz
		local d = math.sqrt(dx * dx + dz * dz)
		if d < 2.85 and d > 0.05 then
			local dot = (dx * fx + dz * fz) / d
			if dot > 0.30 then
				local score = dot * 3.0 - d * 0.45
				if score > bestScore then
					bestScore = score
					bestFb = fb
				end
			end
		end
	end
	if bestFb == nil then
		return "", ""
	end
	local i = bestFb.id
	local fuseIt = if self.items ~= nil then self.items[10] else nil
	if h.activeFuse == i then
		if held == 0 then
			if act then
				HospMod.swapFuseToBox(self, 0)
				if fuseIt ~= nil then
					fuseIt.heldBy = actorId
					local bx = self.boxes[fuseIt.boxIdx]
					if bx ~= nil then
						bx.x, bx.y, bx.z = 0, -25, 0
						bx.sx, bx.sy, bx.sz = 0.01, 0.01, 0.01
					end
				end
				OPS.setHeld(self, actorId, 10)
				if actorId == myId then OPS.triggerGrab(self) end
			end
			return "[E] / [RMB] TAKE FUSE (OPEN GATE " .. tostring(i) .. ")", "green"
		end
		return bestFb.label .. " SEALED (DROP ITEM TO TAKE FUSE)", "red"
	elseif held == 10 then
		if act then
			OPS.setHeld(self, actorId, 0)
			if fuseIt ~= nil then
				fuseIt.heldBy = -1
				fuseIt.pos = v3(0, -25, 0)
				local bx = self.boxes[fuseIt.boxIdx]
				if bx ~= nil then
					bx.x, bx.y, bx.z = 0, -25, 0
					bx.sx, bx.sy, bx.sz = 0.01, 0.01, 0.01
				end
			end
			HospMod.swapFuseToBox(self, i)
			if actorId == myId then OPS.triggerGrab(self) end
		end
		return "[E] / [RMB] INSERT FUSE -> SEAL " .. bestFb.label, "green"
	elseif h.activeFuse == 0 then
		return bestFb.label .. " EMPTY (NEEDS CONTROL FUSE)", "red"
	end
	return string.format("EMPTY FUSE BOX (FUSE IN GATE %d)", h.activeFuse), "grey"
end

function HospMod.pickup(self: any, actorId: number, px: number, py: number, pz: number, act: boolean): (string, string)
	return fuseBoxAction(self, actorId, px, py, pz, act)
end

function HospMod.emitMeshes(self: any, emitFn: (any, any, number, number, number, number, number, number, number, number, number, number, number, number, number) -> (),
	meshes: any, inViewFn: (number, number, number, number) -> boolean)
	local h = self.hosp
	if h == nil or meshes == nil then return end
	local fbMesh = meshes["fuseBox"]
	local f3Mesh = meshes["item3"]
	if fbMesh == nil then return end
	for i, fb in h.fuseBoxes do
		local p = fb.pos
		if inViewFn(p.x, p.y, p.z, 18.0) then
			emitFn(self, fbMesh, p.x, p.y, p.z, 1, 0, 0, 0, 1, 0, 0, 0, 1, 1.0)
			if h.activeFuse == i and f3Mesh ~= nil then
				emitFn(self, f3Mesh, p.x, p.y - 0.10, p.z + 0.14, 1, 0, 0, 0, 1, 0, 0, 0, 1, 2.5)
			end
		end
	end
end

-- Unlock Cure Vault once requirements are cleared
local function openVault(self: any)
	local h = self.hosp
	if h == nil or h.vaultOpen then return end
	h.vaultOpen = true
	OPS.shrinkTagged(self, "hospVaultDoor", false)
	for _, b in self.boxes do
		if b.tag == "hospVaultSign" then b.flag = 3
		elseif b.tag == "hospVaultPad" then b.flag = 1 end
	end
	OPS.playWorldSfx(self, "exitBuzzer", h.vaultDoorPos.x, FLOOR_H, h.vaultDoorPos.z, 35, 0.8)
end

-- Interact & Prompt checks inside Hospital Wing & Level 1 Front Exit
function HospMod.interact(self: any, actorId: number, px: number, py: number, pz: number, act: boolean): (string, string)
	local h = self.hosp
	if h == nil then return "", "" end
	local myId = COOP.myId(self)

	-- 0. Floor 1 Front Facility Exit Door (Cure Endgame Exit!)
	if OPS.floorForY(py) == 1 and dist2(px, pz, h.frontDoorPos.x, h.frontDoorPos.z) < 2.2 then
		if h.frontDoorOpen then
			if act then
				self.phase = OPS.PHASE.won
				self.winTime = self.time
				self.wonT = 0
				self.flashOn = false
				self.glowHolding = false
				COOP.buildRunSummary(self, true)
				COOP.playWorldSfx(self, "exitBuzzer", px, 0, pz, 30, 0.75)
				OPS.stopAll(self)
			end
			return "[E] WALK OUT FRONT EXIT (FACILITY CLEAR!)", "green"
		elseif h.curePickedAny then
			local rem = HospMod.countRemainingThreats(self)
			return string.format("LOCKED: CURE ALL THREATS (%d LEFT)", rem), "red"
		else
			return "QUARANTINE LOCKED — PROGRESS TO LEVEL 4", "red"
		end
	end

	if OPS.floorForY(py) ~= 2 or not HospMod.isHospZ(self, pz) then
		return "", ""
	end

	-- 1. SECURITY Door
	if dist2(px, pz, h.secDoorPos.x, h.secDoorPos.z) < 1.95 then
		if act then
			toggleSecDoor(self, not h.secDoorOpen, false)
		end
		return if h.secDoorOpen then "[E] CLOSE SECURITY DOOR" else "[E] OPEN SECURITY DOOR", "grey"
	end

	-- 2. 4 Wall Fuse Boxes inside SECURITY Room (grab fuse out into hand & plug into another gate box!)
	local fPr, fCol = fuseBoxAction(self, actorId, px, py, pz, act)
	if fPr ~= "" then
		return fPr, fCol
	end

	-- 3. Hospital Red Keycards
	for _, kc in h.hospCards do
		if not kc.taken and dist2(px, pz, kc.pos.x, kc.pos.z) < 1.95 then
			if act then
				kc.taken = true
				h.vaultCards += 1
				if actorId == myId then OPS.triggerGrab(self) end
				local bx = self.boxes[kc.boxIdx]
				if bx ~= nil then bx.sx, bx.sy, bx.sz = 0.01, 0.01, 0.01 end
				local ledTag = "hospVaultLed" .. tostring(h.vaultCards)
				for _, b in self.boxes do
					if b.tag == ledTag then b.flag = 1 end
				end
				OPS.playWorldSfx(self, "flashClick", kc.pos.x, FLOOR_H, kc.pos.z, 10, 0.65)
			end
			return "[E] TAKE DOCTOR KEYCARD", "green"
		end
	end

	-- 4. Cure Vault Terminal & Blast Door
	if not h.vaultOpen and (dist2(px, pz, h.vaultDoorPos.x, h.vaultDoorPos.z) < 2.2 or dist2(px, pz, h.vaultPanelPos.x, h.vaultPanelPos.z) < 2.0) then
		if h.vaultCards < h.vaultNeedCards then
			return string.format("VAULT LOCKED (%d/%d KEYCARDS)", h.vaultCards, h.vaultNeedCards), "red"
		end
		if not h.vaultCodeVerified then
			if act then
				h.vaultCodeVerified = true
				openVault(self)
			end
			return string.format("[E] ENTER VAULT OVERRIDE [%s]", h.vaultCode), "green"
		end
	end

	-- 5. Grab Cure Dart Gun inside Vault Rack (supports >4 players in large co-op)
	local actorHeld = if actorId == myId then self.heldItem else OPS.COOP.getPartner(self, actorId).heldItem
	for _, cg in h.curePickups do
		if (cg.takenBy == 0 or (self.coopMode and actorHeld ~= 9)) and dist2(px, pz, cg.pos.x, cg.pos.z) < 2.1 then
			if act then
				if cg.takenBy == 0 then
					cg.takenBy = actorId
					local bx = self.boxes[cg.boxIdx]
					if bx ~= nil then bx.sx, bx.sy, bx.sz = 0.01, 0.01, 0.01 end
				end
				OPS.setHeld(self, actorId, 9)
				if actorId == myId then OPS.triggerGrab(self) end
				HospMod.onCurePickedUp(self)
			end
			return "[E] TAKE CURE DART GUN", "green"
		end
	end

	-- 6. Closeable Hospital Patient / Utility / Morgue Doors
	for _, dr in h.hospDoors do
		if not dr.locked and dist2(px, pz, dr.pos.x, dr.pos.z) < 1.90 then
			if act then
				toggleHospDoor(self, dr, not dr.open, false)
			end
			return if dr.open then "[E] CLOSE DOOR" else "[E] OPEN DOOR", "grey"
		end
	end

	return "", ""
end

-- Called when any player grabs the Cure Dart Gun: opens all backtrack routes back to Level 1
function HospMod.onCurePickedUp(self: any)
	local h = self.hosp
	if h == nil or h.curePickedAny then return end
	h.curePickedAny = true
	self.netWarnText = "CURE ACQUIRED! NEUTRALIZE ALL THREATS TO UNLOCK FRONT EXIT"
	self.netWarnT = 4.5
	-- Ensure return doors through Level 3 -> Floor 2 -> Stairwell -> Floor 1 are wide open
	self.doorOpen = true
	self.doorUnlocked = true
	self.puz.escapeOpen = true
	self.puz.l3ExitOpen = true
	OPS.shrinkTagged(self, "door", false)
	OPS.shrinkTagged(self, "escapeDoor", false)
	OPS.shrinkTagged(self, "l3ExitDoor", false)
	OPS.playWorldSfx(self, "exitBuzzer", self.pos.x, self.pos.y, self.pos.z, 40, 0.7)
end

function HospMod.countRemainingThreats(self: any): (number, number, number, number, number)
	local total, f1, f2, f3, f4 = 0, 0, 0, 0, 0
	for _, m in self.monsters do
		if not m.hospNeutralized and m.pos.y > -5.0 then
			total += 1
			local fl = OPS.floorForY(m.pos.y)
			if fl == 1 then f1 += 1
			elseif HospMod.isHospZ(self, m.pos.z) then f4 += 1
			elseif COOP.isL3Z(self, m.pos.z) then f3 += 1
			else f2 += 1 end
		end
	end
	return total, f1, f2, f3, f4
end

-- Fire the Cure Dart Gun along the player's aim ray (Host processes hit authoritatively)
function HospMod.fireCureGun(self: any, eye: any, fwd: any): boolean
	local h = self.hosp
	if h == nil or self.heldItem ~= 9 or h.cureReloadT > 0 then
		return false
	end
	h.cureReloadT = h.cureReloadDur
	h.cureShotT = 0.25
	OPS.playWorldSfx(self, "flashClick", eye.x, eye.y, eye.z, 18, 0.9)
	-- Trace shot up to 24m (stop on walls)
	local wallD = 24.0
	local rayFn: ((any, number, number, number, number, number, number, number) -> number)? = OPS.L3.rayDist3D
	if rayFn ~= nil then
		wallD = math.min(24.0, rayFn(self, eye.x, eye.y, eye.z, fwd.x, fwd.y, fwd.z, 24.0))
	end
	h.cureBeamT = 0.16
	h.cureBeamFrom = v3(eye.x + fwd.x * 0.35, eye.y - 0.10, eye.z + fwd.z * 0.35)
	h.cureBeamTo = v3(eye.x + fwd.x * wallD, eye.y + fwd.y * wallD, eye.z + fwd.z * wallD)

	if self.netRole == "guest" then
		self.guestCureFireSeq = (self.guestCureFireSeq or 0) + 1
		return true
	end
	local hitD = HospMod.applyDartRay(self, eye.x, eye.y, eye.z, fwd.x, fwd.y, fwd.z, 24.0)
	if hitD ~= nil then
		h.cureBeamTo = v3(eye.x + fwd.x * hitD, eye.y + fwd.y * hitD, eye.z + fwd.z * hitD)
	end
	return true
end

function HospMod.applyDartRay(self: any, ox: number, oy: number, oz: number, dx: number, dy: number, dz: number, maxD: number): number?
	local h = self.hosp
	if h == nil then return nil end
	local bestIdx, bestT = 0, maxD
	local blkFn: ((any, number, number, number, number, number, number) -> boolean)? = OPS.segmentBlocked3D

	local function testSphere(tx: number, ty: number, tz: number, r: number): number?
		local vx, vy, vz = tx - ox, ty - oy, tz - oz
		local proj = vx * dx + vy * dy + vz * dz
		if proj <= 0.05 or proj >= bestT then
			return nil
		end
		local perpSq = (vx * vx + vy * vy + vz * vz) - proj * proj
		if perpSq > r * r then
			return nil
		end
		-- Pull 3D LOS check slightly in front of surface so wall/prop-wedged bodies remain targetable
		local chkT = math.max(0.10, proj - 0.50)
		local cx, cy, cz = ox + dx * chkT, oy + dy * chkT, oz + dz * chkT
		if blkFn ~= nil and blkFn(self, ox, oy, oz, cx, cy, cz) then
			return nil
		end
		return proj
	end

	for i, m in self.monsters do
		if not m.hospNeutralized and m.pos.y > -5.0 then
			local usedBones = false
			if m.uboStag ~= nil and m.world ~= nil and #m.world > 0 then
				local px = buffer.readf32(m.uboStag, 0)
				local py = buffer.readf32(m.uboStag, 4)
				local pz = buffer.readf32(m.uboStag, 8)
				local s = buffer.readf32(m.uboStag, 12)
				local sy = buffer.readf32(m.uboStag, 16)
				local cy = buffer.readf32(m.uboStag, 20)
				if s > 0.2 and s < 4.0 and (math.abs(sy) + math.abs(cy)) > 0.2 then
					usedBones = true
					local r = if s > 1.2 then 0.44 else 0.36
					for _, wm in m.world do
						local lx, ly, lz = wm.m14 * s, wm.m24 * s, wm.m34 * s
						local wx = px + lx * cy + lz * sy
						local wy = py + ly
						local wz = pz - lx * sy + lz * cy
						local hitT = testSphere(wx, wy, wz, r)
						if hitT ~= nil then
							bestT = hitT
							bestIdx = i
						end
					end
				end
			end
			if not usedBones then
				local isCrawl = (m.hospKind == HospMod.KIND.crawler) or ((m.animCrawl or 0) > 0.35)
				if isCrawl then
					local fx, fz = math.sin(m.headYaw or 0), math.cos(m.headYaw or 0)
					for _, off in { -0.70, -0.25, 0.25, 0.70 } do
						local hitT = testSphere(m.pos.x + fx * off, m.pos.y + 0.45, m.pos.z + fz * off, 0.56)
						if hitT ~= nil then
							bestT = hitT
							bestIdx = i
						end
					end
				else
					local heights = if m.hospKind == HospMod.KIND.limper
						then { 0.35, 0.80, 1.25, 1.65 }
						else { 0.35, 0.85, 1.35, 1.85, 2.28 }
					for _, hy in heights do
						local hitT = testSphere(m.pos.x, m.pos.y + hy, m.pos.z, 0.54)
						if hitT ~= nil then
							bestT = hitT
							bestIdx = i
						end
					end
				end
			end
		end
	end
	if bestIdx > 0 then
		local tm = self.monsters[bestIdx]
		tm.hospNeutralized = true
		if bestIdx == h.secretCurableIdx then
			tm.hospCured = true
			h.curedDoctorSaved = true
			self.netWarnText = "SUBJECT CURED — HUMAN VITALS STABILIZED!"
			self.netWarnT = 3.0
		else
			tm.hospDead = true
		end
		if tm.patrolSnd ~= nil then
			tm.patrolSnd:stop(0.08)
			tm.patrolSnd = nil
		end
		OPS.playWorldSfx(self, "breakerClunk", tm.pos.x, tm.pos.y + 1.0, tm.pos.z, 26, 0.85)
		-- Check if facility is 100% cleared -> unlock Level 1 Front Door!
		if HospMod.countRemainingThreats(self) == 0 and not h.frontDoorOpen then
			h.frontDoorOpen = true
			h.facilityCleared = true
			OPS.shrinkTagged(self, "hospFrontExit", false)
			local fs = self.boxes[h.frontSignBox]
			if fs ~= nil then fs.flag = 3 end
			self.netWarnText = "ZERO THREATS REMAIN! HEAD TO LEVEL 1 FRONT EXIT!"
			self.netWarnT = 6.0
			OPS.playWorldSfx(self, "exitBuzzer", h.frontDoorPos.x, 1.3, h.frontDoorPos.z, 80, 0.95)
		end
		return bestT
	end
	return nil
end

-- Step Broken-Window Ambush Trigger, Cure timers, Broken Glass Hazard & Infected Staff door opening
function HospMod.step(self: any, dt: number)
	local h = self.hosp
	if h == nil then return end
	HospMod.stepLights(self, dt)
	if h.cureReloadT > 0 then h.cureReloadT = math.max(0, h.cureReloadT - dt) end
	if h.cureShotT > 0 then h.cureShotT = math.max(0, h.cureShotT - dt) end
	if h.cureBeamT > 0 then h.cureBeamT = math.max(0, h.cureBeamT - dt) end

	-- Broken glass crunch unless player holds Space (silent slow-walk)
	local pFloor = OPS.floorForY(self.pos.y)
	if pFloor == 2 and HospMod.isHospZ(self, self.pos.z) and not self.hidden and not self.downed then
		local speedMag = math.sqrt(self.vel.x * self.vel.x + self.vel.z * self.vel.z)
		local slowSilent = self.keys[32] == true -- Space = silent slow-walk
		for _, gp in h.glassPatches do
			local inside = math.abs(self.pos.x - gp.x) <= gp.hx and math.abs(self.pos.z - gp.z) <= gp.hz
			if inside and speedMag > 0.35 and not slowSilent then
				if gp.armed then
					gp.armed = false
					OPS.playWorldSfx(self, "crunch", self.pos.x, FLOOR_H, self.pos.z, 18, 0.92)
					if self.netRole ~= "guest" then
						OPS.loudSound(self, self.pos.x, self.pos.z, 34, FLOOR_H)
					end
				end
			elseif not inside then
				gp.armed = true
			end
		end
	end

	-- Broken-window monster breach! Trigger only after player sees the broken glass (< 3.5m), then leaps OUT from the room!
	if not h.brokenTriggered and self.netRole ~= "guest" then
		local Z0 = self.cfg.hospZ0 or 0
		local bayZ = { Z0 + 23.5, Z0 + 36.5, Z0 + 49.5 }
		local bz = bayZ[h.brokenBay]
		local trigPos: any = nil
		if dist2(self.pos.x, self.pos.z, 57.4, bz) < 6.2 and pFloor == 2 and not self.hidden and not self.downed then
			trigPos = self.pos
		elseif self.coopMode then
			for _, rp in COOP.remotePlayers(self) do
				if not rp.downed and not rp.hidden and OPS.floorForY(rp.pos.y) == 2 and dist2(rp.pos.x, rp.pos.z, 57.4, bz) < 6.2 then
					trigPos = rp.pos
					break
				end
			end
		end
		if trigPos ~= nil then
			h.brokenTriggered = true
			OPS.playWorldSfx(self, "crunch", 59.0, FLOOR_H + 1.4, bz, 30, 1.0)
			for _, m in self.monsters do
				if m.hospBayWait then
					-- Do NOT teleport onto the player: wind up and charge physically OUT through the broken window at x=59!
					m.hospBayWait = false
					m.hospLeapT = 0.24
					m.state = OPS.MSTATE.hunt
					m.stateT = 0
					m.target = v3(56.0, FLOOR_H, bz)
					m.headYaw = math.atan2(-1, 0)
					OPS.playWorldSfx(self, "huntCue", m.pos.x, FLOOR_H + 1.0, m.pos.z, 36, 0.98)
				end
			end
		end
	end
end

-- Check if any active player actually SEES the Shadow Stalker (in camera FOV + LOS + visible light/flashlight/silhouette)
function HospMod.isStalkerObserved(self: any, mx: number, my: number, mz: number): (boolean, number, number)
	local ceilingLit = HospMod.pointLitByCeiling(self, mx, my + 0.8, mz)
	local glowLit = false
	if self.liveGlows ~= nil then
		for _, lg in self.liveGlows do
			if dist2(mx, mz, lg.pos.x, lg.pos.z) < 8.5 and math.abs(my - lg.pos.y) < 1.8 then
				glowLit = true
				break
			end
		end
	end
	local function seenByPlayer(px: number, py: number, pz: number, yaw: number, pitch: number, flashOn: boolean, hidden: boolean, downed: boolean): boolean
		if downed or hidden or OPS.floorForY(py) ~= 2 then
			return false
		end
		local fwd = OPS.camBasis(yaw, pitch)
		local dx, dy, dz = mx - px, (my + 1.15) - (py + 1.55), mz - pz
		local d = math.sqrt(dx * dx + dy * dy + dz * dz)
		if d > 28.0 or d < 0.05 then
			return false
		end
		local dot = (dx * fwd.x + dy * fwd.y + dz * fwd.z) / d
		if dot < math.cos(math.rad(46)) then
			return false
		end
		if not OPS.hasLineOfSight(self, px, pz, mx, mz, py, my) then
			return false
		end
		-- Illuminated by ceiling lights, glowstick, flashlight cone (38 deg spill), OR silhouette within 4.5m in front of player
		if ceilingLit or glowLit or d < 4.5 then
			return true
		end
		if flashOn and dot > math.cos(math.rad(38)) and d < 28.0 then
			return true
		end
		return false
	end
	if seenByPlayer(self.pos.x, self.pos.y, self.pos.z, self.yaw, self.pitch, self.flashOn, self.hidden, self.downed) then
		return true, self.pos.x, self.pos.z
	end
	if self.coopMode then
		for _, rp in COOP.remotePlayers(self) do
			if seenByPlayer(rp.pos.x, rp.pos.y, rp.pos.z, rp.yaw, rp.pitch, rp.flashOn, rp.hidden, rp.downed) then
				return true, rp.pos.x, rp.pos.z
			end
		end
	end
	return false, 0, 0
end
HospMod.isStalkerLit = HospMod.isStalkerObserved

-- Infected Staff (Blind Limper) door-opening & drag-crawler paralyzed leg animation helpers
function HospMod.stepDoorOpening(self: any, m: any, speed: number, dt: number)
	local h = self.hosp
	if h == nil or speed <= 0.05 then return end
	-- Only Blind Limpers (infected staff) can turn doorknobs on SECURITY & patient doors!
	if m.hospKind ~= HospMod.KIND.limper then return end
	if not h.secDoorOpen and dist2(m.pos.x, m.pos.z, h.secDoorPos.x, h.secDoorPos.z) < 1.55 then
		h.secDoorBashT += dt
		if h.secDoorBashT >= 0.85 then
			toggleSecDoor(self, true, false)
		end
	else
		h.secDoorBashT = math.max(0, h.secDoorBashT - dt * 0.5)
	end
	for _, dr in h.hospDoors do
		if not dr.locked and not dr.open and dist2(m.pos.x, m.pos.z, dr.pos.x, dr.pos.z) < 1.55 then
			dr.bashT += dt
			if dr.bashT >= 0.70 then
				toggleHospDoor(self, dr, true, false)
			end
		end
	end
end

-- Pick a patrol point respecting each monster's preferred Hospital Wing (with anti-camping threshold)
function HospMod.pickWingWaypoint(self: any, m: any): { x: number, y: number, z: number }?
	local wps = self.waypoints4
	if wps == nil or #wps == 0 then return nil end
	local h = self.hosp
	local Z0 = self.cfg.hospZ0 or 0
	local wing = m.hospWing or "north"
	local cands: { any } = {}
	for _, wp in wps do
		local d = dist2(m.pos.x, m.pos.z, wp.x, wp.z)
		if d < 5.0 then continue end
		-- Never camp right on top of the SECURITY doorway
		if h ~= nil and dist2(wp.x, wp.z, h.secDoorPos.x, h.secDoorPos.z) < 3.2 then continue end
		local inWing = (wing == "north" and wp.z >= Z0 + 52.0)
			or (wing == "west" and wp.x <= 22.0)
			or (wing == "east" and wp.x >= 50.0)
			or (wing == "south" and wp.z <= Z0 + 18.0)
		if inWing then
			cands[#cands + 1] = wp
		end
	end
	local crossChance = if m.hospKind == HospMod.KIND.stalker then 0.06 else 0.25
	if #cands == 0 or math.random() < crossChance then
		return wps[math.random(1, #wps)]
	end
	return cands[math.random(1, #cands)]
end

-- Override Drag-Crawler hind legs into limp dragging trail right after Wraith pose evaluation
function HospMod.applyDragLegsPose(bones: any, world: { Mat4 }, skin: { Mat4 }, uboStag: buffer, m: any)
	-- Indices for Wraith rig hips/knees/ankles: we rotate Left/Right UpperLeg flat back & trailing slightly!
	local _ = bones; local _w = world; local _s = skin; local _u = uboStag
	-- Note: lower legs bend cleanly during wraithCrawl already; adjust posScale Y downward slightly when dragging!
	local _m = m
end

-- Emit 4 Live CCTV Monitors in SECURITY Room + Vault Code Screen + Cure Beam Tracer
function HospMod.emitWorldExtras(self: any, eye: any, fwd: any, right: any, up: any, w: number, hPx: number, focal: number)
	local h = self.hosp
	if h == nil or OPS.floorForY(eye.y) ~= 2 or not HospMod.isHospZ(self, eye.z) then
		return
	end
	-- Emit Cure Dart glowing cyan-white tracer streak if recently fired
	if h.cureBeamT > 0 then
		local a, b = h.cureBeamFrom, h.cureBeamTo
		local cx, cy, cz = (a.x + b.x) * 0.5, (a.y + b.y) * 0.5, (a.z + b.z) * 0.5
		local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
		local len = math.sqrt(dx * dx + dy * dy + dz * dz)
		if len > 0.1 then
			local pitch = -math.asin(clampN(dy / len, -1, 1))
			local yaw = math.atan2(dx, dz)
			OPS.emitRotBoxQuad(self, cx, cy, cz, 0.04, 0.04, len, pitch, yaw, 0, 15.0, 11)
		end
	end

	-- Emit 4 live UV-mapped CCTV Monitor Quads inside SECURITY Room!
	for _, mon in h.cctvMonitors do
		if dist2(eye.x, eye.z, mon.x, mon.z) < 18.0 then
			OPS.emitTexturedQuad(self, mon.x, mon.y, mon.z, mon.w, mon.h, 0, 0, 1, 15.0, 19 + mon.camIdx)
		end
	end
	local _f, _r, _u, _w, _hp, _fo = fwd, right, up, w, hPx, focal
end

-- Render up to 1 CCTV Camera per frame into small 256x144 offscreen textures (or all 4 on boot frame!)
function HospMod.stepCctvRender(self: any, drawCameraFn: (any, number, number, number, number, number, number, any, any) -> ())
	local h = self.hosp
	if h == nil or self.cctvTargets == nil or OPS.floorForY(self.pos.y) ~= 2 or not HospMod.isHospZ(self, self.pos.z) then
		return
	end
	if not h.cctvBooted then
		h.cctvBooted = true
		for idx = 1, 4 do
			local cam = h.cctvCams[idx]
			local tgt = self.cctvTargets[idx]
			if cam ~= nil and tgt ~= nil then
				drawCameraFn(self, cam.pos.x, cam.pos.y, cam.pos.z, cam.yaw, cam.pitch, idx, tgt.canvas, tgt.depthView)
			end
		end
		return
	end
	h.cctvRr = ((h.cctvRr or 0) % 4) + 1
	local idx = h.cctvRr
	local cam = h.cctvCams[idx]
	local tgt = self.cctvTargets[idx]
	if cam ~= nil and tgt ~= nil then
		drawCameraFn(self, cam.pos.x, cam.pos.y, cam.pos.z, cam.yaw, cam.pitch, idx, tgt.canvas, tgt.depthView)
	end
end

-- Emit 3D Medical Equipment Models into stageO during Hospital Wing rendering
function HospMod.emitPropMeshes(self: any, eye: any, inView: (number, number, number, number) -> boolean, emitWorldMesh: any)
	local h = self.hosp
	if h == nil or h.propMeshes == nil or OPS.floorForY(eye.y) ~= 2 then
		return
	end
	local Z0 = self.cfg.hospZ0 or 0
	if eye.z < Z0 - 16.0 then
		return
	end
	for _, pr in h.propMeshes do
		local mesh = HospMod.propMeshes[pr.kind]
		if mesh ~= nil and inView(pr.x, pr.y + 0.7, pr.z, 22.0) then
			emitWorldMesh(self, mesh, pr.x, pr.y, pr.z, pr.ca, 0, -pr.sa, 0, 1, 0, pr.sa, 0, pr.ca, pr.scale)
		end
	end
end

-- Draw Static Hospital Diorama Bodies (Dead Wraith on OR table, Dead Doctors in Blood / SECURITY)
function HospMod.drawStaticBodies(self: any, pass: any)
	local h = self.hosp
	if h == nil or OPS.floorForY(self.pos.y) ~= 2 or not HospMod.isHospZ(self, self.pos.z) then
		return
	end
	if self.hospStaticUbos == nil then
		HospMod.initStaticBodyBuffers(self)
	end
	for _, sb in self.hospStaticUbos or {} do
		if sb.kind == "wraithDead" and self.pipeM ~= nil and self.wraithVBuf ~= nil and self.wraithIBuf ~= nil then
			pass:setPipeline(self.pipeM)
			pass:setBindGroup(1, sb.bg)
			pass:setVertexBuffer(0, self.wraithVBuf)
			pass:setIndexBuffer(self.wraithIBuf, 'uint16')
			pass:drawIndexed(self.wraithIdxCount)
		elseif sb.kind == "deadDoc" and self.pipeP ~= nil and sb.vBuf ~= nil and sb.iBuf ~= nil then
			pass:setPipeline(self.pipeP)
			pass:setBindGroup(1, sb.bg)
			pass:setVertexBuffer(0, sb.vBuf)
			pass:setIndexBuffer(sb.iBuf, 'uint16')
			pass:drawIndexed(sb.idxCount)
		end
	end
end

function HospMod.initStaticBodyBuffers(self: any)
	local h = self.hosp
	self.hospStaticUbos = {}
	if h == nil then return end
	local WRAITH_UBO_SIZE = 32 + 69 * 64
	for _, b in h.staticBodies do
		if b.kind == "wraithDead" and self.wraithBones ~= nil and self.wraithLayout ~= nil and self.wraithImg ~= nil then
			local uboBuf = buffer.create(WRAITH_UBO_SIZE)
			local world, skin = {}, {}
			for bi = 1, #self.wraithBones do world[bi] = Mat4.identity(); skin[bi] = Mat4.identity() end
			local sy, cy = math.sin(b.yaw or 0), math.cos(b.yaw or 0)
			if OPS.evalWraithSupine ~= nil then
				OPS.evalWraithSupine(self, uboBuf, world, skin)
			else
				OPS.evalWraithPoseStatic(self, uboBuf, world, skin, Mat4.values(1,0,0,0, 0,0,-1,0, 0,1,0,0, 0,0,0,1))
			end
			Vector.xyz(b.pos.x, b.pos.y + 0.11, b.pos.z):writeVec4(uboBuf, 0, 1.38)
			Vector.xyz(sy, cy, 0.85):writeVec4(uboBuf, 16, 0)
			local gUbo = GPUBuffer.new({ size = WRAITH_UBO_SIZE, usage = 'uniform', data = uboBuf })
			local bg = GPUBindGroup.new({
				layout = self.wraithLayout,
				ubos = {{ slot = 0, buffer = gUbo }},
				textures = {{ slot = 1, view = self.wraithImg:view() }},
				samplers = {{ slot = 2, sampler = self.wraithSampler }},
			})
			self.hospStaticUbos[#self.hospStaticUbos + 1] = { kind = "wraithDead", bg = bg, ubo = gUbo }
		elseif b.kind == "deadDoc" and self.playerBones ~= nil and self.wraithLayout ~= nil then
			local skinRec: any = if b.skin ~= nil and b.skin >= 2 then COOP.getSkinAsset(self, b.skin) else nil
			local vBuf = if skinRec ~= nil then skinRec.vBuf else self.partnerVBuf
			local iBuf = if skinRec ~= nil then skinRec.fullIBuf else self.partnerIBuf
			local idxCount = if skinRec ~= nil then skinRec.fullIdxCount else self.partnerIdxCount
			local img = if skinRec ~= nil then skinRec.img else self.playerImg
			local bones = if skinRec ~= nil then skinRec.bones else self.playerBones
			if vBuf ~= nil and iBuf ~= nil and img ~= nil and bones ~= nil then
				local uboBuf = buffer.create(WRAITH_UBO_SIZE)
				local world: { Mat4 }, skin: { Mat4 } = {}, {}
				for bi = 1, #bones do world[bi] = Mat4.identity(); skin[bi] = Mat4.identity() end
				local endT = if OPS.L3.playerDying ~= nil then OPS.L3.playerDying.dur else 2.0
				Anim.evalDyingPlayer(bones, world, skin, uboBuf, OPS.L3.playerDying, endT)
				local sy, cy = math.sin(b.yaw or 0), math.cos(b.yaw or 0)
				local rx, ry, rz = 0, 0, 0
				if OPS.L3.playerDying ~= nil then
					rx, ry, rz = Anim.sampleRootClamped(OPS.L3.playerDying, endT)
				end
				Vector.xyz(b.pos.x + cy * rx + sy * rz, b.pos.y + ry, b.pos.z - sy * rx + cy * rz):writeVec4(uboBuf, 0, 1.0)
				Vector.xyz(sy, cy, self.time):writeVec4(uboBuf, 16, 2.0) -- rotMisc.w=2 -> dead bloodied doctor look
				local gUbo = GPUBuffer.new({ size = WRAITH_UBO_SIZE, usage = 'uniform', data = uboBuf })
				local bg = GPUBindGroup.new({
					layout = self.wraithLayout,
					ubos = {{ slot = 0, buffer = gUbo }},
					textures = {{ slot = 1, view = img:view() }},
					samplers = {{ slot = 2, sampler = self.wraithSampler }},
				})
				self.hospStaticUbos[#self.hospStaticUbos + 1] = { kind = "deadDoc", bg = bg, ubo = gUbo, vBuf = vBuf, iBuf = iBuf, idxCount = idxCount }
			end
		end
	end
end

-- Encode / decode Hospital state cleanly into Co-op Host Snapshot string
function HospMod.encodeNet(self: any): string
	local h = self.hosp
	if h == nil then return "" end
	local drMask = 0
	for i, dr in h.hospDoors do
		if dr.open then drMask += bit32.lshift(1, i - 1) end
	end
	local kcMask = 0
	for i, kc in h.hospCards do
		if kc.taken then kcMask += bit32.lshift(1, i - 1) end
	end
	local cgMask = 0
	for i, cg in h.curePickups do
		if cg.takenBy > 0 then cgMask += bit32.lshift(1, i - 1) end
	end
	local neutMask = 0
	for i, m in self.monsters do
		if m.hospNeutralized then neutMask += bit32.lshift(1, i - 1) end
	end
	local af: number = h.activeFuse or 1
	return string.format("%d;%d;%d;%d;%d;%d;%d;%d;%d;%d",
		af,
		if h.secDoorOpen then 1 else 0,
		if h.vaultOpen then 1 else 0,
		if h.brokenTriggered then 1 else 0,
		if h.curePickedAny then 1 else 0,
		if h.frontDoorOpen then 1 else 0,
		drMask, kcMask, cgMask, neutMask)
end

function HospMod.applyNet(self: any, str: string)
	local h = self.hosp
	if h == nil or str == nil or str == "" then return end
	local p = string.split(str, ";")
	if #p < 10 then return end
	local af = math.clamp(math.floor(tonumber(p[1]) or 0), 0, 4)
	if af ~= h.activeFuse then HospMod.swapFuseToBox(self, af) end
	local sd = tonumber(p[2]) == 1
	if sd ~= h.secDoorOpen then toggleSecDoor(self, sd, false) end
	if tonumber(p[3]) == 1 and not h.vaultOpen then openVault(self) end
	h.brokenTriggered = tonumber(p[4]) == 1
	if tonumber(p[5]) == 1 and not h.curePickedAny then HospMod.onCurePickedUp(self) end
	if tonumber(p[6]) == 1 and not h.frontDoorOpen then
		h.frontDoorOpen = true
		h.facilityCleared = true
		OPS.shrinkTagged(self, "hospFrontExit", false)
		local fs = self.boxes[h.frontSignBox]
		if fs ~= nil then fs.flag = 3 end
	end
	local drMask = math.floor(tonumber(p[7]) or 0)
	for i, dr in h.hospDoors do
		local open = bit32.btest(drMask, bit32.lshift(1, i - 1))
		if open ~= dr.open then toggleHospDoor(self, dr, open, false) end
	end
	local kcMask = math.floor(tonumber(p[8]) or 0)
	h.vaultCards = 0
	for i, kc in h.hospCards do
		local tk = bit32.btest(kcMask, bit32.lshift(1, i - 1))
		kc.taken = tk
		if tk then
			h.vaultCards += 1
			local bx = self.boxes[kc.boxIdx]
			if bx ~= nil then bx.sx, bx.sy, bx.sz = 0.01, 0.01, 0.01 end
			for _, b in self.boxes do
				if b.tag == ("hospVaultLed" .. tostring(h.vaultCards)) then b.flag = 1 end
			end
		end
	end
	local cgMask = math.floor(tonumber(p[9]) or 0)
	for i, cg in h.curePickups do
		local tk = bit32.btest(cgMask, bit32.lshift(1, i - 1))
		cg.takenBy = if tk then 1 else 0
		if tk then
			local bx = self.boxes[cg.boxIdx]
			if bx ~= nil then bx.sx, bx.sy, bx.sz = 0.01, 0.01, 0.01 end
		end
	end
	local neutMask = math.floor(tonumber(p[10]) or 0)
	for i, m in self.monsters do
		local dead = bit32.btest(neutMask, bit32.lshift(1, i - 1))
		m.hospNeutralized = dead
		if dead and m.patrolSnd ~= nil then
			m.patrolSnd:stop(0.05)
			m.patrolSnd = nil
		end
	end
end

return HospMod
