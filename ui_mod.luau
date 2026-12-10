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
    local drawScene, dist2, rect, addRect = OPS.drawScene, OPS.dist2, OPS.rect, OPS.addRect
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

    -- hidden: shut steel locker door with horizontal louvered peep slots vs under-bench overhang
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
        else
            local k = clampN(self.hideDoorT or 1, 0, 1)
            local t = k * k * (3 - 2 * k)
            local vx, vy = w * 0.21, h * 0.34
            local vw, vh = w * 0.58, h * 0.28
            local lxEnd = vx * t
            local rxStart = w - (w - (vx + vw)) * t
            local midW = math.max(0, rxStart - lxEnd)

            -- Solid dark locker door shell + two horizontal louvered metal slats (3 wide peep openings)
            self.slatPath:reset()
            addRect(self.slatPath, -2, -2, lxEnd + 2, h + 4)
            addRect(self.slatPath, rxStart, -2, w - rxStart + 4, h + 4)
            if midW > 1 and t > 0.05 then
                addRect(self.slatPath, lxEnd, -2, midW, vy + 2)
                addRect(self.slatPath, lxEnd, vy + vh, midW, h - (vy + vh) + 4)
                addRect(self.slatPath, vx, vy + vh * 0.32 - 6, vw, 13)
                addRect(self.slatPath, vx, vy + vh * 0.68 - 6, vw, 13)
            end
            renderer:save()
            renderer:modulateOpacity(0.97)
            renderer:drawPath(self.slatPath, self.slatPaint)
            renderer:restore()

            -- Brushed steel inner vent bezel, louver highlights & door handle jamb
            if t > 0.15 then
                self.dimRect:reset()
                addRect(self.dimRect, vx - 7, vy - 7, vw + 14, 7)
                addRect(self.dimRect, vx - 7, vy + vh, vw + 14, 7)
                addRect(self.dimRect, vx - 7, vy, 7, vh)
                addRect(self.dimRect, vx + vw, vy, 7, vh)
                addRect(self.dimRect, vx, vy + vh * 0.32 - 6, vw, 4)
                addRect(self.dimRect, vx, vy + vh * 0.68 - 6, vw, 4)
                addRect(self.dimRect, rxStart + 18, h * 0.41, 10, h * 0.18)
                renderer:save()
                renderer:modulateOpacity(0.85 * t)
                renderer:drawPath(self.dimRect, self.barBg)
                renderer:restore()
            end

            -- Subtle interior locker shadow across the open vent slots
            renderer:save()
            rect(self.dimRect, vx, vy, vw, vh)
            renderer:modulateOpacity(0.14 * t)
            renderer:drawPath(self.dimRect, self.overlay)
            renderer:restore()
        end
    end

    -- crosshair
    renderer:save()
    rect(self.crossRect, w / 2 - 1, h / 2 - 1, 2, 2)
    renderer:modulateOpacity(0.7)
    renderer:drawPath(self.crossRect, self.dotPaint)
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

    -- dynamic interaction prompt, lower centre
    local pStr, pTone = interactOrPrompt(self, false)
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
    if pd < 10 and not self.hidden then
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

-- the title: slow orbiting camera over dark maze + Solo / Co-op Host & Join lobby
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
    rect(self.blackRect, 0, 0, w, h)
    renderer:modulateOpacity(0.65)
    renderer:drawPath(self.blackRect, self.overlay)
    renderer:modulateOpacity(1)
    if self.lobbySub == "root" then
        drawTextCentered(self.tMenu[1], renderer, w / 2, h * 0.28)
        drawTextCentered(self.tMenu[2], renderer, w / 2, h * 0.40)
        drawTextCentered(self.tMenu[3], renderer, w / 2, h * 0.50)
        drawTextCentered(self.tMenu[4], renderer, w / 2, h * 0.56)
        drawTextCentered(self.tMenu[5], renderer, w / 2, h * 0.62)
        renderer:modulateOpacity(0.60 + 0.40 * math.sin(self.time * 2.2))
        drawTextCentered(self.tMenu[6], renderer, w / 2, h * 0.77)
        renderer:modulateOpacity(1)
    else
        drawTextCentered(self.tLobby[1], renderer, w / 2, h * 0.22)
        drawTextCentered(self.tLobby[2], renderer, w / 2, h * 0.31)
        drawTextCentered(self.tLobby[3], renderer, w / 2, h * 0.36)
        local netOk = self.vmNetAvail ~= nil and self.vmNetAvail.value == true
        local lineA, lineB, lineC = "", "", ""
        if self.lobbySub == "host" then
            lineA = "JOIN CODE:   " .. self.netRoom .. "     ([C] COPY)"
            if self.netStatus == "connected" then
                lineB = "PARTNER CONNECTED!  PRESS [SPACE] OR [ENTER] TO START"
            elseif not netOk then
                lineB = "HOSTING OFFLINE (OPEN ON GITHUB PAGES FOR P2P JOIN CODE)"
            else
                lineB = "WAITING FOR PARTNER TO JOIN (" .. self.netStatus .. ")..."
            end
            lineC = if self.devMode then "[SPACE] TEST CO-OP MAP SOLO   |   [ESC] BACK" else "[ESC] BACK TO TITLE"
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
                lineB = if netOk then "TYPE 4 CHARACTERS + PRESS [ENTER] TO CONNECT" else "P2P BRIDGE OFFLINE (RUN IN GITHUB PAGES)"
            end
            lineC = "[BACKSPACE] DELETE   |   [ESC] BACK TO TITLE"
        end
        drawTextCentered(makeText(self, lineA, 38, Color.rgb(235, 220, 150)), renderer, w / 2, h * 0.50)
        drawTextCentered(makeText(self, lineB, 26, if self.netStatus == "connected" then Color.rgb(120, 220, 120) else Color.rgb(200, 195, 180)), renderer, w / 2, h * 0.61)
        drawTextCentered(makeText(self, lineC, 22, Color.rgb(140, 138, 130)), renderer, w / 2, h * 0.72)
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
    local myId = if self.netRole == "guest" then 2 else 1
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
        if self.checkpointLevel >= 2 and self.tCpDeath[self.checkpointLevel - 1] ~= nil then
            drawTextCentered(self.tCpDeath[self.checkpointLevel - 1], renderer, w / 2, h * 0.50)
        end
        renderer:modulateOpacity(0.55 + 0.45 * math.sin(self.time * 2.2))
        local retryText = if self.netRole == "guest"
            then makeText(self, "WAITING FOR HOST TO RESTART CHECKPOINT...", 24, Color.rgb(170, 168, 158))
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
    local rect, drawTextCentered = OPS.rect, OPS.drawTextCentered
    UiMod.drawPlay(self, renderer)
    local w, h = self.size.x, self.size.y
    rect(self.blackRect, 0, 0, w, h)
    renderer:modulateOpacity(0.62)
    renderer:drawPath(self.blackRect, self.overlay)
    renderer:modulateOpacity(1)
    drawTextCentered(self.tPause[1], renderer, w / 2, h * 0.38)
    renderer:modulateOpacity(0.60 + 0.40 * math.sin(self.pauseT * 2.4))
    drawTextCentered(self.tPause[2], renderer, w / 2, h * 0.53)
    renderer:modulateOpacity(1)
    drawTextCentered(self.tPause[3], renderer, w / 2, h * 0.62)
end

return UiMod
