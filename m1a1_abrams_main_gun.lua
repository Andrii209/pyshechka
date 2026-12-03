--@name M1A1 Abrams Main Gun
--@author Horny Faceless
--@shared
--@model models/expression 2/cpu_controller_mini.mdl

local Vel120mm = 35000
local Reload120mm = 11
local ExplodeRadius = 500
local ExplodeDamage = 400

local _e = chip()

-- ID чипа по его позиции (стабилен между перезапусками,
-- пока чип стоит на месте). Нужен для net- и hook-имён.
local cp = _e:getPos()
local UID = tostring(math.floor(cp.x) + 1000000) .. "_"
       .. tostring(math.floor(cp.y) + 1000000) .. "_"
       .. tostring(math.floor(cp.z) + 1000000)
local NET_FIRE = "AbramsFire_" .. UID
local NET_HIT  = "AbramsHit_"  .. UID

if SERVER then
    wire.adjustPorts({
        Fire120mm   = "normal",
        Muzzle120mm = "entity"
    }, {
        ProjPos          = "vector",
        IsReloading120mm = "normal",
        Fired120mm       = "normal"
    })

    local lastFire120 = 0
    local activeShells = {}
    local nextID = 1

    local function explodeShell(id, pos)
        if not activeShells[id] then return end
        net.start(NET_HIT)
        net.writeUInt(id, 16)
        net.writeVector(pos)
        net.send()
        activeShells[id] = nil
    end

    local function fireShell(muzzle)
        if nextID > 60000 then nextID = 1 end
        local id = nextID
        nextID = nextID + 1

        local sp = muzzle:getPos()
        local fw = muzzle:getForward()
        local spawnPos = sp + fw * 150

        -- Снаряд существует только на сервере: клиентской
        -- отрисовки/симуляции больше нет, он полностью невидимый.
        activeShells[id] = {
            pos  = spawnPos,
            vel  = fw * Vel120mm,
            filt = {_e, muzzle, muzzle:getParent()},
            die  = timer.curtime() + 8
        }

        net.start(NET_FIRE)
        net.writeUInt(id, 16)
        net.writeVector(spawnPos)
        net.writeVector(fw)
        net.send()

        wire.ports.Fired120mm = 1
        timer.simple(0.1, function()
            if wire.ports then wire.ports.Fired120mm = 0 end
        end)
    end

    hook.add("think", "Sim_" .. UID, function()
        if not next(activeShells) then return end

        local dt  = timer.frametime()
        local now = timer.curtime()

        for id, sh in pairs(activeShells) do
            if now > sh.die then
                activeShells[id] = nil
            else
                local np = sh.pos + sh.vel * dt
                local tr = trace.trace(sh.pos, np, sh.filt)

                if tr.Hit then
                    wire.ports.ProjPos = tr.HitPos

                    if prop.canSpawn() then
                        local ent = prop.createSent(tr.HitPos, tr.HitNormal:getAngle(),
                            "gmod_wire_explosive", false, {
                                damage = ExplodeDamage,
                                radius = ExplodeRadius,
                                removeafter = false,
                                Model = "models/sprops/cuboids/height12/size_1/cube_12x96x12.mdl"
                            })
                        if isValid(ent) then
                            -- Прячем модель эксплозива: виден только
                            -- эффект взрыва, а не сам снаряд/куб.
                            ent:setNoDraw(true)
                            timer.simple(0.05, function()
                                if isValid(ent) then
                                    local wl = ent:getWirelink()
                                    if wl then wl['Detonate'] = 1 end
                                end
                            end)
                            timer.simple(0.2, function()
                                if isValid(ent) then ent:remove() end
                            end)
                        end
                    end

                    explodeShell(id, tr.HitPos)
                else
                    sh.pos = np
                    wire.ports.ProjPos = sh.pos
                end
            end
        end
    end)

    hook.add("input", "Fire_" .. UID, function(name, val)
        if name == "Fire120mm" and val > 0 then
            local muzzle = wire.ports.Muzzle120mm
            local now = timer.curtime()
            if isValid(muzzle) and now > lastFire120 + Reload120mm then
                lastFire120 = now
                fireShell(muzzle)
                wire.ports.IsReloading120mm = 1
                timer.simple(Reload120mm, function()
                    if wire.ports then wire.ports.IsReloading120mm = 0 end
                end)
            end
        end
    end)

    return
