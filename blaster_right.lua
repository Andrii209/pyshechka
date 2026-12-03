--@name Blaster Right
--@author Chivick
--@shared
--
--                   CONFIG
--
local Health      = 500000
local ReloadTime  = 0.50
local StartDelay  = 0.4
local BulletSpeed = 15000
local BarrelModel        = "models/xeon133/slider/slider_12x12x24.mdl"
local BarrelOffsetPos    = Vector(0, 0, 0)
local BarrelOffsetAng    = Angle(0, 0, 0)
local BarrelSearchRadius = 300
local MuzzleOffset       = 10
local BulletSpawnOffset  = Vector(-20, 0, 0)
local BulletSpread = 0.35
-- ===== ТРАССЕР =====
local TracerMaterial = "effects/laser_tracer"
local TracerColor    = Color(255, 140, 0) -- оранжевый
local TracerLength   = 700
local TracerWidth    = 45
local TracerAdditive = true
-- ===== БОЕПРИПАСЫ =====
local Ammo = { damage = 120, radius = 140, label = "BLASTER" }
-- ===== ВСПЫШКА =====
local MuzzleFireAlpha = 190
local ML = {
    Enabled    = true,
    Brightness = 0.7,
    Duration   = 0.18,
    FadeExp    = 2.5,
    Count      = 2,
    FOV        = 100,
    FarZ       = 200,
    OffsetFwd  = 40,
    ColorR     = 255, -- оранжевый
    ColorG     = 140,
    ColorB     = 0,
}
-- ===== ЗВУК =====
local ShotSound        = "npc/vort/vort_attack_shoot3.wav"
local ShotSoundLevel   = 75
local ShotSoundPitch   = 100
local ShotSoundVolume  = 1
-- Звук выстрела по URL (Dropbox: ?raw=1, GDrive: uc?export=download&id=...)
local ShotSoundURLs = {
    -- "https://www.dropbox.com/scl/fi/XXXXX/shot.mp3?rlkey=YYYY&raw=1",
}
local ShotSoundURLVolume = 10
-- ===== КЛИЕНТ =====
local ClientBulletMaxLife = 15
local ClientStallTimeout  = 0.35
local BlastCleanupRadius  = 240
local FireKeepAlive       = 0.3 -- период "keepalive" при зажатой кнопке
local FireKeepTimeout     = 1.0 -- серверный таймаут, если keepalive не пришёл
--
--                   END CONFIG
--
local _e = chip()
local _o = owner()
local _barrel = nil

-- Проверка лимитов (не везде есть)
local function holoCanSpawn()
    if type(holograms.canSpawn) == "function" then
        local ok, r = pcall(holograms.canSpawn)
        if ok then return r end
    end
    return true
end
local function lightCanProject()
    if type(light.canProject) == "function" then
        local ok, r = pcall(light.canProject)
        if ok then return r end
    end
    return true
end

