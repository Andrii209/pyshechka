--@name Auto Seat On Load
--@author Horny Faceless
--@server

-- Ставится на кресло (можно запарентить чип на него).
-- При прогрузке телепортирует овнера к креслу и садит в него.

local _e = chip()
local _o = owner()

local SEARCH_RADIUS = 200
local TIMEOUT = 60

local function findSeat()
    -- Если чип запарентен на кресло — берём его.
    local parent = _e:getParent()
    if isValid(parent) and parent:isVehicle() then
        return parent
    end

    -- Иначе ищем ближайшее кресло-vehicle рядом с чипом.
    local nearest, nearestDist = nil, SEARCH_RADIUS
    for _, ent in ipairs(find.inSphere(_e:getPos(), SEARCH_RADIUS)) do
        if isValid(ent) and ent:isVehicle() then
            local d = ent:getPos():getDistance(_e:getPos())
            if d < nearestDist then
                nearest, nearestDist = ent, d
            end
        end
    end
    return nearest
end

local function seatOwner()
    if not isValid(_o) or not _o:isAlive() then return false end
    if _o:inVehicle() then return true end -- уже в транспорте

    local seat = findSeat()
    if not isValid(seat) then return false end

    _o:setPos(seat:getPos() + Vector(0, 0, 50))
    _o:enterVehicle(seat)
    return true
end

-- Ждём прогрузки овнера и кресла, затем срабатываем один раз.
local started = timer.curtime()
hook.add("think", "AutoSeatOnLoad", function()
    if seatOwner() or timer.curtime() - started > TIMEOUT then
        hook.remove("think", "AutoSeatOnLoad")
    end
end)