end

-- =================== CLIENT ===================

-- Материалы частиц. m_beam/m_sprite удалены: снаряд больше
-- не рисуется, поэтому клиентская симуляция и render-хук не нужны.
local m_smoke  = material.load("particle/smokesprites_0004")
local m_dust   = m_smoke
local m_debris = material.load("effects/fleck_cement1")

-- Общий эмиттер частиц.
local emitter = particle.create(Vector(0, 0, 0), false)

-- ---------- Выстрел ----------
net.receive(NET_FIRE, function()
    net.readUInt(16) -- id на клиенте больше не нужен
    local pos = net.readVector()
    local dir = net.readVector()

    -- Звук выстрела (холо на точке, без модели)
    local soundHolo = holograms.create(pos, Angle(), "models/holograms/cube.mdl", Vector(0.1))
    if isValid(soundHolo) then
        soundHolo:setNoDraw(true)
        soundHolo:emitSound("glide/tanks/acf_fire4.mp3", 100, math.random(90, 100), 1, 0)
        timer.simple(2, function() if isValid(soundHolo) then soundHolo:remove() end end)
    end

    -- Дым: 4 партикла (лимит 20)
    if emitter and m_smoke then
        for i = 1, 4 do
            local rd = (dir + Vector(
                math.rand(-0.4, 0.4),
                math.rand(-0.4, 0.4),
                math.rand(-0.4, 0.4)
            )):getNormalized()

            local part = emitter:add(m_smoke,
                pos + rd * math.random(10, 30),
                60, 250, 0, 0,
                math.random(100, 150), 0,
                math.random(1, 2))
            if part then
                part:setVelocity(rd * math.random(300, 1200))
                part:setAirResistance(220)
                part:setColor(Color(200, 200, 200))
            end
        end
    end
end)

-- ---------- Попадание ----------
net.receive(NET_HIT, function()
    net.readUInt(16) -- id на клиенте больше не нужен
    local pos = net.readVector()

    -- Звук попадания
    local soundHolo = holograms.create(pos, Angle(), "models/holograms/cube.mdl", Vector(0.1))
    if isValid(soundHolo) then
        soundHolo:setNoDraw(true)
        soundHolo:emitSound("physics/surfaces/dirt_impact_bullet1.wav", 100, math.random(60, 75), 1, 0)
        timer.simple(2, function() if isValid(soundHolo) then soundHolo:remove() end end)
    end

    if not emitter then return end

    -- Пыль: 4 партикла (лимит 20)
    if m_dust then
        for i = 1, 4 do
            local rd = Vector(
                math.rand(-1, 1),
                math.rand(-1, 1),
                math.rand(0.2, 1)
            ):getNormalized()

            local part = emitter:add(m_dust,
                pos + rd * math.random(0, 15),
                math.random(120, 180), math.random(300, 450), 0, 0,
                math.random(150, 200), 0,
                math.rand(1.2, 2.5))
            if part then
                part:setVelocity(rd * math.random(150, 400))
                part:setAirResistance(90)
                part:setGravity(Vector(0, 0, 40))
                local var = math.random(-15, 15)
                part:setColor(Color(90 + var, 75 + var, 60 + var))
                part:setRoll(math.random(0, 360))
                part:setRollDelta(math.random(-1, 1))
                part:setLighting(true)
            end
        end
    end

    -- Обломки: 3 партикла (лимит 25), тёмные
    if m_debris then
        for i = 1, 3 do
            local rd = Vector(
                math.rand(-1, 1),
                math.rand(-1, 1),
                math.rand(0.5, 1.5)
            ):getNormalized()
            local sz = math.random(15, 25)

            local part = emitter:add(m_debris,
                pos,
                sz, sz * 0.8, 0, 0,
                255, 0,
                math.rand(1.5, 3.0))
            if part then
                part:setVelocity(rd * math.random(400, 800))
                part:setAirResistance(20)
                part:setGravity(Vector(0, 0, -600))
                part:setColor(Color(50, 40, 30))
                part:setRoll(math.random(0, 360))
                part:setRollDelta(math.random(-5, 5))
            end
        end
    end
end)