-- ========== SERVER ==========
if SERVER then
    _e._isSF = true
    wire.adjustOutputs({"Fire"}, {"NUMBER"})

    local _health      = Health
    local _isFiring    = false
    local _nextFire    = 0
    local _canFireTime = 0
    local _lastKeep    = 0

    local function broadcastBarrel()
        if not isValid(_barrel) then return end
        net.start("blBarrel"); net.writeEntity(_barrel); net.send()
    end

    local function findExistingBarrel()
        local found, nearest = nil, BarrelSearchRadius
        for _, ent in ipairs(find.inSphere(_e:getPos(), BarrelSearchRadius)) do
            if isValid(ent) and ent:getModel() == BarrelModel and ent ~= _e then
                local d = ent:getPos():getDistance(_e:getPos())
                if d < nearest then nearest = d; found = ent end
            end
        end
        return found
    end

    local function initBarrel()
        local existing = findExistingBarrel()
        if isValid(existing) then
            _barrel = existing
        else
            if prop.canSpawn() then
                _barrel = prop.create(
                    _e:localToWorld(BarrelOffsetPos),
                    _e:localToWorldAngles(BarrelOffsetAng),
                    BarrelModel, false
                )
                if isValid(_barrel) then
                    _barrel:setNocollideAll(true)
                end
            end
        end
        timer.simple(0.5, broadcastBarrel)
    end

    timer.simple(0.5, function() initBarrel() end)

    hook.add("dupefinished", "blDupeInit", function()
        hook.remove("dupefinished", "blDupeInit"); initBarrel()
    end)

    local function getVehicle(ply)
        if not isValid(ply) then return nil end
        if not ply:inVehicle() then return nil end
        return ply:getVehicle()
    end

    local function doExplode(pos, dmg, rad)
        if not prop.canSpawn() then return end
        local ent = prop.createSent(pos, Angle(), "gmod_wire_explosive", true, {
            damage = dmg, radius = rad, removeafter = true,
            Model = "models/bull/gates/logic_nano.mdl"
        })
        if not isValid(ent) then return end
        ent._isSF = true
        ent:setSolid(false); ent:setNoDraw(true)
        ent:getWirelink()["Detonate"] = 1
    end

    local function sendBlast(pos)
        net.start("blBlast"); net.writeVector(pos); net.send()
    end

    local function sendMuzzle(muzzlePos, fireDir)
        net.start("blMuzzle"); net.writeVector(muzzlePos); net.writeVector(fireDir); net.send()
    end

    local function pulseFireOutput()
        wire.ports.Fire = 1
        timer.simple(0.05, function() wire.ports.Fire = 0 end)
    end

    local function doFire()
        if not isValid(_barrel) then return end
        if not holoCanSpawn() then return end

        local barrelAng = _barrel:getAngles()
        local fireAng = barrelAng
        if BulletSpread > 0 then
            fireAng = barrelAng + Angle(
                (math.random() - 0.5) * 2 * BulletSpread,
                (math.random() - 0.5) * 2 * BulletSpread,
                0
            )
        end
        local fireDir = fireAng:getForward()

        local muzzleVFX = _barrel:getPos() + fireDir * MuzzleOffset
        local muzzle = _barrel:getPos()
            + fireDir              * BulletSpawnOffset.x
            + barrelAng:getRight() * BulletSpawnOffset.y
            + barrelAng:getUp()    * BulletSpawnOffset.z

        local core = hologram.create(muzzle, fireAng, "models/holograms/cube.mdl", Vector(0.01, 0.01, 0.01))
        if not isValid(core) then return end
        core:setNoDraw(true)

        net.start("blBulletSpawn")
        net.writeEntity(core)
        net.writeVector(fireDir)
        net.send()

        sendMuzzle(muzzleVFX, fireDir)

        local pos   = muzzle
        local vel   = fireDir * BulletSpeed
        local fired = false
        local hookName = "blBullet_" .. tostring(timer.curtime()) .. math.random()

        local function onImpact(hitPos)
            if fired then return end
            fired = true
            hook.remove("think", hookName)

            local p = hitPos or pos

            if isValid(core) then
                pcall(function()
                    net.start("blBulletRemove")
                    net.writeEntity(core)
                    net.send()
                end)
                core:remove()
            end

            sendBlast(p)

            if prop.canSpawn() then
                local ent = prop.createSent(p, Angle(), "gmod_wire_explosive", true, {
                    damage      = Ammo.damage,
                    radius      = Ammo.radius,
                    removeafter = true,
                    Model       = "models/bull/gates/logic_nano.mdl"
                })
                if isValid(ent) then
                    ent._isSF = true
                    ent:setSolid(false); ent:setNoDraw(true)
                    ent:getWirelink()["Detonate"] = 1
                end
            end
        end

        hook.add("think", hookName, function()
            if fired then hook.remove("think", hookName); return end
            if not isValid(core) then hook.remove("think", hookName); return end

            local dt     = timer.frametime()
            local newPos = pos + vel * dt

            local tr = trace.line(pos, newPos, function(e) return e ~= _barrel and e ~= _e end, MASK.SOLID)
            if tr.Hit then
                pcall(onImpact, tr.HitPos)
            else
                pos = newPos
                core:setPos(pos)
            end
        end)

        timer.simple(15, function() pcall(onImpact, nil) end)
    end

    net.receive("blFireReq", function(len, ply)
        if ply ~= _o then return end
        local newState = net.readBool()
        if newState then
            if not _isFiring then
                _canFireTime = timer.curtime() + StartDelay
            end
            _isFiring = true
            _lastKeep = timer.curtime() -- keepalive-метка
        else
            _isFiring = false
        end
    end)

    hook.add("think", "blServerFire", function()
        if _isFiring then
            -- Гейт: овнер вышел // -> сброс -> не стреляем
            if not isValid(getVehicle(_o)) or (timer.curtime() - _lastKeep) > FireKeepTimeout then
                _isFiring = false
                return
            end

            local curT = timer.curtime()
            if curT >= _canFireTime and curT >= _nextFire then
                doFire()
                pulseFireOutput()
                _nextFire = curT + ReloadTime
                net.start("blFiredUI"); net.writeFloat(_nextFire); net.send(_o)
            end
        end
    end)

    hook.add("EntityTakeDamage", "blDmg", function(target, att, inf, amount)
        if target ~= _e then return end
        _health = math.max(0, _health - amount)
        if _health <= 0 then
            local p = _e:getPos()
            sendBlast(p)
            doExplode(p, 500, 800)
            timer.simple(8, function() if isValid(_e) then _e:remove() end end)
        end
    end)

    hook.add("ClientInitialized", "blInit", function(ply)
        if isValid(_barrel) then
            net.start("blBarrel"); net.writeEntity(_barrel); net.send(ply)
        end
    end)

    return
