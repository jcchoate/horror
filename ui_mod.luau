-- HUD, Lobby/Menu, Jumpscare/Death, Victory & Pause UI screens

local UiMod: any = {}
local OPS: any = {}

function UiMod.bind(ops: any)
    OPS = ops
end

local function v3(x: number, y: number, z: number): { x: number, y: number, z: number }
    return { x = x, y = y, z = z }
end

function UiMod.drawPlay(self: any, renderer: Renderer)
    local drawScene, dist2, rect = OPS.drawScene, OPS.dist2, OPS.rect
    local escapeLocksCleared, interactOrPrompt = OPS.escapeLocksCleared, OPS.interactOrPrompt
    local makeText, drawTextLeft, drawTextCentered, drawTextRight, clampN = OPS.makeText, OPS.drawTextLeft, OPS.drawTextCentered, OPS.drawTextRight, OPS.clampN
    drawScene(self, renderer)
    local w, h = self.size.x, self.size.y
    local dy = math.abs(self.mpos.y - self.pos.y)
    local pd = dist2(self.mpos.x, self.mpos.z, self.pos.x, self.pos.z) + dy * 1.4

    -- 2D flashlight pool fallback when the GPU scene is unavailable
    if self.canvas == nil and self.flashOn and not self.hidden then
        local flick = 0.92 + 0.08 * math.sin(self.time * 29) + 0.05 * math.sin(self.time * 7.1)
        local R = h * 0.55 * flick
        self.darkPaint.gradientTransform = Mat2D.withTranslation(w * 0.5, h * 0.62) * Mat2D.withScale(R, R * 0.85)
        rect(self.poolRect, -8, -8, w + 16, h + 16)
        renderer:modulateOpacity(0.8 * flick)
        renderer:drawPath(self.poolRect, self.darkPaint)
        renderer:modulateOpacity(1)
    end

    -- hidden: under-bench subtle top overhang shadow (lockers use real 3D hinged doors with slats)
    if self.hidden then
        local cl = self.closets[self.hiddenSlot]
        if cl ~= nil and cl.kind == "bench" then
            renderer:save()
            rect(self.dimRect, 0, 0, w, h * 0.16)
            renderer:modulateOpacity(0.75)
            renderer:drawPath(self.dimRect, self.overlay)
            renderer:restore()
            renderer:save()
            renderer:modulateOpacity(0.28)
            rect(self.dimRect, 0, 0, w, h)
            renderer:drawPath(self.dimRect, self.overlay)
            renderer:restore()
        end
    end

    -- dynamic crosshair with live noise ring + monster detection brackets
    local cx, cy = w * 0.5, h * 0.5
    local noise = clampN(self.crossNoise or 0, 0, 1)
    local alert = self.crossAlert or 0
    local dotCol = if alert >= 2 then Color.rgb(230, 62, 48)
        elseif alert == 1 then Color.rgb(235, 185, 82)
        else Color.rgb(175, 173, 165)
    local ringCol = if alert >= 2 then Color.rgb(230, 62, 48)
        elseif noise > 0.65 then Color.rgb(245, 138, 60)
        elseif noise > 0.20 or alert == 1 then Color.rgb(230, 188, 92)
        else Color.rgb(140, 138, 132)
    self.dotPaint.color = dotCol
    renderer:save()
    local dotR = if alert >= 2 then 2.0 else 1.5
    rect(self.crossRect, cx - dotR, cy - dotR, dotR * 2, dotR * 2)
    renderer:modulateOpacity(if alert >= 2 then (0.70 + 0.30 * math.sin(self.time * 12)) else 0.78)
    renderer:drawPath(self.crossRect, self.dotPaint)
    if noise > 0.04 or alert > 0 then
        local pulseGap = if alert >= 2 then (2.5 * math.sin(self.time * 11)) else 0
        local gap = clampN(5.5 + noise * 20.0 + pulseGap, 4, 30)
        local tLen = 4.0 + noise * 3.5 + (if alert > 0 then 2.0 else 0)
        self.dotPaint.color = ringCol
        renderer:modulateOpacity(clampN(0.32 + noise * 0.58 + (if alert > 0 then 0.35 else 0), 0.25, 0.95))
        rect(self.crossRect, cx - gap - tLen, cy - 1, tLen, 2)
        renderer:drawPath(self.crossRect, self.dotPaint)
        rect(self.crossRect, cx + gap, cy - 1, tLen, 2)
        renderer:drawPath(self.crossRect, self.dotPaint)
        rect(self.crossRect, cx - 1, cy - gap - tLen, 2, tLen)
        renderer:drawPath(self.crossRect, self.dotPaint)
        rect(self.crossRect, cx - 1, cy + gap, 2, tLen)
        renderer:drawPath(self.crossRect, self.dotPaint)
    end
    self.dotPaint.color = Color.rgb(160, 158, 150)
    renderer:restore()

    -- objective tracker, top-left (breakers downstairs -> escape locks -> Level 3 keycards)
    if self.puz.escapeOpen then
        local goal = self.cfg.keycardGoal
        local kcStr = if self.puz.l3ExitOpen then "SOUTH EXIT UNLOCKED — ENTER AIRLOCK"
            elseif self.keycardsHeld >= goal then string.format("KEYCARDS %d/%d  ->  UNLOCK SOUTH EXIT", goal, goal)
            else string.format("KEYCARDS %d/%d", self.keycardsHeld, goal)
        if kcStr ~= self.tKeycardKey then
            local kCol = if self.keycardsHeld >= goal then Color.rgb(120, 220, 120) else Color.rgb(170, 168, 158)
            self.tKeycardText = makeText(self, kcStr, 26, kCol)
            self.tKeycardKey = kcStr
        end
        drawTextLeft(self.tKeycardText, renderer, 26, 20)
    elseif self.doorOpen then
        local locks = escapeLocksCleared(self)
        drawTextLeft(self.tEscapeLocks[locks + 1], renderer, 26, 20)
    else
        local bIdx = clampN(self.breakersOn + 1, 1, #self.tBreakers)
        if self.cfg.coop then
            local bStr = if self.breakersOn >= self.cfg.breakerGoal
                then "BREAKERS 6/6 — FLIP STAIR OVERRIDES"
                else string.format("BREAKERS %d/%d", self.breakersOn, self.cfg.breakerGoal)
            if bStr ~= self.tKeycardKey then
                local bCol = if self.breakersOn >= self.cfg.breakerGoal then Color.rgb(120, 220, 120) else Color.rgb(170, 168, 158)
                self.tKeycardText = makeText(self, bStr, 26, bCol)
                self.tKeycardKey = bStr
            end
            drawTextLeft(self.tKeycardText, renderer, 26, 20)
        else
            drawTextLeft(self.tBreakers[bIdx], renderer, 26, 20)
        end
    end
    if self.devMode then
        drawTextLeft(self.tDev, renderer, 26, 52)
    end
    if self.netWarnT > 0 and self.netWarnText ~= "" then
        if self.netWarnText ~= self.tWarnKey then
            self.tWarn = makeText(self, self.netWarnText, 24, Color.rgb(235, 110, 90))
            self.tWarnKey = self.netWarnText
        end
        renderer:modulateOpacity(clampN(self.netWarnT / 0.6, 0, 1))
        drawTextCentered(self.tWarn, renderer, w / 2, 58)
        renderer:modulateOpacity(1)
    end
    if self.cpNoticeT > 0 then
        local a = clampN(self.cpNoticeT / 0.8, 0, 1)
        renderer:modulateOpacity(a)
        drawTextCentered(self.tCpNotice, renderer, w / 2, 26)
        renderer:modulateOpacity(1)
    end

    -- dynamic interaction [E] + dedicated cover [C] prompts, lower centre
    if (self.actKind or "") == "" then
        local pStr, pTone = interactOrPrompt(self, false)
        local hStr, hTone = "", ""
        if not self.hidden then
            hStr, hTone = OPS.hideOrPrompt(self, OPS.myId(self), self.pos.x, self.pos.y, self.pos.z, false)
        end
        if pStr ~= "" then
            local cacheKey = pStr .. "|" .. pTone
            if cacheKey ~= self.tDynPromptKey then
                local col = if pTone == "green" then Color.rgb(120, 220, 120)
                    elseif pTone == "red" then Color.rgb(200, 60, 45)
                    else Color.rgb(190, 188, 178)
                self.tDynPrompt = makeText(self, pStr, 26, col)
                self.tDynPromptKey = cacheKey
            end
            drawTextCentered(self.tDynPrompt, renderer, w / 2, h - 60)
        end
        if hStr ~= "" then
            local hCol = if hTone == "red" then Color.rgb(200, 60, 45) else Color.rgb(190, 188, 178)
            local hy = if pStr ~= "" then h - 94 else h - 60
            drawTextCentered(makeText(self, hStr, 24, hCol), renderer, w / 2, hy)
        end
    end

    -- 1-hand held item + glowsticks readout, bottom-right
    local heldName = if self.heldItem > 0 and self.items[self.heldItem] ~= nil then self.items[self.heldItem].name else "EMPTY"
    local handStr = "HAND: " .. heldName
    if handStr ~= self.tHandKey then
        local hCol = if self.heldItem > 0 then Color.rgb(235, 210, 130) else Color.rgb(120, 118, 110)
        self.tHandText = makeText(self, handStr, 24, hCol)
        self.tHandKey = handStr
    end
    local showGlowHud = self.glowSticks > 0 or self.glowHolding
    local handBaseY = if self.heldItem > 0 then h - 62 else h - 42
    if showGlowHud then
        local glowStr = if self.glowHolding
            then string.format("GLOWSTICK READY (%d LEFT) [RMB / R THROW]", self.glowSticks)
            else string.format("GLOWSTICKS: %d  [RMB / R]", self.glowSticks)
        if glowStr ~= self.tGlowKey then
            local gCol = if self.glowHolding then Color.rgb(110, 245, 145) else Color.rgb(145, 205, 160)
            self.tGlowText = makeText(self, glowStr, 22, gCol)
            self.tGlowKey = glowStr
        end
        drawTextRight(self.tGlowText, renderer, w - 26, handBaseY - 28)
    end
    drawTextRight(self.tHandText, renderer, w - 26, handBaseY)
    if self.heldItem > 0 then
        drawTextRight(self.tDropHint, renderer, w - 26, h - 36)
    end

    -- stamina bar: only appears when it matters
    if self.sprinting or self.stamina < 99 then
        rect(self.barBgRect, 26, h - 44, 220, 10)
        renderer:drawPath(self.barBgRect, self.barBg)
        rect(self.barFgRect, 28, h - 42, 216 * (self.stamina / 100), 6)
        renderer:drawPath(self.barFgRect, self.barFg)
    end

    -- heartbeat vignette + directional edge pulse when it is close
    if self.downed then
        local pulse = 0.25 + 0.14 * math.sin(self.time * 3.2)
        local R = math.max(w, h) * 0.80
        self.vign2.gradientTransform = Mat2D.withTranslation(w / 2, h / 2) * Mat2D.withScale(R, R)
        renderer:save()
        rect(self.vign2Rect, -8, -8, w + 16, h + 16)
        renderer:modulateOpacity(pulse)
        renderer:drawPath(self.vign2Rect, self.vign2)
        renderer:restore()
        renderer:save()
        rect(self.blackRect, w * 0.5 - 320, h * 0.37, 640, 175)
        renderer:modulateOpacity(0.62)
        renderer:drawPath(self.blackRect, self.overlay)
        renderer:restore()
        drawTextCentered(makeText(self, "YOU ARE DOWNED", 46, Color.rgb(235, 76, 62)), renderer, w * 0.5, h * 0.42)
        drawTextCentered(makeText(self, "WAIT FOR A TEAMMATE TO FIND YOU & PRESS [E]", 24, Color.rgb(235, 228, 212)), renderer, w * 0.5, h * 0.51)
        local alive = OPS.countAlivePlayers(self)
        drawTextCentered(makeText(self, "TEAMMATES ALIVE: " .. tostring(alive), 22, Color.rgb(155, 225, 165)), renderer, w * 0.5, h * 0.57)
    elseif self.coopMode and (self.netWarnT or 0) <= 0 and OPS.countAlivePlayers(self) < OPS.netCount(self) then
        local downCnt = OPS.netCount(self) - OPS.countAlivePlayers(self)
        local dLabel = if downCnt == 1 then "1 TEAMMATE DOWN — FIND & PRESS [E] TO REVIVE" else string.format("%d TEAMMATES DOWN — FIND & PRESS [E] TO REVIVE", downCnt)
        drawTextCentered(makeText(self, dLabel, 22, Color.rgb(235, 130, 95)), renderer, w * 0.5, 58)
    end
    if pd < 10 and not self.hidden and not self.downed then
        local fear = 1 - pd / 10
        local pulse = (0.5 + 0.5 * math.sin(self.time * (2 + 7 * fear))) * fear
        local R = math.max(w, h) * 0.75
        self.vign.gradientTransform = Mat2D.withTranslation(w / 2, h / 2) * Mat2D.withScale(R, R)
        rect(self.vignRect, -8, -8, w + 16, h + 16)
        renderer:modulateOpacity(clampN(pulse * 0.9, 0, 1))
        renderer:drawPath(self.vignRect, self.vign)
        -- which edge should the pulse come from? (behind the camera-relative)
        local ang = math.atan2(self.mpos.x - self.pos.x, self.mpos.z - self.pos.z) - self.yaw
        local ex = math.sin(ang) * w * 0.5
        local ey = math.cos(ang) * h * 0.5
        self.vign2.gradientTransform = Mat2D.withTranslation(w / 2 + ex, h / 2 + ey) * Mat2D.withScale(R, R)
        rect(self.vign2Rect, -8, -8, w + 16, h + 16)
        renderer:modulateOpacity(clampN(pulse * 0.6, 0, 1))
        renderer:drawPath(self.vign2Rect, self.vign2)
        renderer:modulateOpacity(1)
    end
end

local btnIdleFill = Paint.with({ color = Color.rgba(22, 24, 28, 232), style = 'fill' })
local btnHoverFill = Paint.with({ color = Color.rgba(46, 48, 54, 245), style = 'fill' })
local btnGreenFill = Paint.with({ color = Color.rgba(26, 48, 30, 238), style = 'fill' })
local btnRedFill = Paint.with({ color = Color.rgba(62, 18, 18, 240), style = 'fill' })
local btnBorderIdle = Paint.with({ color = Color.rgb(92, 90, 84), style = 'fill' })
local btnBorderHover = Paint.with({ color = Color.rgb(225, 210, 155), style = 'fill' })
local btnBorderGreen = Paint.with({ color = Color.rgb(120, 220, 120), style = 'fill' })
local btnBorderRed = Paint.with({ color = Color.rgb(210, 65, 52), style = 'fill' })
local sliderTrackFill = Paint.with({ color = Color.rgba(34, 36, 42, 245), style = 'fill' })
local sliderValFill = Paint.with({ color = Color.rgb(195, 178, 125), style = 'fill' })
local sliderKnobFill = Paint.with({ color = Color.rgb(235, 226, 195), style = 'fill' })

export type MenuBtn = {
    id: string,
    label: string,
    x: number,
    y: number,
    w: number,
    h: number,
    enabled: boolean,
    ready: boolean,
    danger: boolean?,
}

export type UiSlider = {
    id: string,
    label: string,
    x: number,
    y: number,
    w: number,
    h: number,
    norm: number,
    valText: string,
}

local function settingsOpen(self: any): boolean
    local P = OPS.PHASE
    return (self.phase == P.menu and self.menuSub == "settings")
        or (self.phase == P.paused and self.pauseSub == "settings")
end

function UiMod.sliders(self: any): { UiSlider }
    if not settingsOpen(self) then
        return {}
    end
    local w, h = self.size.x, self.size.y
    local clampN = OPS.clampN
    local sw, sh = 340, 12
    local sx = w * 0.5 - 60
    local sensNorm = clampN(((self.sensMult or 1.0) - 0.40) / 1.80, 0, 1)
    local volNorm = clampN(self.masterVol or 1.0, 0, 1)
    local briNorm = clampN(((self.brightness or 1.0) - 0.60) / 1.05, 0, 1)
    return {
        { id = "sens", label = "MOUSE SENSITIVITY", x = sx, y = h * 0.37, w = sw, h = sh, norm = sensNorm,
          valText = string.format("%.2fx", self.sensMult or 1.0) },
        { id = "vol",  label = "MASTER VOLUME",     x = sx, y = h * 0.46, w = sw, h = sh, norm = volNorm,
          valText = string.format("%d%%", math.floor((self.masterVol or 1.0) * 100 + 0.5)) },
        { id = "bri",  label = "BRIGHTNESS",        x = sx, y = h * 0.55, w = sw, h = sh, norm = briNorm,
          valText = string.format("%.2fx", self.brightness or 1.0) },
    }
end

function UiMod.applySliderX(self: any, id: string, px: number)
    for _, s in UiMod.sliders(self) do
        if s.id == id then
            local t = OPS.clampN((px - s.x) / s.w, 0, 1)
            if id == "sens" then
                self.sensMult = 0.40 + t * 1.80
            elseif id == "vol" then
                self.masterVol = t
            elseif id == "bri" then
                self.brightness = 0.60 + t * 1.05
            end
            return
        end
    end
end

function UiMod.hitSlider(self: any, x: number, y: number): UiSlider?
    for _, s in UiMod.sliders(self) do
        if x >= s.x - 14 and x <= s.x + s.w + 14 and y >= s.y - 16 and y <= s.y + s.h + 16 then
            return s
        end
    end
    return nil
end

function UiMod.menuButtons(self: any): { MenuBtn }
    local w, h = self.size.x, self.size.y
    local P = OPS.PHASE
    if self.phase == P.paused then
        if self.pauseSub == "settings" then
            local invLabel = "INVERT Y-AXIS: " .. (if self.invertY then "ON" else "OFF")
            return {
                { id = "invert_y", label = invLabel, x = w * 0.5 - 150, y = h * 0.64, w = 300, h = 44, enabled = true, ready = self.invertY == true, danger = false },
                { id = "sub_back", label = "BACK",   x = w * 0.5 - 110, y = h * 0.76, w = 220, h = 48, enabled = true, ready = false, danger = false },
            }
        elseif self.pauseSub == "controls" then
            return {
                { id = "sub_back", label = "BACK", x = w * 0.5 - 110, y = h * 0.80, w = 220, h = 48, enabled = true, ready = false, danger = false },
            }
        else
            local bw, bh = 290, 44
            local bx = w * 0.5 - bw * 0.5
            local sy = h * 0.34
            local canRestart = self.netRole ~= "guest"
            local rLabel = if self.checkpointLevel >= 2 and not self.nightmare then "RESTART CHECKPOINT" else "RESTART RUN"
            return {
                { id = "resume",     label = "RESUME",     x = bx, y = sy,           w = bw, h = bh, enabled = true,       ready = true,  danger = false },
                { id = "controls",   label = "CONTROLS",   x = bx, y = sy + 54,      w = bw, h = bh, enabled = true,       ready = false, danger = false },
                { id = "settings",   label = "SETTINGS",   x = bx, y = sy + 108,     w = bw, h = bh, enabled = true,       ready = false, danger = false },
                { id = "restart_cp", label = rLabel,       x = bx, y = sy + 162,     w = bw, h = bh, enabled = canRestart, ready = false, danger = false },
                { id = "quit_title", label = "QUIT TO TITLE", x = bx, y = sy + 216,  w = bw, h = bh, enabled = true,       ready = false, danger = true },
            }
        end
    end
    if self.menuSub == "settings" then
        local invLabel = "INVERT Y-AXIS: " .. (if self.invertY then "ON" else "OFF")
        return {
            { id = "invert_y", label = invLabel, x = w * 0.5 - 150, y = h * 0.64, w = 300, h = 44, enabled = true, ready = self.invertY == true, danger = false },
            { id = "sub_back", label = "BACK",   x = w * 0.5 - 110, y = h * 0.76, w = 220, h = 48, enabled = true, ready = false, danger = false },
        }
    end
    if self.lobbySub == "root" then
        local bw, bh, gap = 228, 52, 28
        local sx = w * 0.5 - (bw * 3 + gap * 2) * 0.5
        local by = h * 0.71 - bh * 0.5
        local modeLabel = if self.nightmare then "MODE: NIGHTMARE" else "MODE: NORMAL"
        return {
            { id = "solo",      label = "SOLO",          x = sx,                  y = by,      w = bw,  h = bh, enabled = true, ready = false, danger = false },
            { id = "host",      label = "HOST CO-OP",    x = sx + bw + gap,      y = by,      w = bw,  h = bh, enabled = true, ready = false, danger = false },
            { id = "join",      label = "JOIN CO-OP",    x = sx + (bw + gap) * 2, y = by,      w = bw,  h = bh, enabled = true, ready = false, danger = false },
            { id = "nightmare", label = modeLabel,       x = w * 0.5 - 265,       y = by + 68, w = 270, h = 46, enabled = true, ready = false, danger = self.nightmare == true },
            { id = "settings",  label = "SETTINGS",      x = w * 0.5 + 25,        y = by + 68, w = 230, h = 46, enabled = true, ready = false, danger = false },
        }
    elseif self.lobbySub == "host" then
        local canStart = self.netStatus == "connected" or self.devMode
        local cy = h * 0.49 - 21
        local by = h * 0.73 - 24
        return {
            { id = "copy",  label = "COPY CODE",   x = w * 0.5 + 110, y = cy, w = 152, h = 42, enabled = true,     ready = false, danger = false },
            { id = "back",  label = "BACK",        x = w * 0.5 - 220, y = by, w = 185, h = 48, enabled = true,     ready = false, danger = false },
            { id = "start", label = "START CO-OP", x = w * 0.5 + 25,  y = by, w = 215, h = 48, enabled = canStart, ready = canStart, danger = false },
        }
    else
        local canConn = #self.joinInput >= 4
        local by = h * 0.73 - 24
        return {
            { id = "back",    label = "BACK",    x = w * 0.5 - 215, y = by, w = 185, h = 48, enabled = true,    ready = false, danger = false },
            { id = "connect", label = "CONNECT", x = w * 0.5 + 20,  y = by, w = 215, h = 48, enabled = canConn, ready = canConn, danger = false },
        }
    end
end

function UiMod.hitMenuButton(self: any, x: number, y: number): MenuBtn?
    for _, b in UiMod.menuButtons(self) do
        if b.enabled and x >= b.x and x <= b.x + b.w and y >= b.y and y <= b.y + b.h then
            return b
        end
    end
    return nil
end

function UiMod.hitUiId(self: any, x: number, y: number): string
    local hs = UiMod.hitSlider(self, x, y)
    if hs ~= nil then return hs.id end
    local hb = UiMod.hitMenuButton(self, x, y)
    if hb ~= nil then return hb.id end
    return ""
end

local function drawMenuButtons(self: any, renderer: Renderer)
    local rect, makeText, drawTextCentered = OPS.rect, OPS.makeText, OPS.drawTextCentered
    for _, b in UiMod.menuButtons(self) do
        local hov = b.enabled and self.menuHoverId == b.id
        local borderPaint = if hov then btnBorderHover
            elseif b.danger then btnBorderRed
            elseif b.ready then btnBorderGreen
            else btnBorderIdle
        local fillPaint = if b.danger then btnRedFill
            elseif b.ready then btnGreenFill
            elseif hov then btnHoverFill
            else btnIdleFill
        rect(self.rect, b.x, b.y, b.w, b.h)
        renderer:drawPath(self.rect, borderPaint)
        rect(self.rect, b.x + 2, b.y + 2, b.w - 4, b.h - 4)
        renderer:drawPath(self.rect, fillPaint)
        local tCol = if not b.enabled then Color.rgb(100, 98, 92)
            elseif hov then Color.rgb(245, 232, 185)
            elseif b.danger then Color.rgb(240, 145, 130)
            elseif b.ready then Color.rgb(120, 220, 120)
            else Color.rgb(218, 212, 194)
        local fontSize = if b.h <= 46 then 24 else 28
        drawTextCentered(makeText(self, b.label, fontSize, tCol), renderer, b.x + b.w * 0.5, b.y + b.h * 0.52)
    end
end

local function drawSettingsPanel(self: any, renderer: Renderer)
    local rect, makeText, drawTextCentered, drawTextLeft, drawTextRight =
        OPS.rect, OPS.makeText, OPS.drawTextCentered, OPS.drawTextLeft, OPS.drawTextRight
    local w, h = self.size.x, self.size.y
    drawTextCentered(makeText(self, "S E T T I N G S", 52, Color.rgb(215, 205, 180)), renderer, w * 0.5, h * 0.22)
    for _, s in UiMod.sliders(self) do
        local active = self.dragSlider == s.id or self.menuHoverId == s.id
        local lCol = if active then Color.rgb(245, 232, 185) else Color.rgb(200, 195, 182)
        drawTextLeft(makeText(self, s.label, 24, lCol), renderer, s.x - 245, s.y - 6)
        rect(self.rect, s.x, s.y, s.w, s.h)
        renderer:drawPath(self.rect, if active then btnBorderHover else btnBorderIdle)
        rect(self.rect, s.x + 1, s.y + 1, s.w - 2, s.h - 2)
        renderer:drawPath(self.rect, sliderTrackFill)
        rect(self.rect, s.x + 2, s.y + 2, math.max(0, (s.w - 4) * s.norm), s.h - 4)
        renderer:drawPath(self.rect, sliderValFill)
        local kx = s.x + s.w * s.norm - 7
        rect(self.rect, kx, s.y - 5, 14, s.h + 10)
        renderer:drawPath(self.rect, sliderKnobFill)
        drawTextRight(makeText(self, s.valText, 24, Color.rgb(225, 215, 175)), renderer, s.x + s.w + 82, s.y - 6)
    end
    drawMenuButtons(self, renderer)
end

local function drawControlsPanel(self: any, renderer: Renderer)
    local makeText, drawTextCentered, drawTextLeft = OPS.makeText, OPS.drawTextCentered, OPS.drawTextLeft
    local w, h = self.size.x, self.size.y
    drawTextCentered(makeText(self, "C O N T R O L S", 52, Color.rgb(215, 205, 180)), renderer, w * 0.5, h * 0.19)
    local rows = {
        { "WASD",          "MOVE (SLOW IN WATER TO STAY QUIET)" },
        { "MOUSE / ARROWS","LOOK AROUND" },
        { "SHIFT",         "SPRINT (BUILDS FOOTSTEP NOISE)" },
        { "LMB / F",       "TOGGLE FLASHLIGHT (ATTRACTS THREATS)" },
        { "E",             "REVIVE / USE TOOLS / BREAKERS / DOORS" },
        { "C",             "HIDE / LEAVE LOCKER OR TABLE" },
        { "G",             "DROP HELD TOOL" },
        { "RMB / R / T",   "READY & THROW GLOWSTICK LURE" },
        { "ESC",           "PAUSE / SETTINGS" },
    }
    local startY = h * 0.29
    local keyCol = Color.rgb(235, 215, 145)
    local descCol = Color.rgb(198, 194, 182)
    for i, r in rows do
        local ry = startY + (i - 1) * 34
        drawTextLeft(makeText(self, r[1], 23, keyCol), renderer, w * 0.5 - 310, ry)
        drawTextLeft(makeText(self, r[2], 23, descCol), renderer, w * 0.5 - 105, ry)
    end
    drawMenuButtons(self, renderer)
end

-- the title: slow orbiting camera over dark maze + clickable Solo / Co-op Host & Join buttons
function UiMod.drawMenu(self: any, renderer: Renderer)
    local drawScene, rect, makeText, drawTextCentered = OPS.drawScene, OPS.rect, OPS.makeText, OPS.drawTextCentered
    local t = self.time * 0.06
    local savePos = self.pos
    local saveYaw, savePitch, saveFlash, saveHidden = self.yaw, self.pitch, self.flashOn, self.hidden
    self.pos = v3(22.5 + math.cos(t) * 12, 2.2, 15 + math.sin(t) * 8)
    self.yaw = math.atan2(22.5 - self.pos.x, 15 - self.pos.z)
    self.pitch = -0.25
    self.flashOn = false
    self.hidden = false
    drawScene(self, renderer)
    self.pos, self.yaw, self.pitch, self.flashOn, self.hidden = savePos, saveYaw, savePitch, saveFlash, saveHidden

    local w, h = self.size.x, self.size.y
    renderer:save()
    rect(self.blackRect, 0, 0, w, h)
    renderer:modulateOpacity(0.65)
    renderer:drawPath(self.blackRect, self.overlay)
    renderer:restore()
    if self.menuSub == "settings" then
        drawSettingsPanel(self, renderer)
    elseif self.lobbySub == "root" then
        drawTextCentered(self.tMenu[1], renderer, w / 2, h * 0.23)
        drawTextCentered(self.tMenu[2], renderer, w / 2, h * 0.35)
        drawTextCentered(self.tMenu[3], renderer, w / 2, h * 0.44)
        drawTextCentered(self.tMenu[4], renderer, w / 2, h * 0.50)
        drawTextCentered(self.tMenu[5], renderer, w / 2, h * 0.56)
        if self.nightmare then
            drawTextCentered(makeText(self, "NIGHTMARE: NO CHECKPOINTS  |  +15% SPEED  |  LOCKERS UNSAFE IF CHASED", 20, Color.rgb(225, 78, 65)), renderer, w / 2, h * 0.62)
        end
        drawMenuButtons(self, renderer)
    else
        drawTextCentered(self.tLobby[1], renderer, w / 2, h * 0.21)
        drawTextCentered(self.tLobby[2], renderer, w / 2, h * 0.30)
        drawTextCentered(self.tLobby[3], renderer, w / 2, h * 0.35)
        local netOk = self.vmNetAvail ~= nil and self.vmNetAvail.value == true
        local lineA, lineB = "", ""
        if self.lobbySub == "host" then
            lineA = "JOIN CODE:   " .. self.netRoom
            if self.netStatus == "connected" then
                lineB = "PARTNER CONNECTED! (" .. tostring(OPS.netCount(self)) .. "/4 PLAYERS)"
            elseif string.sub(self.netStatus, 1, 3) == "err" then
                lineB = "CONNECTION FAILED (" .. self.netStatus .. ") — TRY AGAIN"
            elseif not netOk then
                lineB = "HOSTING OFFLINE (OPEN ON GITHUB PAGES FOR P2P JOIN CODE)"
            else
                lineB = "WAITING FOR PARTNERS (1/4  " .. self.netStatus .. ")..."
            end
            drawTextCentered(makeText(self, lineA, 38, Color.rgb(235, 220, 150)), renderer, w * 0.5 - 75, h * 0.49)
        else
            local codeView = if #self.joinInput > 0 then self.joinInput else "____"
            lineA = "ENTER 4-CHAR JOIN CODE:   [ " .. codeView .. " ]"
            if self.netStatus == "connected" then
                lineB = "CONNECTED! WAITING FOR HOST TO START..."
            elseif self.netStatus == "connecting" then
                lineB = "CONNECTING TO ROOM " .. self.netRoom .. "..."
            elseif string.sub(self.netStatus, 1, 3) == "err" then
                lineB = "CONNECTION FAILED (" .. self.netStatus .. ") — TRY AGAIN"
            else
                lineB = if netOk then "TYPE 4 CHARACTERS THEN CLICK CONNECT" else "P2P BRIDGE OFFLINE (RUN IN GITHUB PAGES)"
            end
            drawTextCentered(makeText(self, lineA, 38, Color.rgb(235, 220, 150)), renderer, w * 0.5, h * 0.49)
        end
        drawTextCentered(makeText(self, lineB, 26, if self.netStatus == "connected" then Color.rgb(120, 220, 120) else Color.rgb(200, 195, 180)), renderer, w / 2, h * 0.60)
        drawMenuButtons(self, renderer)
    end
    if math.sin(self.time * 0.9) > 0.86 then
        drawTextCentered(self.tFlick, renderer, w / 2, h * 0.14)
    end
end

-- jumpscare (0-2.85 s): victim sees face bite, teammate sees partner-caught blackout, then shared checkpoint reset
function UiMod.drawDead(self: any, renderer: Renderer)
    local drawScene, rect, oval, addOval, clampN = OPS.drawScene, OPS.rect, OPS.oval, OPS.addOval, OPS.clampN
    local makeText, drawTextCentered = OPS.makeText, OPS.drawTextCentered
    local w, h = self.size.x, self.size.y
    local myId = OPS.myId(self)
    local iDied = self.deathVictim == 0 or self.deathVictim == myId
    if self.deadT < 2.85 and iDied then
        drawScene(self, renderer)
        local flash = math.max(0, 1 - self.deadT * 2.4)
        if flash > 0 then
            rect(self.blackRect, 0, 0, w, h)
            renderer:modulateOpacity(flash * 0.78)
            renderer:drawPath(self.blackRect, self.vign2)
            renderer:modulateOpacity(1)
        end
        local fadeBlack = clampN((self.deadT - 2.35) / 0.50, 0, 1)
        if fadeBlack > 0 then
            rect(self.blackRect, 0, 0, w, h)
            renderer:modulateOpacity(fadeBlack)
            renderer:drawPath(self.blackRect, self.overlay)
            renderer:modulateOpacity(1)
        end
        if self.wraithBG == nil and self.deadT > 0.18 then
            local k = clampN((self.deadT - 0.18) / 0.3, 0, 1)
            local shake = (1 - self.deadT) * 10
            local cx = w / 2 + math.sin(self.time * 71) * shake
            local cy = h / 2 + math.cos(self.time * 59) * shake
            oval(self.oval, cx - 90 * k, cy - 130 * k, 180 * k, 270 * k)
            renderer:modulateOpacity(0.96)
            renderer:drawPath(self.oval, self.barFg)
            self.faceEyes:reset()
            addOval(self.faceEyes, cx - 55 * k, cy - 62 * k, 34 * k, 26 * k)
            addOval(self.faceEyes, cx + 21 * k, cy - 62 * k, 34 * k, 26 * k)
            renderer:drawPath(self.faceEyes, self.overlay)
            oval(self.faceMouth, cx - 24 * k, cy + 5 * k, 48 * k, 95 * k)
            renderer:drawPath(self.faceMouth, self.overlay)
            renderer:modulateOpacity(1)
        end
    else
        rect(self.blackRect, 0, 0, w, h)
        renderer:drawPath(self.blackRect, self.overlay)
        local titleT = if iDied then self.tDeath[1] else makeText(self, "Y O U R   P A R T N E R   W A S   C A U G H T", 48, Color.rgb(200, 60, 45))
        drawTextCentered(titleT, renderer, w / 2, h * 0.40)
        if self.nightmare then
            drawTextCentered(makeText(self, "NIGHTMARE MODE: NO CHECKPOINTS", 24, Color.rgb(225, 78, 65)), renderer, w / 2, h * 0.50)
        elseif self.checkpointLevel >= 2 and self.tCpDeath[self.checkpointLevel - 1] ~= nil then
            drawTextCentered(self.tCpDeath[self.checkpointLevel - 1], renderer, w / 2, h * 0.50)
        end
        renderer:modulateOpacity(0.55 + 0.45 * math.sin(self.time * 2.2))
        local retryText = if self.netRole == "guest"
            then makeText(self, "WAITING FOR HOST TO RESTART CHECKPOINT...", 24, Color.rgb(170, 168, 158))
            elseif self.nightmare then self.tDeath[2]
            elseif self.checkpointLevel >= 2 and self.tCpDeath[3] ~= nil then self.tCpDeath[3]
            else self.tDeath[2]
        drawTextCentered(retryText, renderer, w / 2, h * 0.60)
        renderer:modulateOpacity(1)
    end
end

function UiMod.drawWon(self: any, renderer: Renderer)
    local rect, drawTextCentered = OPS.rect, OPS.drawTextCentered
    local w, h = self.size.x, self.size.y
    rect(self.blackRect, 0, 0, w, h)
    renderer:modulateOpacity(0.88)
    renderer:drawPath(self.blackRect, self.overlay)
    renderer:modulateOpacity(1)
    drawTextCentered(self.tWin[1], renderer, w / 2, h * 0.38)
    drawTextCentered(self.tWin[2], renderer, w / 2, h * 0.52)
    renderer:modulateOpacity(0.55 + 0.45 * math.sin(self.time * 2.2))
    drawTextCentered(self.tWin[3], renderer, w / 2, h * 0.60)
    renderer:modulateOpacity(1)
end

function UiMod.drawPaused(self: any, renderer: Renderer)
    local rect, drawTextCentered, makeText = OPS.rect, OPS.drawTextCentered, OPS.makeText
    UiMod.drawPlay(self, renderer)
    local w, h = self.size.x, self.size.y
    renderer:save()
    rect(self.blackRect, 0, 0, w, h)
    renderer:modulateOpacity(0.74)
    renderer:drawPath(self.blackRect, self.overlay)
    renderer:restore()
    if self.pauseSub == "settings" then
        drawSettingsPanel(self, renderer)
    elseif self.pauseSub == "controls" then
        drawControlsPanel(self, renderer)
    else
        drawTextCentered(self.tPause[1], renderer, w / 2, h * 0.21)
        if self.nightmare then
            drawTextCentered(makeText(self, "NIGHTMARE MODE ACTIVE", 20, Color.rgb(225, 78, 65)), renderer, w / 2, h * 0.28)
        end
        drawMenuButtons(self, renderer)
    end
end

return UiMod
