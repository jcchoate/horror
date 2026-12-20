-- HUD, Lobby/Menu, Jumpscare/Death, Victory & Pause UI screens

local UiMod: any = {}
local OPS: any = {}

function UiMod.bind(ops: any)
    OPS = ops
end

local function v3(x: number, y: number, z: number): { x: number, y: number, z: number }
    return { x = x, y = y, z = z }
end

local function drawFloatingNames(self: any, renderer: Renderer)
    local coop = OPS.COOP
    local tags = if coop ~= nil then coop.NAME_TAGS else nil
    if tags == nil or #tags == 0 then
        return
    end
    local rect, makeText, drawTextCentered = OPS.rect, OPS.makeText, OPS.drawTextCentered
    for _, tag in tags do
        local label = tag.text or ""
        if label ~= "" then
            local boxW = math.max(58, #label * 11 + 18)
            local col = if tag.downed then Color.rgb(235, 92, 76) else Color.rgb(235, 228, 204)
            renderer:save()
            renderer:modulateOpacity(tag.alpha * 0.62)
            rect(self.rect, tag.sx - boxW * 0.5, tag.sy - 13, boxW, 24)
            renderer:drawPath(self.rect, self.overlay)
            renderer:modulateOpacity(tag.alpha)
            drawTextCentered(makeText(self, label, 22, col), renderer, tag.sx, tag.sy - 2)
            renderer:restore()
        end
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

function UiMod.drawPlay(self: any, renderer: Renderer)
    local drawScene, dist2, rect = OPS.drawScene, OPS.dist2, OPS.rect
    local escapeLocksCleared, interactOrPrompt = OPS.escapeLocksCleared, OPS.interactOrPrompt
    local makeText, drawTextLeft, drawTextCentered, drawTextRight, clampN = OPS.makeText, OPS.drawTextLeft, OPS.drawTextCentered, OPS.drawTextRight, OPS.clampN
    local coop = OPS.COOP
    drawScene(self, renderer)
    drawFloatingNames(self, renderer)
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

    -- objective tracker, top-left (breakers downstairs -> escape locks -> L3 keycards -> L4 hospital & cure endgame)
    local hMod = if coop ~= nil then coop.Hosp else nil
    local hospData = self.hosp
    local inHospOrCure = hMod ~= nil and hospData ~= nil and (hospData.curePickedAny or (self.puz.l3ExitOpen and hMod.isHospZ(self, self.pos.z)))
    if inHospOrCure and hMod ~= nil and hospData ~= nil then
        local hStr: string
        local hCol: Color
        if hospData.curePickedAny then
            local rem, f1, f2, f3, f4 = hMod.countRemainingThreats(self)
            if rem == 0 then
                hStr = "FACILITY PURGED — WALK OUT LEVEL 1 FRONT EXIT"
                hCol = Color.rgb(110, 240, 145)
            else
                hStr = string.format("CURE TARGETS: %d  [F1:%d  F2:%d  F3:%d  HOSP:%d]", rem, f1, f2, f3, f4)
                hCol = Color.rgb(120, 230, 245)
            end
        elseif hospData.vaultOpen then
            hStr = "CURE BIO-VAULT OPEN — GRAB CURE DART GUN (SOUTH-WEST)"
            hCol = Color.rgb(120, 230, 245)
        elseif hospData.vaultCards >= hospData.vaultNeedCards then
            hStr = string.format("USE VAULT OVERRIDE [%s] AT BIO-VAULT (SOUTH-WEST)", hospData.vaultCode or "")
            hCol = Color.rgb(120, 220, 120)
        else
            hStr = string.format("HOSPITAL KEYCARDS %d/%d  (SEARCH WARDS)", hospData.vaultCards, hospData.vaultNeedCards)
            hCol = Color.rgb(225, 198, 130)
        end
        if hStr ~= self.tKeycardKey then
            self.tKeycardText = makeText(self, hStr, 26, hCol)
            self.tKeycardKey = hStr
        end
        drawTextLeft(self.tKeycardText, renderer, 26, 20)
    elseif self.puz.escapeOpen then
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
            local r: any = self.raid
            local rLen: number = if r ~= nil then math.floor(tonumber(r.len) or 2) else 2
            local rStep: number = if r ~= nil then math.floor(tonumber(r.step) or 0) else 0
            local bStr = string.format("BREAKERS %d/%d", self.breakersOn, self.cfg.breakerGoal)
            local bCol = Color.rgb(170, 168, 158)
            if self.breakersOn >= self.cfg.breakerGoal then
                if rStep > 0 and r ~= nil then
                    local remT: number = math.max(1, math.ceil(tonumber(r.stepT) or 1))
                    bStr = string.format("STAIR OVERRIDE %d/%d — %ds LEFT", rStep, rLen, remT)
                    bCol = Color.rgb(240, 212, 110)
                else
                    bStr = "BREAKERS " .. tostring(self.breakersOn) .. "/" .. tostring(self.cfg.breakerGoal) .. " — OVERRIDE LOCKED (" .. tostring(rLen) .. " BUTTONS)"
                    bCol = Color.rgb(120, 220, 120)
                end
            end
            if bStr ~= self.tKeycardKey then
                self.tKeycardText = makeText(self, bStr, 26, bCol)
                self.tKeycardKey = bStr
            end
            drawTextLeft(self.tKeycardText, renderer, 26, 20)
        else
            drawTextLeft(self.tBreakers[bIdx], renderer, 26, 20)
        end
    end
    if self.devMode then
        drawTextRight(self.tDev, renderer, w - 26, 20)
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

    -- Note Inspection Overlay & Safe 4-Digit Keypad Overlay
    if self.inspectNote ~= nil then
        local nt = self.inspectNote
        renderer:save()
        rect(self.blackRect, w * 0.5 - 360, h * 0.24, 720, 260)
        renderer:modulateOpacity(0.90)
        renderer:drawPath(self.blackRect, self.overlay)
        renderer:restore()
        drawTextCentered(makeText(self, nt.title or nt.kind, 30, Color.rgb(242, 222, 156)), renderer, w * 0.5, h * 0.28)
        for li, line in (nt.lines or {}) do
            drawTextCentered(makeText(self, line, 23, Color.rgb(224, 220, 206)), renderer, w * 0.5, h * 0.34 + (li - 1) * 34)
        end
        drawTextCentered(makeText(self, "[E / ESC / MOVE] CLOSE", 20, Color.rgb(155, 152, 140)), renderer, w * 0.5, h * 0.55)
    elseif self.keypadOpen and coop ~= nil then
        local buf = self.keypadBuf or ""
        local disp = ""
        for di = 1, 4 do
            disp ..= (if di <= #buf then string.sub(buf, di, di) else "_") .. (if di < 4 then "  " else "")
        end
        renderer:save()
        rect(self.blackRect, w * 0.5 - 155, h * 0.27, 310, 390)
        renderer:modulateOpacity(0.92)
        renderer:drawPath(self.blackRect, self.overlay)
        renderer:restore()
        drawTextCentered(makeText(self, "SAFE KEYPAD", 28, Color.rgb(235, 218, 155)), renderer, w * 0.5, h * 0.305)
        if (self.keypadErrT or 0) > 0 then
            drawTextCentered(makeText(self, "INVALID CODE", 24, Color.rgb(235, 78, 65)), renderer, w * 0.5, h * 0.37)
        else
            drawTextCentered(makeText(self, "[ " .. disp .. " ]", 34, Color.rgb(130, 230, 145)), renderer, w * 0.5, h * 0.37)
        end
        for _, kb in coop.keypadButtons(self) do
            local col = if kb.id == "CLOSE" then Color.rgb(225, 120, 110) elseif kb.id == "CLR" then Color.rgb(225, 195, 120) else Color.rgb(225, 222, 205)
            rect(self.rect, kb.x, kb.y, kb.w, kb.h)
            renderer:drawPath(self.rect, btnBorderIdle)
            rect(self.rect, kb.x + 2, kb.y + 2, kb.w - 4, kb.h - 4)
            renderer:drawPath(self.rect, btnIdleFill)
            drawTextCentered(makeText(self, kb.id, if #kb.id > 1 then 19 else 26, col), renderer, kb.x + kb.w * 0.5, kb.y + kb.h * 0.52)
        end
        drawTextCentered(makeText(self, "TYPE [0-9] OR CLICK  |  [ESC] CANCEL", 18, Color.rgb(155, 152, 142)), renderer, w * 0.5, h * 0.855)
    end

    -- dynamic interaction / cover [E] + item pickup [RMB] prompts, lower centre
    if (self.actKind or "") == "" then
        local pStr, pTone = interactOrPrompt(self, false)
        local gStr, gTone = "", ""
        local pickFn: ((any, boolean) -> (string, string))? = OPS.pickupOrPrompt
        if pickFn ~= nil and not self.hidden then
            gStr, gTone = pickFn(self, false)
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
        if gStr ~= "" and gStr ~= pStr then
            local gCol = if gTone == "green" then Color.rgb(130, 232, 165) elseif gTone == "red" then Color.rgb(200, 60, 45) else Color.rgb(190, 188, 178)
            local gy = if pStr ~= "" then h - 94 else h - 60
            drawTextCentered(makeText(self, gStr, 24, gCol), renderer, w / 2, gy)
        end
    end

    -- 1-hand held item + glowsticks readout, bottom-right
    local heldName = if self.heldItem == 9 then "CURE DART GUN [LMB]"
        elseif self.heldItem > 0 and self.items[self.heldItem] ~= nil then self.items[self.heldItem].name
        else "EMPTY"
    local handStr = "HAND: " .. heldName
    if handStr ~= self.tHandKey then
        local hCol = if self.heldItem == 9 then Color.rgb(120, 235, 248) elseif self.heldItem > 0 then Color.rgb(235, 210, 130) else Color.rgb(120, 118, 110)
        self.tHandText = makeText(self, handStr, 24, hCol)
        self.tHandKey = handStr
    end
    local showGlowHud = self.glowSticks > 0 or self.glowHolding
    local handBaseY = if self.heldItem > 0 then h - 62 else h - 42
    if self.heldItem == 9 and self.hosp ~= nil and (self.hosp.cureReloadT or 0) > 0 then
        local rt = self.hosp.cureReloadT or 0
        drawTextRight(makeText(self, string.format("RELOADING DART... %.1fs", rt), 20, Color.rgb(130, 220, 235)), renderer, w - 26, handBaseY - (if showGlowHud then 54 else 28))
    end
    if showGlowHud then
        local glowStr = if self.glowHolding
            then string.format("GLOWSTICK READY (%d LEFT) [R / T THROW]", self.glowSticks)
            else string.format("GLOWSTICKS: %d  [R / T]", self.glowSticks)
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

    -- stamina & optional battery bar (bottom-left)
    if coop ~= nil and coop.hasMod(self, coop.MOD_BATTERY) then
        local bat = clampN(self.battery or 100, 0, 100)
        local bLabel = if self.batteryOut then "BATTERY RECHARGING" else string.format("BATTERY %d%%", math.floor(bat + 0.5))
        local bCol = if self.batteryOut or bat < 22 then Color.rgb(225, 78, 65) else Color.rgb(185, 208, 145)
        drawTextLeft(makeText(self, bLabel, 19, bCol), renderer, 26, h - 86)
        rect(self.barBgRect, 26, h - 62, 160, 8)
        renderer:drawPath(self.barBgRect, self.barBg)
        rect(self.barFgRect, 28, h - 60, 156 * (bat / 100), 4)
        renderer:drawPath(self.barFgRect, self.barFg)
    end
    if self.sprinting or self.stamina < 99 then
        rect(self.barBgRect, 26, h - 44, 220, 10)
        renderer:drawPath(self.barBgRect, self.barBg)
        rect(self.barFgRect, 28, h - 42, 216 * (self.stamina / 100), 6)
        renderer:drawPath(self.barFgRect, self.barFg)
    end
    if coop ~= nil and coop.Voice ~= nil then
        local vTxt, vLvl, vTone = coop.Voice.hudInfo(self)
        if vTxt ~= "" then
            local vy = h - 78
            if coop.hasMod(self, coop.MOD_BATTERY) then vy -= 40 end
            local vCol = if vTone >= 2 then Color.rgb(235, 92, 72)
                elseif vTone == 1 then Color.rgb(125, 225, 145)
                elseif vTone < 0 then Color.rgb(215, 110, 90)
                else Color.rgb(155, 152, 142)
            drawTextLeft(makeText(self, vTxt, 18, vCol), renderer, 26, vy)
            if vLvl > 0.01 then
                rect(self.barBgRect, 26, vy + 21, 120, 6)
                renderer:drawPath(self.barBgRect, self.barBg)
                rect(self.barFgRect, 27, vy + 22, 118 * clampN(vLvl, 0, 1), 4)
                renderer:drawPath(self.barFgRect, self.barFg)
            end
        end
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
    local coop = OPS.COOP
    local vMod = if coop ~= nil then coop.Voice else nil
    local vVol = if vMod ~= nil then (vMod.voiceVol or 1.0) else 1.0
    local mThr = if vMod ~= nil then (vMod.micThresh or 0.24) else 0.24
    local vNorm = clampN(vVol / 1.50, 0, 1)
    local tNorm = clampN((mThr - 0.10) / 0.65, 0, 1)
    return {
        { id = "sens",       label = "MOUSE SENSITIVITY", x = sx, y = h * 0.25,  w = sw, h = sh, norm = sensNorm,
          valText = string.format("%.2fx", self.sensMult or 1.0) },
        { id = "vol",        label = "MASTER VOLUME",     x = sx, y = h * 0.325, w = sw, h = sh, norm = volNorm,
          valText = string.format("%d%%", math.floor((self.masterVol or 1.0) * 100 + 0.5)) },
        { id = "bri",        label = "BRIGHTNESS",        x = sx, y = h * 0.40,  w = sw, h = sh, norm = briNorm,
          valText = string.format("%.2fx", self.brightness or 1.0) },
        { id = "voice_vol",  label = "PROXIMITY VOICE",   x = sx, y = h * 0.475, w = sw, h = sh, norm = vNorm,
          valText = string.format("%d%%", math.floor(vVol * 100 + 0.5)) },
        { id = "mic_thresh", label = "MIC SENSITIVITY",   x = sx, y = h * 0.55,  w = sw, h = sh, norm = tNorm,
          valText = string.format("%d%%", math.floor(mThr * 100 + 0.5)) },
    }
end

function UiMod.applySliderX(self: any, id: string, px: number)
    local coop = OPS.COOP
    local vMod = if coop ~= nil then coop.Voice else nil
    for _, s in UiMod.sliders(self) do
        if s.id == id then
            local t = OPS.clampN((px - s.x) / s.w, 0, 1)
            if id == "sens" then
                self.sensMult = 0.40 + t * 1.80
            elseif id == "vol" then
                self.masterVol = t
            elseif id == "bri" then
                self.brightness = 0.60 + t * 1.05
            elseif id == "voice_vol" and vMod ~= nil then
                vMod.voiceVol = t * 1.50
            elseif id == "mic_thresh" and vMod ~= nil then
                vMod.micThresh = 0.10 + t * 0.65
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
            local coop = OPS.COOP
            local micLab = if coop ~= nil and coop.Voice ~= nil then coop.Voice.modeLabel() else "MIC MODE: OPEN"
            return {
                { id = "invert_y", label = invLabel, x = w * 0.5 - 245, y = h * 0.645, w = 230, h = 44, enabled = true, ready = self.invertY == true, danger = false },
                { id = "mic_mode", label = micLab,   x = w * 0.5 + 15,  y = h * 0.645, w = 230, h = 44, enabled = true, ready = false, danger = false },
                { id = "sub_back", label = "BACK",   x = w * 0.5 - 110, y = h * 0.77,  w = 220, h = 48, enabled = true, ready = false, danger = false },
            }
        elseif self.pauseSub == "controls" then
            return {
                { id = "sub_back", label = "BACK", x = w * 0.5 - 110, y = h * 0.80, w = 220, h = 48, enabled = true, ready = false, danger = false },
            }
        else
            local bw, bh = 290, 44
            local bx = w * 0.5 - bw * 0.5
            local sy = h * 0.33
            local canRestart = self.netRole ~= "guest"
            local noCp = OPS.COOP ~= nil and OPS.COOP.noCheckpoints(self)
            local rLabel = if self.checkpointLevel >= 2 and not noCp then "RESTART CHECKPOINT" else "RESTART RUN"
            return {
                { id = "resume",     label = "RESUME",        x = bx, y = sy,       w = bw, h = bh, enabled = true,       ready = true,  danger = false },
                { id = "controls",   label = "CONTROLS",      x = bx, y = sy + 54,  w = bw, h = bh, enabled = true,       ready = false, danger = false },
                { id = "settings",   label = "SETTINGS",      x = bx, y = sy + 108, w = bw, h = bh, enabled = true,       ready = false, danger = false },
                { id = "restart_cp", label = rLabel,          x = bx, y = sy + 162, w = bw, h = bh, enabled = canRestart, ready = false, danger = false },
                { id = "quit_title", label = "QUIT TO TITLE", x = bx, y = sy + 216, w = bw, h = bh, enabled = true,       ready = false, danger = true },
            }
        end
    end
    if self.menuSub == "mods" then
        local mods = self.installedMods or {}
        local page = math.max(0, math.floor(self.modPage or 0))
        local pageSize = 5
        local first = page * pageSize + 1
        local last = math.min(#mods, first + pageSize - 1)
        local rowY = h * 0.285
        local btns: { MenuBtn } = {}
        for i = first, last do
            local md = mods[i]
            local y = rowY + (i - first) * 55
            btns[#btns + 1] = {
                id = "mods_toggle:" .. md.id,
                label = if md.enabled then "DISABLE" else "ENABLE",
                x = w * 0.68, y = y, w = 124, h = 40,
                enabled = md.status ~= "ERROR" or md.enabled,
                ready = md.enabled, danger = false,
            }
            btns[#btns + 1] = {
                id = "mods_remove:" .. md.id, label = "REMOVE",
                x = w * 0.79, y = y, w = 118, h = 40,
                enabled = true, ready = false, danger = true,
            }
        end
        if page > 0 then
            btns[#btns + 1] = { id = "mods_prev", label = "PREVIOUS", x = w * 0.36 - 74, y = h * 0.73, w = 148, h = 42, enabled = true, ready = false, danger = false }
        end
        if last < #mods then
            btns[#btns + 1] = { id = "mods_next", label = "NEXT", x = w * 0.52, y = h * 0.73, w = 148, h = 42, enabled = true, ready = false, danger = false }
        end
        btns[#btns + 1] = { id = "mods_import", label = "IMPORT", x = w * 0.18, y = h * 0.83, w = 170, h = 44, enabled = true, ready = false, danger = false }
        btns[#btns + 1] = { id = "mods_reload", label = "RELOAD", x = w * 0.39, y = h * 0.83, w = 170, h = 44, enabled = true, ready = false, danger = false }
        btns[#btns + 1] = { id = "sub_back", label = "BACK", x = w * 0.63, y = h * 0.83, w = 170, h = 44, enabled = true, ready = false, danger = false }
        return btns
    end
    if self.menuSub == "character" then
        local coop = OPS.COOP
        local names = OPS.skinNames or { "REMY", "SUIT", "DENIM", "CASUAL", "DARK" }
        local px = 64
        local nm = if coop ~= nil then (coop.playerName or "") else "PLAYER"
        local isEd = if coop ~= nil then (coop.editingName == true) else false
        local curSkin = if coop ~= nil then (coop.skinId or 1) else 1
        local nameBox = if isEd
            then ("> " .. nm .. "_ <")
            else (nm .. "  [CLICK TO EDIT]")
        local btns: { MenuBtn } = {
            { id = "edit_name", label = nameBox, x = px, y = h * 0.25, w = 440, h = 48, enabled = true, ready = isEd, danger = false },
            { id = "skin_prev", label = "<", x = px, y = h * 0.39, w = 54, h = 46, enabled = true, ready = false, danger = false },
            { id = "skin_next", label = ">", x = px + 386, y = h * 0.39, w = 54, h = 46, enabled = true, ready = false, danger = false },
        }
        for sid = 1, #names do
            local row = math.floor((sid - 1) / 3)
            local col = (sid - 1) % 3
            local bw = 138
            btns[#btns + 1] = {
                id = "skin_" .. tostring(sid),
                label = names[sid],
                x = px + col * (bw + 13),
                y = h * 0.49 + row * 54,
                w = bw,
                h = 44,
                enabled = true,
                ready = curSkin == sid,
                danger = false,
            }
        end
        btns[#btns + 1] = { id = "sub_back", label = "SAVE & BACK", x = px, y = h * 0.72, w = 240, h = 48, enabled = true, ready = false, danger = false }
        return btns
    end
    if self.menuSub == "modifiers" then
        local coop = OPS.COOP
        local list = if coop ~= nil then coop.MOD_LIST else {}
        local btns: { MenuBtn } = {}
        local sy = h * 0.28
        for i, md in list do
            local on = coop ~= nil and coop.hasMod(self, md.bit)
            btns[#btns + 1] = {
                id = "mod_" .. tostring(md.bit),
                label = (if on then "[ON]  " else "[OFF] ") .. md.name,
                x = w * 0.5 - 390,
                y = sy + (i - 1) * 56,
                w = 290,
                h = 44,
                enabled = true,
                ready = on,
                danger = false,
            }
        end
        local mapLab = if coop ~= nil then coop.mapMenuLabel(self) else "MAP: AUTO (SECTOR A)"
        btns[#btns + 1] = { id = "cycle_map", label = mapLab, x = w * 0.5 - 390, y = sy + #list * 56 + 6, w = 290, h = 44, enabled = true, ready = false, danger = false }
        btns[#btns + 1] = { id = "sub_back", label = "BACK", x = w * 0.5 - 110, y = h * 0.78, w = 220, h = 48, enabled = true, ready = false, danger = false }
        return btns
    end
    if self.menuSub == "settings" then
        local invLabel = "INVERT Y-AXIS: " .. (if self.invertY then "ON" else "OFF")
        local coop = OPS.COOP
        local micLab = if coop ~= nil and coop.Voice ~= nil then coop.Voice.modeLabel() else "MIC MODE: OPEN"
        return {
            { id = "invert_y", label = invLabel, x = w * 0.5 - 245, y = h * 0.645, w = 230, h = 44, enabled = true, ready = self.invertY == true, danger = false },
            { id = "mic_mode", label = micLab,   x = w * 0.5 + 15,  y = h * 0.645, w = 230, h = 44, enabled = true, ready = false, danger = false },
            { id = "sub_back", label = "BACK",   x = w * 0.5 - 110, y = h * 0.77,  w = 220, h = 48, enabled = true, ready = false, danger = false },
        }
    end
    if self.lobbySub == "root" then
        local coop = OPS.COOP
        local mCnt = if coop ~= nil then coop.modCount(self) else 0
        local bw, bh, gap = 264, 54, 34
        local sx = w * 0.5 - (bw * 2 + gap) * 0.5
        local by = h * 0.72 - bh * 0.5
        local modeLabel = if self.nightmare then "MODE: NIGHTMARE" else "MODE: NORMAL"
        local modLabel = if mCnt > 0 then string.format("MODIFIERS (%d)", mCnt) else "MODIFIERS"
        local rw, rGap = 190, 18
        local rsx = w * 0.5 - (rw * 5 + rGap * 4) * 0.5
        return {
            { id = "solo",        label = "SOLO",        x = sx,                  y = by,      w = bw, h = bh, enabled = true, ready = false,    danger = false },
            { id = "multiplayer", label = "MULTIPLAYER", x = sx + bw + gap,       y = by,      w = bw, h = bh, enabled = true, ready = false,    danger = false },
            { id = "nightmare",   label = modeLabel,     x = rsx,                 y = by + 68, w = rw, h = 46, enabled = true, ready = false,    danger = self.nightmare == true },
            { id = "modifiers",   label = modLabel,      x = rsx + rw + rGap,     y = by + 68, w = rw, h = 46, enabled = true, ready = mCnt > 0, danger = false },
            { id = "character",   label = "NAME / SKIN", x = rsx + (rw + rGap)*2, y = by + 68, w = rw, h = 46, enabled = true, ready = false,    danger = false },
            { id = "settings",    label = "SETTINGS",    x = rsx + (rw + rGap)*3, y = by + 68, w = rw, h = 46, enabled = true, ready = false,    danger = false },
            { id = "mods",        label = "MODS",        x = rsx + (rw + rGap)*4, y = by + 68, w = rw, h = 46, enabled = true, ready = false,    danger = false },
        }
    elseif self.lobbySub == "mp" then
        local coop = OPS.COOP
        local isSteam = coop ~= nil and coop.steamMode == true
        local bw, bh, gap = 236, 52, 22
        local sx = w * 0.5 - (bw * 3 + gap * 2) * 0.5
        local by = h * 0.56
        return {
            { id = "host", label = if isSteam then "HOST STEAM LOBBY" else "HOST ONLINE", x = sx,                  y = by,      w = bw,  h = bh, enabled = true, ready = false, danger = false },
            { id = "join", label = if isSteam then "JOIN BY CODE" else "JOIN ONLINE",     x = sx + bw + gap,       y = by,      w = bw,  h = bh, enabled = true, ready = false, danger = false },
            { id = "lan",  label = if isSteam then "STEAM LOBBIES" else "SAME WI-FI (LAN)", x = sx + (bw + gap) * 2, y = by,    w = bw,  h = bh, enabled = true, ready = true,  danger = false },
            { id = "back", label = "BACK",                                                x = w * 0.5 - 110,       y = by + 76, w = 220, h = 46, enabled = true, ready = false, danger = false },
        }
    elseif self.lobbySub == "lan" then
        local coop = OPS.COOP
        local isSteam = coop ~= nil and coop.steamMode == true
        local canLan = (self.vmNetAvail ~= nil and self.vmNetAvail.value == true) or (coop ~= nil and type(coop.lanUrl) == "string" and coop.lanUrl ~= "")
        local out: { MenuBtn } = {}
        local by = h * 0.77
        if canLan then
            local list: { any } = if coop ~= nil and type(coop.lanLobbies) == "table" then coop.lanLobbies else {}
            local secNames = { "SECTOR A", "SECTOR B", "SECTOR C" }
            for i = 1, math.min(4, #list) do
                local item = list[i]
                local lbl = string.format("%s'S ROOM  (%d/4)  •  %s  —  JOIN", tostring(item.name), tonumber(item.players) or 1, secNames[tonumber(item.map) or 1] or "SECTOR A")
                out[#out + 1] = { id = "lan_join_" .. tostring(i), label = lbl, x = w * 0.5 - 310, y = h * 0.38 + (i - 1) * 50, w = 620, h = 42, enabled = true, ready = true, danger = false }
            end
            out[#out + 1] = { id = "mp_back",     label = "BACK",                                                       x = w * 0.5 - 305, y = by, w = 155, h = 48, enabled = true, ready = false, danger = false }
            out[#out + 1] = { id = "lan_refresh", label = if isSteam then "REFRESH LOBBIES" else "SEARCH LOBBIES",       x = w * 0.5 - 130, y = by, w = 215, h = 48, enabled = true, ready = false, danger = false }
            out[#out + 1] = { id = "lan_host",    label = if isSteam then "HOST STEAM LOBBY" else "HOST LAN LOBBY",      x = w * 0.5 + 105, y = by, w = 210, h = 48, enabled = true, ready = true,  danger = false }
        else
            out[#out + 1] = { id = "mp_back", label = "BACK",        x = w * 0.5 - 295, y = by, w = 175, h = 48, enabled = true, ready = false, danger = false }
            out[#out + 1] = { id = "host",    label = "HOST ONLINE", x = w * 0.5 - 95,  y = by, w = 190, h = 48, enabled = true, ready = false, danger = false }
            out[#out + 1] = { id = "join",    label = "JOIN ONLINE", x = w * 0.5 + 115, y = by, w = 190, h = 48, enabled = true, ready = false, danger = false }
        end
        return out
    elseif self.lobbySub == "host" then
        local coop = OPS.COOP
        local mCnt = if coop ~= nil then coop.modCount(self) else 0
        local modLabel = if mCnt > 0 then string.format("MODS (%d)", mCnt) else "MODIFIERS"
        local canStart = self.netStatus == "connected" or self.devMode
        local mapLab = if coop ~= nil then coop.mapMenuLabel(self) else "MAP: AUTO (SECTOR A)"
        local lookLab = if coop ~= nil and coop.Lobby ~= nil and coop.Lobby.lookLock then "CURSOR [TAB]" else "FPS LOOK [TAB]"
        local isSteam = coop ~= nil and coop.steamMode == true
        local specs = {
            { id = "back",        label = "BACK",      w = 92,  enabled = true,     ready = false,    danger = false },
            { id = "copy",        label = if isSteam then "INVITE FRIENDS" else "COPY CODE", w = if isSteam then 148 else 118, enabled = true, ready = false, danger = false },
            { id = "cycle_map",   label = mapLab,      w = 248, enabled = true,     ready = false,    danger = false },
            { id = "modifiers",   label = modLabel,    w = 138, enabled = true,     ready = mCnt > 0, danger = false },
            { id = "look_toggle", label = lookLab,     w = 152, enabled = true,     ready = false,    danger = false },
            { id = "start",       label = "START RUN", w = 152, enabled = canStart, ready = canStart, danger = false },
        }
        local gap = 10
        local totalW = gap * (#specs - 1)
        for _, sp in specs do totalW += sp.w end
        local cx = w * 0.5 - totalW * 0.5
        local out: { MenuBtn } = {}
        for _, sp in specs do
            out[#out + 1] = { id = sp.id, label = sp.label, x = cx, y = 52, w = sp.w, h = 34, enabled = sp.enabled, ready = sp.ready, danger = sp.danger }
            cx += sp.w + gap
        end
        return out
    elseif self.lobbySub == "join" and self.netStatus == "connected" then
        local coop = OPS.COOP
        local lookLab = if coop ~= nil and coop.Lobby ~= nil and coop.Lobby.lookLock then "CURSOR [TAB]" else "FPS LOOK [TAB]"
        return {
            { id = "look_toggle", label = lookLab,       x = w * 0.5 - 180, y = 52, w = 170, h = 34, enabled = true, ready = false, danger = false },
            { id = "back",        label = "LEAVE LOBBY", x = w * 0.5 + 10,  y = 52, w = 170, h = 34, enabled = true, ready = false, danger = false },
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

local uiLanPollAt = 0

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
        local fontSize = if b.h <= 38 then 18 elseif string.sub(b.id, 1, 4) == "mod_" then 20 elseif b.w <= 200 and b.h <= 46 then 22 elseif b.h <= 46 then 24 else 28
        drawTextCentered(makeText(self, b.label, fontSize, tCol), renderer, b.x + b.w * 0.5, b.y + b.h * 0.52)
    end
end

local function drawSettingsPanel(self: any, renderer: Renderer)
    local rect, makeText, drawTextCentered, drawTextLeft, drawTextRight =
        OPS.rect, OPS.makeText, OPS.drawTextCentered, OPS.drawTextLeft, OPS.drawTextRight
    local w, h = self.size.x, self.size.y
    drawTextCentered(makeText(self, "S E T T I N G S", 52, Color.rgb(215, 205, 180)), renderer, w * 0.5, h * 0.145)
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
    local coop = OPS.COOP
    if coop ~= nil and coop.Voice ~= nil then
        local lvl = coop.Voice.micLevel()
        local thr = coop.Voice.micThresh or 0.24
        local bx, by, bw = w * 0.5 - 60, h * 0.595, 340
        drawTextLeft(makeText(self, "LIVE MIC TEST", 20, Color.rgb(168, 165, 152)), renderer, bx - 245, by - 4)
        rect(self.barBgRect, bx, by, bw, 10)
        renderer:drawPath(self.barBgRect, self.barBg)
        rect(self.barFgRect, bx + 2, by + 2, math.max(0, (bw - 4) * OPS.clampN(lvl, 0, 1)), 6)
        renderer:drawPath(self.barFgRect, self.barFg)
        local tx = bx + bw * OPS.clampN((thr - 0.10) / 0.65, 0, 1)
        rect(self.rect, tx - 1, by - 3, 3, 16)
        renderer:drawPath(self.rect, btnBorderHover)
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
        { "E",             "HIDE / LEAVE / USE / REVIVE" },
        { "RMB / X",       "PICK UP OR SWAP ITEMS" },
        { "G",             "DROP HELD TOOL" },
        { "R / T",         "READY & THROW GLOWSTICK LURE" },
        { "V / M",         "VOICE PUSH-TO-TALK / TOGGLE MIC MUTE" },
        { "ESC",           "PAUSE / SETTINGS" },
    }
    local startY = h * 0.27
    local keyCol = Color.rgb(235, 215, 145)
    local descCol = Color.rgb(198, 194, 182)
    for i, r in rows do
        local ry = startY + (i - 1) * 32
        drawTextLeft(makeText(self, r[1], 23, keyCol), renderer, w * 0.5 - 310, ry)
        drawTextLeft(makeText(self, r[2], 23, descCol), renderer, w * 0.5 - 105, ry)
    end
    drawMenuButtons(self, renderer)
end

local function drawCharacterPanel(self: any, renderer: Renderer)
    local rect, makeText, drawTextLeft, drawTextCentered = OPS.rect, OPS.makeText, OPS.drawTextLeft, OPS.drawTextCentered
    local _, h = self.size.x, self.size.y
    local coop = OPS.COOP
    local names: { string } = OPS.skinNames or { "REMY", "SUIT", "DENIM", "CASUAL", "DARK" }
    local sid: number = if coop ~= nil then (coop.skinId or 1) else 1
    local skLabel = string.format("%d/%d: %s", sid, #names, names[sid] or "REMY")
    renderer:save()
    rect(self.rect, 40, h * 0.11, 495, h * 0.74)
    renderer:modulateOpacity(0.56)
    renderer:drawPath(self.rect, self.overlay)
    renderer:restore()
    drawTextLeft(makeText(self, "C H A R A C T E R", 46, Color.rgb(215, 205, 180)), renderer, 64, h * 0.14)
    drawTextLeft(makeText(self, "USERNAME (UP TO 14 CHARS)", 21, Color.rgb(185, 180, 168)), renderer, 64, h * 0.215)
    drawTextLeft(makeText(self, "CHARACTER SKIN", 21, Color.rgb(185, 180, 168)), renderer, 64, h * 0.355)
    drawTextCentered(makeText(self, skLabel, 26, Color.rgb(235, 222, 168)), renderer, 64 + 220, h * 0.39 + 24)
    drawTextLeft(makeText(self, "ARROWS / 1-5 SWITCH SKIN  |  TYPE WHEN EDITING NAME", 18, Color.rgb(138, 134, 124)), renderer, 64, h * 0.665)
    drawMenuButtons(self, renderer)
end

local function drawModifiersPanel(self: any, renderer: Renderer)
    local rect, makeText, drawTextCentered, drawTextLeft =
        OPS.rect, OPS.makeText, OPS.drawTextCentered, OPS.drawTextLeft
    local w, h = self.size.x, self.size.y
    local coop = OPS.COOP
    local mult = if coop ~= nil then coop.scoreMult(self) else 1.0
    renderer:save()
    rect(self.rect, w * 0.5 - 425, h * 0.11, 850, h * 0.76)
    renderer:modulateOpacity(0.58)
    renderer:drawPath(self.rect, self.overlay)
    renderer:restore()
    drawTextCentered(makeText(self, "R U N   M O D I F I E R S", 46, Color.rgb(215, 205, 180)), renderer, w * 0.5, h * 0.15)
    drawTextCentered(makeText(self, string.format("RANK SCORE MULTIPLIER: %.2fx", mult), 22, Color.rgb(235, 210, 128)), renderer, w * 0.5, h * 0.215)
    local list = if coop ~= nil then coop.MOD_LIST else {}
    local sy = h * 0.28
    for i, md in list do
        local on = coop ~= nil and coop.hasMod(self, md.bit)
        local dCol = if on then Color.rgb(235, 232, 218) else Color.rgb(168, 164, 152)
        local line = string.format("%s  (+%d%%)", md.desc, math.floor(md.bonus * 100 + 0.5))
        drawTextLeft(makeText(self, line, 21, dCol), renderer, w * 0.5 - 78, sy + (i - 1) * 56 + 10)
    end
    drawTextLeft(makeText(self, "AUTO-CYCLES 3 CURATED SECTORS EACH NEW RUN (OR LOCK A MAP)", 19, Color.rgb(185, 182, 168)), renderer, w * 0.5 - 78, sy + #list * 56 + 16)
    drawMenuButtons(self, renderer)
end

local function drawModManagerPanel(self: any, renderer: Renderer)
    local rect, makeText, drawTextCentered, drawTextLeft =
        OPS.rect, OPS.makeText, OPS.drawTextCentered, OPS.drawTextLeft
    local w, h = self.size.x, self.size.y
    renderer:save()
    rect(self.rect, w * 0.5 - 500, h * 0.08, 1000, h * 0.83)
    renderer:modulateOpacity(0.72)
    renderer:drawPath(self.rect, self.overlay)
    renderer:restore()
    drawTextCentered(makeText(self, "M O D   M A N A G E R", 42, Color.rgb(215, 205, 180)), renderer, w * 0.5, h * 0.14)
    drawTextCentered(makeText(self, "VALIDATED LOCAL MODS  •  ENABLED CONTENT APPLIES IMMEDIATELY", 18, Color.rgb(160, 155, 143)), renderer, w * 0.5, h * 0.205)

    local mods = self.installedMods or {}
    local pageSize = 5
    local page = math.max(0, math.floor(self.modPage or 0))
    local first = page * pageSize + 1
    local last = math.min(#mods, first + pageSize - 1)
    local rowY = h * 0.285
    for i = first, last do
        local md = mods[i]
        local y = rowY + (i - first) * 55
        rect(self.rect, w * 0.07, y - 5, w * 0.86, 47)
        renderer:modulateOpacity(0.35)
        renderer:drawPath(self.rect, self.overlay)
        renderer:modulateOpacity(1)
        local statusColor = if md.status == "ENABLED" then Color.rgb(140, 220, 145)
            elseif md.status == "ERROR" then Color.rgb(230, 120, 100)
            else Color.rgb(178, 174, 160)
        drawTextLeft(makeText(self, md.name .. "  v" .. md.version, 19, Color.rgb(226, 218, 195)), renderer, w * 0.09, y)
        drawTextLeft(makeText(self, "BY " .. md.author .. "  •  " .. string.sub(md.description, 1, 76), 14, Color.rgb(165, 160, 148)), renderer, w * 0.09, y + 20)
        local detail = if md.error ~= "" then md.error else md.status
        drawTextLeft(makeText(self, string.sub(detail, 1, 82), 13, statusColor), renderer, w * 0.09, y + 37)
    end
    if #mods == 0 then
        drawTextCentered(makeText(self, "NO MODS INSTALLED", 22, Color.rgb(176, 172, 160)), renderer, w * 0.5, h * 0.48)
        drawTextCentered(makeText(self, "IMPORT A MOD FOLDER TO ADD CONTENT", 17, Color.rgb(142, 138, 128)), renderer, w * 0.5, h * 0.53)
    end
    if self.modManagerError ~= "" then
        drawTextCentered(makeText(self, "MOD ERROR: " .. self.modManagerError, 16, Color.rgb(232, 118, 100)), renderer, w * 0.5, h * 0.69)
    end
    if #mods > pageSize then
        drawTextCentered(makeText(self, string.format("PAGE %d / %d", page + 1, math.ceil(#mods / pageSize)), 14, Color.rgb(148, 143, 132)), renderer, w * 0.5, h * 0.765)
    end
    drawMenuButtons(self, renderer)
end

local function formatRoster(roster: { string }, sep: string): string
    if #roster <= 4 then
        return table.concat(roster, sep)
    end
    local shown = { roster[1], roster[2], roster[3], roster[4] }
    return table.concat(shown, sep) .. string.format("%s+%d MORE", sep, #roster - 4)
end

-- the title: slow orbiting camera over dark maze, or live confined 3D Co-op staging lobby
function UiMod.drawMenu(self: any, renderer: Renderer)
    local drawScene, rect, makeText, drawTextCentered = OPS.drawScene, OPS.rect, OPS.makeText, OPS.drawTextCentered
    local lobbyCoop = OPS.COOP
    local inLobbyFn: ((any) -> boolean)? = if lobbyCoop ~= nil then lobbyCoop.inLobby else nil
    local inLobby = lobbyCoop ~= nil and inLobbyFn ~= nil and inLobbyFn(self)
    if inLobby then
        lobbyCoop.Lobby.ensureEntered(self)
        drawScene(self, renderer)
        drawFloatingNames(self, renderer)

        local w, h = self.size.x, self.size.y
        -- Center crosshair dot
        self.dotPaint.color = Color.rgb(185, 183, 175)
        renderer:save()
        rect(self.crossRect, w * 0.5 - 1.5, h * 0.5 - 1.5, 3, 3)
        renderer:modulateOpacity(0.82)
        renderer:drawPath(self.crossRect, self.dotPaint)
        renderer:restore()

        -- Top staging header + compact action buttons
        renderer:save()
        rect(self.blackRect, 0, 0, w, 98)
        renderer:modulateOpacity(0.62)
        renderer:drawPath(self.blackRect, self.overlay)
        renderer:restore()

        local names: { string } = OPS.skinNames or { "REMY", "SUIT", "DENIM", "CASUAL", "DARK" }
        local mySkinId: number = lobbyCoop.skinId or 1
        local myNm: string = lobbyCoop.playerName or "PLAYER"
        local roster = { string.format("%s (%s)", myNm, names[mySkinId] or "REMY") }
        local remoteFn: ((any) -> { any })? = OPS.remotePlayers
        if remoteFn ~= nil then
            for _, rp in remoteFn(self) do
                local rawN: string = (rp.name :: string?) or ""
                local rn = if rawN ~= "" then rawN else ("P" .. tostring(rp.id))
                local rpSid: number = (rp.skinId :: number?) or 1
                roster[#roster + 1] = string.format("%s (%s)", rn, names[rpSid] or "REMY")
            end
        end
        local netOk = self.vmNetAvail ~= nil and self.vmNetAvail.value == true
        local headCol = if self.netStatus == "connected" then Color.rgb(130, 228, 138)
            elseif string.sub(self.netStatus, 1, 3) == "err" then Color.rgb(235, 110, 90)
            else Color.rgb(235, 218, 152)
        local isLanHost = lobbyCoop ~= nil and lobbyCoop.lanMode == true
        local isSteam = lobbyCoop ~= nil and lobbyCoop.steamMode == true
        local hostRoomLabel = if isSteam then ("STEAM LOBBY: " .. self.netRoom) elseif isLanHost then ("LAN LOBBY: " .. self.netRoom) else ("JOIN CODE: " .. self.netRoom)
        local statusTxt = if self.lobbySub == "host" then
            (if self.netStatus == "connected"
                then string.format("%s   |   %d/30 IN LOBBY: %s", hostRoomLabel, OPS.netCount(self), formatRoster(roster, ", "))
                elseif not netOk
                then string.format("STAGING LOBBY (%s)   |   OFFLINE PREVIEW (OPEN IN BROWSER FOR CO-OP)", myNm)
                elseif string.sub(self.netStatus, 1, 3) == "err"
                then string.format("%s   |   RELAY ERROR (%s) — TRY AGAIN", hostRoomLabel, self.netStatus)
                else string.format("%s   |   WAITING (%d/30)   |   %s", hostRoomLabel, OPS.netCount(self), formatRoster(roster, ", ")))
        else
            string.format("%s   |   CONNECTED (%d/30): %s   |   WAITING FOR HOST TO START", if isLanHost then ("LAN LOBBY: " .. self.netRoom) else ("ROOM: " .. self.netRoom), OPS.netCount(self), formatRoster(roster, ", "))
        drawTextCentered(makeText(self, statusTxt, 21, headCol), renderer, w * 0.5, 26)
        if not lobbyCoop.Lobby.lookLock then
            drawMenuButtons(self, renderer)
            drawTextCentered(makeText(self, "CURSOR UNLOCKED  —  PRESS [TAB] OR CLICK ROOM TO RESUME MOUSE LOOK", 18, Color.rgb(176, 172, 160)), renderer, w * 0.5, 102)
        else
            drawTextCentered(makeText(self, "[TAB] SHOW LOBBY BUTTONS (START / INVITE / MODS)   |   [E / CLICK] INTERACT", 18, Color.rgb(176, 172, 160)), renderer, w * 0.5, 54)
        end

        if lobbyCoop.Lobby.toastT > 0 and lobbyCoop.Lobby.toastText ~= "" then
            renderer:modulateOpacity(OPS.clampN(lobbyCoop.Lobby.toastT / 0.5, 0, 1))
            drawTextCentered(makeText(self, lobbyCoop.Lobby.toastText, 24, Color.rgb(245, 224, 148)), renderer, w * 0.5, 122)
            renderer:modulateOpacity(1)
        end

        local _, pStr, pTone = lobbyCoop.Lobby.aimTarget(self, 3.8)
        local hStr, hTone = "", ""
        if not self.hidden then
            hStr, hTone = OPS.hideOrPrompt(self, OPS.myId(self), self.pos.x, self.pos.y, self.pos.z, false)
        end
        if pStr ~= "" then
            local col = if pTone == "green" then Color.rgb(120, 220, 120)
                elseif pTone == "red" then Color.rgb(225, 85, 70)
                else Color.rgb(205, 202, 190)
            drawTextCentered(makeText(self, pStr, 25, col), renderer, w * 0.5, h - 72)
        elseif hStr ~= "" then
            local hCol = if hTone == "red" then Color.rgb(225, 85, 70) else Color.rgb(205, 202, 190)
            drawTextCentered(makeText(self, hStr, 24, hCol), renderer, w * 0.5, h - 72)
        end

        local glStr = if self.glowHolding
            then string.format("GLOWSTICK READY (%d) [R THROW]", self.glowSticks)
            else string.format("GLOWSTICKS: %d [R]", self.glowSticks)
        OPS.drawTextRight(makeText(self, glStr, 20, Color.rgb(135, 225, 150)), renderer, w - 24, h - 54)
        local flStr = if self.flashOn then "FLASHLIGHT: ON [F]" else "FLASHLIGHT: OFF [F]"
        OPS.drawTextRight(makeText(self, flStr, 20, Color.rgb(218, 212, 192)), renderer, w - 24, h - 30)
        drawTextCentered(makeText(self, "WASD MOVE • DRAG / ARROWS LOOK • CLICK / [E] INTERACT & HIDE • [R] GLOWSTICK • [TAB] CURSOR", 18, Color.rgb(172, 168, 158)), renderer, w * 0.5, h - 24)
        return
    end

    local isChar = self.menuSub == "character"
    local use3dBg = isChar or (self.menuSub == "main" and self.lobbySub == "root")
    if use3dBg then
        local t = self.time * 0.06
        local savePos = self.pos
        local saveYaw, savePitch, saveFlash, saveHidden = self.yaw, self.pitch, self.flashOn, self.hidden
        if isChar then
            self.pos = v3(4.6, 1.02, 10.8)
            self.yaw = 0.14
            self.pitch = -0.06
            self.flashOn = true
        else
            self.pos = v3(22.5 + math.cos(t) * 12, 2.2, 15 + math.sin(t) * 8)
            self.yaw = math.atan2(22.5 - self.pos.x, 15 - self.pos.z)
            self.pitch = -0.25
            self.flashOn = false
        end
        self.hidden = false
        drawScene(self, renderer)
        self.pos, self.yaw, self.pitch, self.flashOn, self.hidden = savePos, saveYaw, savePitch, saveFlash, saveHidden
        if isChar then
            drawFloatingNames(self, renderer)
        end
    end

    local w, h = self.size.x, self.size.y
    renderer:save()
    rect(self.blackRect, 0, 0, w, h)
    renderer:modulateOpacity(if not use3dBg then 0.96 elseif isChar then 0.12 else 0.65)
    renderer:drawPath(self.blackRect, self.overlay)
    renderer:restore()
    if isChar then
        drawCharacterPanel(self, renderer)
    elseif self.menuSub == "mods" then
        drawModManagerPanel(self, renderer)
    elseif self.menuSub == "modifiers" then
        drawModifiersPanel(self, renderer)
    elseif self.menuSub == "settings" then
        drawSettingsPanel(self, renderer)
    elseif self.lobbySub == "root" then
        drawTextCentered(self.tMenu[1], renderer, w / 2, h * 0.21)
        drawTextCentered(self.tMenu[2], renderer, w / 2, h * 0.33)
        drawTextCentered(self.tMenu[3], renderer, w / 2, h * 0.42)
        drawTextCentered(self.tMenu[4], renderer, w / 2, h * 0.48)
        drawTextCentered(self.tMenu[5], renderer, w / 2, h * 0.54)
        local coop = OPS.COOP
        local names = OPS.skinNames or { "REMY", "SUIT", "DENIM", "CASUAL", "DARK" }
        local pName = if coop ~= nil then (coop.playerName or "PLAYER") else "PLAYER"
        local pSkin = if coop ~= nil then (coop.skinId or 1) else 1
        local pInfo = string.format("NAME: %s    |    SKIN: %s    |    %s",
            pName, names[pSkin] or "REMY", if coop ~= nil then coop.mapMenuLabel(self) else "MAP: AUTO (SECTOR A)")
        drawTextCentered(makeText(self, pInfo, 22, Color.rgb(218, 206, 154)), renderer, w / 2, h * 0.60)
        if coop ~= nil and (self.nightmare or coop.modCount(self) > 0) then
            local parts: { string } = {}
            if self.nightmare then parts[#parts + 1] = "NIGHTMARE" end
            if coop.modCount(self) > 0 then parts[#parts + 1] = string.format("%d MODS (%.2fx)", coop.modCount(self), coop.scoreMult(self)) end
            drawTextCentered(makeText(self, "ACTIVE: " .. table.concat(parts, "  |  "), 20, Color.rgb(225, 118, 86)), renderer, w / 2, h * 0.64)
        end
        drawMenuButtons(self, renderer)
    elseif self.lobbySub == "mp" then
        local coop = OPS.COOP
        local isSteam = coop ~= nil and coop.steamMode == true
        drawTextCentered(makeText(self, "M U L T I P L A Y E R", 52, Color.rgb(225, 214, 184)), renderer, w / 2, h * 0.28)
        drawTextCentered(makeText(self, if isSteam then "HOST A STEAM LOBBY, INVITE FRIENDS (SHIFT+TAB), OR JOIN BY CODE" else "PLAY ONLINE BY CODE OR DIRECTLY WITH DEVICES ON YOUR SAME WI-FI", 22, Color.rgb(178, 174, 162)), renderer, w / 2, h * 0.39)
        drawMenuButtons(self, renderer)
    elseif self.lobbySub == "lan" then
        local coop = OPS.COOP
        local isSteam = coop ~= nil and coop.steamMode == true
        local canLan = (self.vmNetAvail ~= nil and self.vmNetAvail.value == true) or (coop ~= nil and type(coop.lanUrl) == "string" and coop.lanUrl ~= "")
        drawTextCentered(makeText(self, if isSteam then "S T E A M   L O B B I E S" else "S A M E   W I - F I   ( L A N )", 48, Color.rgb(225, 214, 184)), renderer, w / 2, h * 0.16)
        if canLan then
            if self.time >= uiLanPollAt or self.time < uiLanPollAt - 5.0 then
                uiLanPollAt = self.time + 2.0
                OPS.setNetCmd(self, "lanlist", "")
            end
            drawTextCentered(makeText(self, if isSteam then "ACTIVE STEAM LOBBIES — OR PRESS SHIFT+TAB TO INVITE FRIENDS" else "AUTOMATICALLY DISCOVERS PLAYERS ON YOUR SAME WI-FI NETWORK", 22, Color.rgb(130, 228, 138)), renderer, w / 2, h * 0.255)
            local list: { any } = if coop ~= nil and type(coop.lanLobbies) == "table" then coop.lanLobbies else {}
            if #list == 0 then
                drawTextCentered(makeText(self, if isSteam then "NO STEAM LOBBIES FOUND YET — CLICK 'REFRESH LOBBIES' OR 'HOST STEAM LOBBY'" else "NO LOBBIES FOUND ON THIS WI-FI YET — CLICK 'SEARCH LOBBIES' OR 'HOST LAN LOBBY'", 22, Color.rgb(185, 182, 170)), renderer, w / 2, h * 0.48)
            else
                drawTextCentered(makeText(self, if isSteam then "ACTIVE STEAM LOBBIES (CLICK TO JOIN):" else "ACTIVE LOBBIES ON YOUR WI-FI (CLICK TO JOIN):", 20, Color.rgb(218, 206, 154)), renderer, w / 2, h * 0.335)
            end
        else
            drawTextCentered(makeText(self, "WI-FI / MULTIPLAYER REQUIRES OPENING THE GAME IN A BROWSER (GITHUB PAGES)", 23, Color.rgb(235, 214, 145)), renderer, w / 2, h * 0.44)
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
                lineB = "PARTNER CONNECTED! (" .. tostring(OPS.netCount(self)) .. "/30 PLAYERS)"
            elseif string.sub(self.netStatus, 1, 3) == "err" then
                lineB = "CONNECTION FAILED (" .. self.netStatus .. ") — TRY AGAIN"
            elseif not netOk then
                lineB = "HOSTING OFFLINE (OPEN ON GITHUB PAGES FOR P2P JOIN CODE)"
            else
                lineB = "WAITING FOR PARTNERS (1/30  " .. self.netStatus .. ")..."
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
        drawTextCentered(makeText(self, lineB, 26, if self.netStatus == "connected" then Color.rgb(120, 220, 120) else Color.rgb(200, 195, 180)), renderer, w / 2, h * 0.57)
        local coop = OPS.COOP
        local names: { string } = OPS.skinNames or { "REMY", "SUIT", "DENIM", "CASUAL", "DARK" }
        local mySkinId: number = if coop ~= nil then (coop.skinId or 1) else 1
        local myNm: string = if coop ~= nil then (coop.playerName or "PLAYER") else "PLAYER"
        local roster = { string.format("YOU: %s (%s)", myNm, names[mySkinId] or "REMY") }
        local remoteFn: ((any) -> { any })? = OPS.remotePlayers
        if remoteFn ~= nil then
            for _, rp in remoteFn(self) do
                local rawN: string = (rp.name :: string?) or ""
                local rn = if rawN ~= "" then rawN else ("P" .. tostring(rp.id))
                local rpSid: number = (rp.skinId :: number?) or 1
                roster[#roster + 1] = string.format("%s (%s)", rn, names[rpSid] or "REMY")
            end
        end
        drawTextCentered(makeText(self, formatRoster(roster, "   |   "), 20, Color.rgb(172, 168, 156)), renderer, w / 2, h * 0.635)
        drawMenuButtons(self, renderer)
    end
    if self.menuSub == "main" and self.lobbySub == "root" and math.sin(self.time * 0.9) > 0.86 then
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
        local coop = OPS.COOP
        local noCp = if coop ~= nil then coop.noCheckpoints(self) else self.nightmare
        if noCp then
            local reason = if self.nightmare then "NIGHTMARE MODE: NO CHECKPOINTS" else "HARDCORE 1-LIFE: NO CHECKPOINTS"
            drawTextCentered(makeText(self, reason, 24, Color.rgb(225, 78, 65)), renderer, w / 2, h * 0.49)
            if (self.summaryMode or "") ~= "" then
                drawTextCentered(makeText(self, self.summaryMode, 21, Color.rgb(198, 192, 178)), renderer, w / 2, h * 0.545)
            end
        elseif self.checkpointLevel >= 2 and self.tCpDeath[math.min(3, self.checkpointLevel - 1)] ~= nil then
            drawTextCentered(self.tCpDeath[math.min(3, self.checkpointLevel - 1)], renderer, w / 2, h * 0.50)
        end
        renderer:modulateOpacity(0.55 + 0.45 * math.sin(self.time * 2.2))
        local retryText = if self.netRole == "guest"
            then makeText(self, "WAITING FOR HOST TO RESTART CHECKPOINT...", 24, Color.rgb(170, 168, 158))
            elseif noCp then self.tDeath[2]
            elseif self.checkpointLevel >= 2 and self.tCpDeath[4] ~= nil then self.tCpDeath[4]
            else self.tDeath[2]
        drawTextCentered(retryText, renderer, w / 2, h * 0.63)
        renderer:modulateOpacity(1)
    end
end

function UiMod.drawWon(self: any, renderer: Renderer)
    local rect, makeText, drawTextCentered = OPS.rect, OPS.makeText, OPS.drawTextCentered
    local w, h = self.size.x, self.size.y
    rect(self.blackRect, 0, 0, w, h)
    renderer:modulateOpacity(0.90)
    renderer:drawPath(self.blackRect, self.overlay)
    renderer:modulateOpacity(1)
    drawTextCentered(self.tWin[1], renderer, w / 2, h * 0.14)
    local grade = self.summaryGrade or ""
    if grade == "" and OPS.COOP ~= nil then
        OPS.COOP.buildRunSummary(self, true)
        grade = self.summaryGrade or "B"
    end
    local gCol = if grade == "S" then Color.rgb(245, 212, 92)
        elseif grade == "A" then Color.rgb(120, 225, 130)
        elseif grade == "B" then Color.rgb(165, 200, 225)
        else Color.rgb(205, 155, 120)
    drawTextCentered(makeText(self, "RUN GRADE: " .. grade, 42, gCol), renderer, w / 2, h * 0.24)
    drawTextCentered(makeText(self, self.summaryMode or "", 23, Color.rgb(224, 218, 200)), renderer, w / 2, h * 0.32)
    drawTextCentered(makeText(self, self.summaryMods or "", 20, Color.rgb(172, 168, 156)), renderer, w / 2, h * 0.37)

    local sups = self.summarySuperlatives or {}
    if #sups > 0 then
        renderer:save()
        rect(self.rect, w * 0.5 - 350, h * 0.43, 700, 44 + #sups * 38)
        renderer:modulateOpacity(0.55)
        renderer:drawPath(self.rect, self.overlay)
        renderer:restore()
        drawTextCentered(makeText(self, if self.coopMode then "C O - O P   A W A R D S" else "R U N   S T A T S", 24, Color.rgb(235, 212, 135)), renderer, w / 2, h * 0.46)
        for i, line in sups do
            drawTextCentered(makeText(self, line, 22, Color.rgb(218, 220, 208)), renderer, w / 2, h * 0.46 + i * 36)
        end
    end
    renderer:modulateOpacity(0.55 + 0.45 * math.sin(self.time * 2.2))
    local endHint = if self.netRole == "guest"
        then makeText(self, "WAITING FOR HOST  |  PRESS [ESC] FOR MENU", 22, Color.rgb(170, 168, 158))
        else makeText(self, "PRESS [SPACE] PLAY AGAIN   |   [ESC] MAIN MENU", 24, Color.rgb(195, 192, 180))
    drawTextCentered(endHint, renderer, w / 2, h * 0.84)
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
        local coop = OPS.COOP
        if self.nightmare or (coop ~= nil and coop.modCount(self) > 0) then
            local tags: { string } = {}
            if self.nightmare then tags[#tags + 1] = "NIGHTMARE" end
            if coop ~= nil and coop.modCount(self) > 0 then
                tags[#tags + 1] = string.format("%d MODIFIERS", coop.modCount(self))
            end
            drawTextCentered(makeText(self, table.concat(tags, "  |  ") .. " ACTIVE", 20, Color.rgb(225, 78, 65)), renderer, w / 2, h * 0.28)
        end
        drawMenuButtons(self, renderer)
    end
end

function UiMod.handleMenuKey(self: any, key: number): boolean
    local KEY = OPS.KEY
    local coop = OPS.COOP
    if self.menuSub == "character" and coop ~= nil then
        if coop.editingName then
            if key == KEY.esc then
                coop.editingName = false
            elseif key == KEY.enter or key == KEY.kpEnter then
                coop.playerName = coop.sanitizeName(coop.playerName, "PLAYER")
                coop.editingName = false
                coop.saveLocalProfile(self)
            elseif key == KEY.bs then
                if #coop.playerName > 0 then
                    coop.playerName = string.sub(coop.playerName, 1, #coop.playerName - 1)
                end
            else
                local ch = OPS.keyToNameChar(key)
                if ch ~= nil and #coop.playerName < 14 then
                    if not (ch == " " and #coop.playerName == 0) then
                        coop.playerName ..= ch
                    end
                end
            end
            return true
        end
        local nSkins = #(OPS.skinNames or { "REMY" })
        if key == KEY.esc then
            coop.playerName = coop.sanitizeName(coop.playerName, "PLAYER")
            coop.saveLocalProfile(self)
            self.menuSub = "main"
            self.menuHoverId = ""
        elseif key == KEY.left or key == KEY.a then
            coop.applyLocalSkin(self, ((coop.skinId - 2) % nSkins) + 1)
            coop.saveLocalProfile(self)
        elseif key == KEY.right or key == KEY.d then
            coop.applyLocalSkin(self, (coop.skinId % nSkins) + 1)
            coop.saveLocalProfile(self)
        elseif key >= KEY.k1 and key <= KEY.k1 + nSkins - 1 then
            coop.applyLocalSkin(self, key - KEY.k1 + 1)
            coop.saveLocalProfile(self)
        end
        return true
    end
    if self.menuSub ~= "main" then
        if key == KEY.esc then
            self.menuSub = "main"
            self.dragSlider = ""
            self.menuHoverId = ""
        end
        return true
    end
    local inLobbyFn: ((any) -> boolean)? = if coop ~= nil then coop.inLobby else nil
    if coop ~= nil and inLobbyFn ~= nil and inLobbyFn(self) then
        if key == KEY.tab then
            coop.Lobby.lookLock = not coop.Lobby.lookLock
            self.menuHoverId = ""
        elseif key == KEY.esc then
            if coop.Lobby.lookLock then
                coop.Lobby.lookLock = false
            else
                coop.Lobby.leaveLobby(self)
                self.lobbySub = "root"; self.coopMode = false; self.netRole = ""
                OPS.setNetCmd(self, "leave", ""); OPS.rebuildMaze(self, false)
            end
        elseif key == KEY.e then
            coop.Lobby.interact(self)
        elseif key == KEY.f then
            coop.toggleFlash(self)
        elseif key == KEY.r or key == KEY.t then
            local glowFn: ((any) -> ())? = OPS.handleGlowstick
            if glowFn ~= nil then glowFn(self) end
        elseif (key == KEY.enter or key == KEY.kpEnter) and self.lobbySub == "host"
            and (self.netStatus == "connected" or self.devMode) then
            coop.Lobby.leaveLobby(self)
            OPS.resetGame(self, false)
            if self.netStatus == "connected" then OPS.sendHostSnapshot(self) end
        end
        return true
    end
    if self.lobbySub == "root" then
        if key == KEY.space or key == KEY.enter or key == KEY.kpEnter or key == KEY.k1 then
            self.coopMode = false; self.netRole = ""
            OPS.setNetCmd(self, "leave", ""); OPS.resetGame(self, false)
        elseif key == KEY.h or key == KEY.k2 then
            self.lobbySub = "mp"; self.menuHoverId = ""
        elseif key == KEY.j or key == KEY.k3 then
            self.lobbySub = "join"; self.coopMode = true; self.netRole = "guest"; self.joinInput = ""
            OPS.rebuildMaze(self, true); OPS.setNetCmd(self, "leave", "")
        end
    elseif self.lobbySub == "mp" then
        if key == KEY.esc then
            self.lobbySub = "root"; self.menuHoverId = ""
        elseif key == KEY.h or key == KEY.k1 then
            local code = OPS.genRoomCode()
            if coop ~= nil then coop.lanMode = false end
            self.lobbySub = "host"; self.coopMode = true; self.netRole = "host"
            if coop ~= nil and coop.Lobby ~= nil then coop.Lobby.enter(self, true) end
            OPS.setNetCmd(self, "host:" .. code, code)
        elseif key == KEY.j or key == KEY.k2 then
            if coop ~= nil then coop.lanMode = false end
            self.lobbySub = "join"; self.coopMode = true; self.netRole = "guest"; self.joinInput = ""
            OPS.rebuildMaze(self, true); OPS.setNetCmd(self, "leave", "")
        elseif key == KEY.l or key == KEY.k3 then
            self.lobbySub = "lan"; self.menuHoverId = ""
            OPS.setNetCmd(self, "lanlist", "")
        end
    elseif self.lobbySub == "lan" then
        if key == KEY.esc then
            self.lobbySub = "mp"; self.menuHoverId = ""
        end
    elseif self.lobbySub == "host" then
        if key == KEY.esc then
            self.lobbySub = "root"; self.coopMode = false; self.netRole = ""
            OPS.setNetCmd(self, "leave", ""); OPS.rebuildMaze(self, false)
        elseif key == KEY.c then
            OPS.setNetCmd(self, "copy:" .. self.netRoom, self.netRoom)
        elseif (key == KEY.space or key == KEY.enter or key == KEY.kpEnter)
            and (self.netStatus == "connected" or self.devMode) then
            OPS.resetGame(self, false)
            if self.netStatus == "connected" then OPS.sendHostSnapshot(self) end
        end
    elseif self.lobbySub == "join" then
        if key == KEY.esc then
            self.lobbySub = "root"; self.coopMode = false; self.netRole = ""
            OPS.setNetCmd(self, "leave", ""); OPS.rebuildMaze(self, false)
        elseif key == KEY.bs then
            if #self.joinInput > 0 then
                self.joinInput = string.sub(self.joinInput, 1, #self.joinInput - 1)
            end
        elseif key == KEY.enter or key == KEY.kpEnter then
            if #self.joinInput >= 4 then
                OPS.setNetCmd(self, "join:" .. self.joinInput, self.joinInput)
            end
        else
            local ch = OPS.keyToChar(key)
            if ch ~= nil and #self.joinInput < 6 then
                self.joinInput ..= ch
            end
        end
    end
    return true
end

function UiMod.handleMenuClick(self: any, x: number, y: number)
    self.hoverX, self.hoverY = x, y
    local hs = UiMod.hitSlider(self, x, y)
    if hs ~= nil then
        self.dragSlider = hs.id; self.menuHoverId = hs.id
        UiMod.applySliderX(self, hs.id, x)
        return
    end
    local coop = OPS.COOP
    local hb = UiMod.hitMenuButton(self, x, y)
    if hb == nil then
        if coop ~= nil and coop.editingName then
            coop.playerName = coop.sanitizeName(coop.playerName, "PLAYER")
            coop.editingName = false
            coop.saveLocalProfile(self)
        end
        return
    end
    local id = hb.id
    local P = OPS.PHASE
    local nSkins = #(OPS.skinNames or { "REMY" })
    if id == "resume" then
        OPS.resumeGame(self)
    elseif id == "controls" then
        self.pauseSub = "controls"; self.menuHoverId = ""
    elseif id == "settings" then
        if self.phase == P.menu then self.menuSub = "settings" else self.pauseSub = "settings" end
        self.menuHoverId = ""
    elseif id == "modifiers" then
        self.menuSub = "modifiers"; self.menuHoverId = ""
    elseif id == "mods" then
        self.menuSub = "mods"; self.modPage = 0; self.menuHoverId = ""
        OPS.setNetCmd(self, "mods:list", "")
    elseif id == "mods_prev" then
        self.modPage = math.max(0, (self.modPage or 0) - 1)
    elseif id == "mods_next" then
        self.modPage = (self.modPage or 0) + 1
    elseif id == "mods_import" then
        OPS.setNetCmd(self, "mods:import", "")
    elseif id == "mods_reload" then
        OPS.setNetCmd(self, "mods:reload", "")
    elseif string.sub(id, 1, 12) == "mods_toggle:" then
        local modId = string.sub(id, 13)
        local enabled = false
        for _, md in self.installedMods do
            if md.id == modId then enabled = not md.enabled; break end
        end
        OPS.setNetCmd(self, "mods:toggle:" .. modId .. ":" .. (if enabled then "1" else "0"), "")
    elseif string.sub(id, 1, 12) == "mods_remove:" then
        OPS.setNetCmd(self, "mods:remove:" .. string.sub(id, 13), "")
    elseif string.sub(id, 1, 4) == "mod_" and coop ~= nil then
        local bit = tonumber(string.sub(id, 5))
        if bit ~= nil then coop.toggleMod(self, bit) end
    elseif id == "character" then
        self.menuSub = "character"; if coop ~= nil then coop.editingName = false end; self.menuHoverId = ""
    elseif id == "edit_name" and coop ~= nil then
        coop.editingName = true
        if coop.playerName == "PLAYER" then coop.playerName = "" end
    elseif id == "skin_prev" and coop ~= nil then
        coop.editingName = false
        coop.applyLocalSkin(self, ((coop.skinId - 2) % nSkins) + 1)
        coop.saveLocalProfile(self)
    elseif id == "skin_next" and coop ~= nil then
        coop.editingName = false
        coop.applyLocalSkin(self, (coop.skinId % nSkins) + 1)
        coop.saveLocalProfile(self)
    elseif string.sub(id, 1, 5) == "skin_" and coop ~= nil then
        local sid = tonumber(string.sub(id, 6))
        if sid ~= nil then
            coop.editingName = false
            coop.applyLocalSkin(self, sid)
            coop.saveLocalProfile(self)
        end
    elseif id == "invert_y" then
        self.invertY = not self.invertY
    elseif id == "mic_mode" and coop ~= nil and coop.Voice ~= nil then
        coop.Voice.cycleMode()
    elseif id == "nightmare" then
        self.nightmare = not self.nightmare
    elseif id == "cycle_map" and coop ~= nil then
        coop.cycleMapOption(self)
        local inLobFn: ((any) -> boolean)? = coop.inLobby
        if inLobFn == nil or not inLobFn(self) then
            OPS.rebuildMaze(self, self.coopMode == true)
        elseif coop.lanMode == true then
            local pNm = coop.sanitizeName(coop.playerName or "HOST", "HOST")
            OPS.setNetCmd(self, "lanhost:" .. tostring(self.netRoom) .. "|" .. pNm .. "|" .. tostring(math.floor(self.mapPreset or 1)), self.netRoom)
        end
    elseif id == "sub_back" then
        if coop ~= nil then
            coop.playerName = coop.sanitizeName(coop.playerName, "PLAYER")
            coop.editingName = false
            if self.phase == P.menu and self.menuSub == "character" then coop.saveLocalProfile(self) end
        end
        if self.phase == P.menu then self.menuSub = "main" else self.pauseSub = "main" end
        self.dragSlider = ""; self.menuHoverId = ""
    elseif id == "restart_cp" then
        if self.netRole ~= "guest" then
            OPS.resetGame(self, self.checkpointLevel >= 2 and not (coop ~= nil and coop.noCheckpoints(self)) and not self.nightmare)
            if self.coopMode then OPS.sendHostSnapshot(self) end
        end
    elseif id == "quit_title" then
        OPS.stopAll(self)
        self.pauseSub = "main"; self.menuSub = "main"; self.lobbySub = "root"
        self.coopMode = false; self.netRole = ""; self.menuHoverId = ""
        OPS.setNetCmd(self, "leave", ""); OPS.rebuildMaze(self, false)
        self.phase = P.menu
    elseif id == "solo" then
        if coop ~= nil and coop.Lobby ~= nil then coop.Lobby.leaveLobby(self) end
        if coop ~= nil then coop.lanMode = false end
        self.coopMode = false; self.netRole = ""; OPS.setNetCmd(self, "leave", ""); OPS.resetGame(self, false)
    elseif id == "multiplayer" then
        self.lobbySub = "mp"; self.menuHoverId = ""
    elseif id == "lan" then
        self.lobbySub = "lan"; self.menuHoverId = ""
        OPS.setNetCmd(self, "lanlist", "")
    elseif id == "lan_refresh" then
        OPS.setNetCmd(self, "lanlist", "")
    elseif id == "copy_lan" and coop ~= nil and type(coop.lanUrl) == "string" and coop.lanUrl ~= "" then
        OPS.setNetCmd(self, "copy:" .. coop.lanUrl, coop.lanUrl)
    elseif id == "lan_host" then
        local code = OPS.genRoomCode()
        if coop ~= nil then coop.lanMode = true end
        self.lobbySub = "host"; self.coopMode = true; self.netRole = "host"; self.menuHoverId = ""
        if coop ~= nil and coop.Lobby ~= nil then coop.Lobby.enter(self, true) end
        local pNm = if coop ~= nil then coop.sanitizeName(coop.playerName or "HOST", "HOST") else "HOST"
        OPS.setNetCmd(self, "lanhost:" .. code .. "|" .. pNm .. "|" .. tostring(math.floor(self.mapPreset or 1)), code)
    elseif string.sub(id, 1, 9) == "lan_join_" and coop ~= nil then
        local idx = tonumber(string.sub(id, 10))
        local list: { any } = if type(coop.lanLobbies) == "table" then coop.lanLobbies else {}
        local chosen: { code: string }? = if idx ~= nil then list[idx] else nil
        if chosen ~= nil and chosen.code ~= nil then
            coop.lanMode = true
            self.lobbySub = "join"; self.coopMode = true; self.netRole = "guest"; self.joinInput = chosen.code; self.menuHoverId = ""
            OPS.setNetCmd(self, "lanjoin:" .. chosen.code, chosen.code)
        end
    elseif id == "mp_back" then
        self.lobbySub = "mp"; self.menuHoverId = ""
    elseif id == "host" then
        local code = OPS.genRoomCode()
        if coop ~= nil then coop.lanMode = false end
        self.lobbySub = "host"; self.coopMode = true; self.netRole = "host"; self.menuHoverId = ""
        if coop ~= nil and coop.Lobby ~= nil then coop.Lobby.enter(self, true) end
        OPS.setNetCmd(self, "host:" .. code, code)
    elseif id == "join" then
        if coop ~= nil then coop.lanMode = false end
        self.lobbySub = "join"; self.coopMode = true; self.netRole = "guest"; self.joinInput = ""; self.menuHoverId = ""
        OPS.setNetCmd(self, "leave", "")
    elseif id == "look_toggle" and coop ~= nil and coop.Lobby ~= nil then
        coop.Lobby.lookLock = not coop.Lobby.lookLock
        self.menuHoverId = ""
    elseif id == "copy" then
        OPS.setNetCmd(self, "copy:" .. self.netRoom, self.netRoom)
    elseif id == "start" then
        if coop ~= nil and coop.Lobby ~= nil then coop.Lobby.leaveLobby(self) end
        OPS.resetGame(self, false)
        if self.netStatus == "connected" then OPS.sendHostSnapshot(self) end
    elseif id == "connect" then
        if #self.joinInput >= 4 then OPS.setNetCmd(self, "join:" .. self.joinInput, self.joinInput) end
    elseif id == "back" then
        if coop ~= nil and coop.Lobby ~= nil then coop.Lobby.leaveLobby(self) end
        if coop ~= nil then coop.lanMode = false end
        self.lobbySub = "root"; self.coopMode = false; self.netRole = ""; self.menuHoverId = ""
        OPS.setNetCmd(self, "leave", "")
        if self.builtMapPreset == -1 or self.builtCoopMap then
            OPS.rebuildMaze(self, false)
        end
    end
end

return UiMod