end

-- ========== CLIENT ==========
local _p          = player()
local _reloading  = false
local _reloadEnd  = 0
local _barrel     = nil

-- ===== ЗВУК: URL-треки =====
local _shotSoundsURL = {}
local function loadNextURL(idx)
    if idx > #ShotSoundURLs then return end
    local url = ShotSoundURLs[idx]
    local function onNext(snd)
        pcall(function()
            if snd and type(snd.play) == "function" then
                snd:setVolume(ShotSoundURLVolume)
                _shotSoundsURL[idx] = snd
            end
        end)
        timer.simple(0.5, function() loadNextURL(idx + 1) end)
    end
    if hasPermission("bass.loadURL", url) then
        pcall(bass.loadURL, url, "3d noblock noplay", onNext)
    else
        pcall(bass.loadURL, url, "3d noblock noplay", onNext) -- попробуем
    end
end
timer.simple(1.0, function() loadNextURL(1) end)

local function playShotSoundURL(pos)
    if #_shotSoundsURL == 0 then return false end
    local snd = _shotSoundsURL[math.random(1, #_shotSoundsURL)]
    if not snd or type(snd.play) ~= "function" then return false end
    pcall(function()
        snd:setPos(pos)
        snd:setTime(0)
        snd:play()
    end)
    return true
end

local function playFallbackSound(pos)
    pcall(function()
        if type(sound) == "table" and type(sound.play) == "function" then
            sound.play(ShotSound, pos, ShotSoundLevel, ShotSoundPitch, ShotSoundVolume)
        elseif isValid(_barrel) and type(_barrel.emitSound) == "function" then
            _barrel:emitSound(ShotSound, ShotSoundLevel, ShotSoundPitch, ShotSoundVolume)
        end
    end)
end

-- ===== МАТЕРИАЛЫ (клиент) =====
local _matFireFX, _matSpark, _matGlow04, _tracerMat, _flareMat
timer.simple(0.2, function()
    pcall(function()
        _matFireFX = material.load("effects/fire_cloud1")
        _matSpark  = material.load("effects/spark")
        _matGlow04 = material.load("particle/particle_glow_04_additive")

        local srcTracer = material.load(TracerMaterial)
        if srcTracer then
            local tex = srcTracer:getTexture("$basetexture")
            _tracerMat = material.create("UnlitGeneric")
            if tex then _tracerMat:setTexture("$basetexture", tex) end
            _tracerMat:setInt("$flags", 128)
            _tracerMat:setInt("$translucent", 1)
            _tracerMat:setInt("$additive", TracerAdditive and 1 or 0)
            _tracerMat:setInt("$vertexcolor", 1)
            _tracerMat:setInt("$vertexalpha", 1)
        end

        local srcFlare = material.load("effects/yellowflare")
        if srcFlare then
            local tex = srcFlare:getTexture("$basetexture")
            _flareMat = material.create("UnlitGeneric")
            if tex then _flareMat:setTexture("$basetexture", tex) end
            _flareMat:setInt("$flags", 128)
            _flareMat:setInt("$translucent", 1)
            _flareMat:setInt("$additive", 1)
            _flareMat:setInt("$vertexcolor", 1)
            _flareMat:setInt("$vertexalpha", 1)
        end
    end)
end)

local function setParticleColor(p, r, g, b)
    if not p then return end
    if not pcall(p.setColor, p, Color(r, g, b)) then
        pcall(p.setColor, p, r, g, b)
    end
end

if player() == owner() then enableHud(owner(), true) end

local _muzzleLights = {}
local _flashEndTime = 0
local _emitters = {}

timer.simple(0.4, function()
    pcall(function()
        if not _emitters[1] then
            local ok, em = pcall(particle.create, Vector(0, 0, 0), false)
            if ok and em then _emitters[1] = em end
        end
    end)
end)

local function flashFade(t) return math.max(t / ML.Duration, 0) ^ ML.FadeExp end
local function flashColor(k)
    return math.floor(ML.ColorR * k * ML.Brightness),
           math.floor(ML.ColorG * k * ML.Brightness),
           math.floor(ML.ColorB * k * ML.Brightness)
end

hook.add("think", "blMuzzleLightFade", function()
    pcall(function()
        if #_muzzleLights == 0 then return end
        local t = _flashEndTime - timer.curtime()
        if t <= 0 then
            for _, lt in ipairs(_muzzleLights) do pcall(function() lt:remove() end) end
            _muzzleLights = {}
            return
        end
        local k = flashFade(t)
        local r, g, b = flashColor(k)
        local col = Color(r, g, b, 255)
        for _, lt in ipairs(_muzzleLights) do
            pcall(function() lt:setColor(col); lt:update() end)
        end
    end)
end)

hook.add("PreDrawOpaqueRenderables", "blMuzzleAmbient", function()
    pcall(function()
        if not ML.Enabled then return end
        local t = _flashEndTime - timer.curtime()
        if t <= 0 then return end
        local k = flashFade(t)
        local r, g, b = flashColor(k)
        render.setModelLighting(0, r, g, b)
        render.setModelLighting(1, math.floor(r * 0.3), math.floor(g * 0.3), math.floor(b * 0.3))
        render.setModelLighting(2, r, g, b)
    end)
end)

local function isActive() return _p:inVehicle() end

local _bulletHolos = {}
local function removeBulletEntry(entry)
    if not entry then return end
    if isValid(entry.tracer) then
        pcall(function()
            entry.tracer:stopSound("weapons/fx/nearmiss/bullet_flight.wav")
            entry.tracer:remove()
        end)
    end
    if isValid(entry.flare) then
        pcall(function() entry.flare:remove() end)
    end
end

net.receive("blBarrel", function() _barrel = net.readEntity() end)

net.receive("blFiredUI", function()
    pcall(function()
        _reloading = true
        _reloadEnd = net.readFloat()
        timer.create("blReloadUI", math.max(_reloadEnd - timer.curtime(), 0), 1, function()
            _reloading = false
        end)
    end)
end)

local _clientFiring  = false
local _fireEnabled   = true
local _toggleWasDown = false
local _lastReqSent   = 0

local KEY_C = (KEY and KEY.C) or KEY_C or 88
hook.add("think", "blFireInput", function()
    pcall(function()
        local toggleDown = input.isKeyDown(KEY_C)
        local seated = isActive() and _p == owner()

        -- Переключение Fire: ON/OFF только когда овнер сидит в кресле.
        -- Вне кресла C игнорируется, сообщения на экран не выводятся.
        if seated and toggleDown and not _toggleWasDown then
            _fireEnabled = not _fireEnabled
        end
        _toggleWasDown = toggleDown

        if not seated then
            if _clientFiring then
                _clientFiring = false
                net.start("blFireReq"); net.writeBool(false); net.send()
            end
            return
        end

        local isDown = _fireEnabled and input.isMouseDown(MOUSE.MOUSE2)
        if isDown ~= _clientFiring then
            _clientFiring = isDown
            _lastReqSent = timer.curtime()
            net.start("blFireReq"); net.writeBool(_clientFiring); net.send()
        end

        -- keepalive: пока зажата, шлём true, чтобы сервер не сбрасывал
        if _clientFiring and (timer.curtime() - _lastReqSent) > FireKeepAlive then
            _lastReqSent = timer.curtime()
            net.start("blFireReq"); net.writeBool(true); net.send()
        end
    end)
end)

net.receive("blBulletSpawn", function()
    pcall(function()
        local bullet  = net.readEntity()
        local fireDir = net.readVector()
        if not isValid(bullet) then return end
        if not holoCanSpawn() then return end

        local baseAng  = fireDir:getAngle()
        local startPos = bullet:getPos()

        local tracerHolo = holograms.create(startPos, baseAng, "models/holograms/plane.mdl", Vector(1, 1, 1))
        if isValid(tracerHolo) then
            pcall(function()
                if _tracerMat then tracerHolo:setMaterial("!" .. _tracerMat:getName()) end
                tracerHolo:setSize(Vector(TracerLength, TracerWidth, 1))
                tracerHolo:setColor(TracerColor)
                tracerHolo:setRenderMode(5)
                tracerHolo:suppressEngineLighting(true)
                tracerHolo:emitSound("weapons/fx/nearmiss/bullet_flight.wav", 80, 110, 1)
            end)
        end

        local flareHolo = holograms.create(startPos, baseAng, "models/holograms/plane.mdl", Vector(1, 1, 1))
        if isValid(flareHolo) then
            pcall(function()
                if _flareMat then flareHolo:setMaterial("!" .. _flareMat:getName()) end
                flareHolo:setSize(Vector(80, 80, 1))
                flareHolo:setRenderMode(5)
                flareHolo:suppressEngineLighting(true)
            end)
        end

        if isValid(tracerHolo) or isValid(flareHolo) then
            table.insert(_bulletHolos, {
                bullet       = bullet,
                tracer       = tracerHolo,
                flare        = flareHolo,
                fireDir      = fireDir,
                baseAng      = baseAng,
                spawnTime    = timer.curtime(),
                lastPos      = startPos,
                lastMoveTime = timer.curtime(),
            })
        end
    end)
end)

net.receive("blBulletRemove", function()
    pcall(function()
        local ent = net.readEntity()
        for i = #_bulletHolos, 1, -1 do
            if _bulletHolos[i].bullet == ent then
                removeBulletEntry(_bulletHolos[i])
                table.remove(_bulletHolos, i)
                break
            end
        end
    end)
end)

hook.add("think", "blCleanAndOrientHolos", function()
    pcall(function()
        local eyePos = player():getEyePos()
        local now = timer.curtime()

        for i = #_bulletHolos, 1, -1 do
            local entry = _bulletHolos[i]
            local removeNow = false
            local pos = nil

            if not isValid(entry.bullet) then
                removeNow = true
            else
                pos = entry.bullet:getPos()
                if entry.lastPos and pos:getDistance(entry.lastPos) > 0.05 then
                    entry.lastMoveTime = now
                end
                entry.lastPos = pos

                if now - entry.spawnTime > ClientBulletMaxLife then removeNow = true end
                if now - entry.spawnTime > ClientStallTimeout and now - entry.lastMoveTime > ClientStallTimeout then removeNow = true end
            end

            if removeNow or (not isValid(entry.tracer) and not isValid(entry.flare)) then
                removeBulletEntry(entry)
                table.remove(_bulletHolos, i)
            else
                if isValid(entry.tracer) then entry.tracer:setPos(pos) end
                if isValid(entry.flare) then entry.flare:setPos(pos) end

                local dir     = entry.fireDir
                local baseAng = entry.baseAng
                local toEye = eyePos - pos
                local proj  = toEye - dir * toEye:dot(dir)

                if proj:getLengthSqr() > 0.0001 then
                    proj = proj:getNormalized()
                    local right = baseAng:getRight()
                    local up    = baseAng:getUp()
                    local cosA = up:dot(proj)
                    local sinA = right:dot(proj)
                    local roll = math.deg(math.atan2(sinA, cosA))
                    local finalAng = Angle(baseAng.p, baseAng.y, baseAng.r + roll)
                    if isValid(entry.tracer) then entry.tracer:setAngles(finalAng) end
                    if isValid(entry.flare) then entry.flare:setAngles(finalAng) end
                else
                    if isValid(entry.tracer) then entry.tracer:setAngles(baseAng) end
                    if isValid(entry.flare)  then entry.flare:setAngles(baseAng) end
                end
            end
        end
    end)
end)

net.receive("blMuzzle", function()
    pcall(function()
        local muzzlePos = net.readVector()
        local fireDir   = net.readVector()

        -- Звук; URL-трек приоритетнее; обёрнуто в pcall, чтобы не крашило
        if not playShotSoundURL(muzzlePos) then
            playFallbackSound(muzzlePos)
        end

        if ML.Enabled then
            for _, lt in ipairs(_muzzleLights) do pcall(function() lt:remove() end) end
            _muzzleLights = {}

            local count    = math.clamp(math.floor(ML.Count), 1, 4)
            local lightPos = muzzlePos + fireDir * ML.OffsetFwd
            local baseAng  = (_e:getPos() - lightPos):getNormalized():getAngle()

            local initR = math.floor(ML.ColorR * ML.Brightness)
            local initG = math.floor(ML.ColorG * ML.Brightness)
            local initB = math.floor(ML.ColorB * ML.Brightness)

            for i = 1, count do
                if lightCanProject() then
                    local ok, lt = pcall(light.createProjected)
                    if ok and lt then
                        pcall(function()
                            lt:setPos(lightPos)
                            lt:setAngles(Angle(baseAng.p, baseAng.y, baseAng.r))
                            lt:setTexture("effects/flashlight001")
                            lt:setColor(Color(initR, initG, initB, 255))
                            lt:setFOV(ML.FOV)
                            lt:setFarZ(ML.FarZ)
                            lt:setNearZ(2)
                            lt:update()
                        end)
                        table.insert(_muzzleLights, lt)
                    end
                end
            end

            if #_muzzleLights > 0 then
                _flashEndTime = timer.curtime() + ML.Duration
            end
        end

        if fireDir:getLengthSqr() < 0.001 then fireDir = Vector(1, 0, 0) end
        fireDir = fireDir:getNormalized()

        local pos = muzzlePos
        local sc  = 0.34
        local em = _emitters[1]
        if not em then return end
        if not _matFireFX or not _matSpark or not _matGlow04 then return end

        local sp = Vector(math.random() * 0.5 - 0.25, math.random() * 0.5 - 0.25, math.random() * 0.17)
        local d  = (fireDir + sp):getNormalized()
        local flashPos = pos + fireDir * (4 * sc) + sp * 5

        local p1 = em:add(_matFireFX, flashPos, math.random(45, 65), math.random(90, 125), 0, 0, MuzzleFireAlpha, 0, 0.13)
        if p1 then
            setParticleColor(p1, 255, 140, 0)
            pcall(function()
                p1:setVelocity(d * math.random(200, 360)); p1:setAirResistance(240)
                p1:setRoll(math.random(0, 360)); p1:setRollDelta(0)
            end)
        end

        local p2 = em:add(_matGlow04, flashPos, math.random(45, 65), math.random(90, 125), 0, 0, MuzzleFireAlpha, 0, 0.13)
        if p2 then
            setParticleColor(p2, 255, 170, 40)
            pcall(function()
                p2:setVelocity(d * math.random(200, 360)); p2:setAirResistance(240)
                p2:setRoll(math.random(0, 360)); p2:setRollDelta(0)
            end)
        end

        for i = 1, 6 do
            local sd = Vector(math.random() * 2 - 1, math.random() * 2 - 1, math.random() * 0.6):getNormalized()
            local sp2 = em:add(_matSpark, flashPos, math.random(4, 9), 0, 0, 0, 255, 190, math.random() * 0.2 + 0.15)
            if sp2 then
                setParticleColor(sp2, 255, 150, 30)
                pcall(function()
                    sp2:setVelocity(sd * math.random(400, 700))
                    sp2:setAirResistance(120)
                    sp2:setGravity(Vector(0, 0, -400))
                    sp2:setCollide(true); sp2:setBounce(0.3)
                end)
            end
        end
    end)
end)

net.receive("blBlast", function()
    pcall(function()
        local pos = net.readVector()

        for i = #_bulletHolos, 1, -1 do
            local entry = _bulletHolos[i]
            local bp = isValid(entry.bullet) and entry.bullet:getPos() or entry.lastPos
            if bp and bp:getDistance(pos) <= BlastCleanupRadius then
                removeBulletEntry(entry)
                table.remove(_bulletHolos, i)
            end
        end

        local ok, em = pcall(particle.create, pos, false)
        if not ok or not em then return end
        if not _matSpark then return end

        for i = 1, 16 do
            local d = Vector(math.random() * 2 - 1, math.random() * 2 - 1, math.random() * 0.8 + 0.2):getNormalized()
            local p = em:add(_matSpark, pos + d * 4, math.random(8, 16), math.random(1, 4), 255, 0, 255, 0, math.random() * 0.2 + 0.2)
            if p then
                setParticleColor(p, 255, 150, 30)
                pcall(function()
                    p:setVelocity(d * math.random(500, 900))
                    p:setAirResistance(60)
                    p:setGravity(Vector(0, 0, -750))
                    p:setCollide(true); p:setBounce(0.5)
                end)
            end
        end

        timer.simple(1, function() pcall(function() if em and isValid(em) then em:destroy() end end) end)

        if holoCanSpawn() then
            local h = holograms.create(pos, Angle(), "models/holograms/cube.mdl", Vector(0.1, 0.1, 0.1))
            if isValid(h) then
                h:setNoDraw(true)
                pcall(function() h:emitSound("weapons/physcannon/energy_sing_flyby2.wav", 100, 130, 1) end)
                timer.simple(3, function() if isValid(h) then h:remove() end end)
            end
        end
    end)
end)

hook.add("HUDConnected", "blMsg", function(ent, ply)
    if ply ~= _p then return end
    printMessage(4, "=== Blaster === Hold RMB=Fire ===")
end)
