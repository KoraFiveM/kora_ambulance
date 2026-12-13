-- Revive (server realm) -- server-side validation for the defibrillator/CPR
-- flow. The CPR skillcheck itself runs on the REVIVER's client
-- (client/revive.lua calls Kora.minigames.play locally); this module only
-- decides whether a reported success is allowed to actually revive the
-- target, and applies the real effect (Death.reviveInField) once it is.

Revive = Revive or {}

-- kora_core has no Kora proxy; calls cross the exports boundary directly.
local Core = exports.kora_core

local lastAttemptAt = {} -- targetSrc -> os.time() of the last revive attempt made ON this target
local actionsBySrc, actionOwnerByTarget = {}, {}

local function nearby(a, b)
    if not Core:getPlayerData(b) then
        return false
    end
    return Kora.world.resolveNearbyPlayer(a, b, { maxDistance = Config.death.reviveRange }) ~= nil
end

---Pure eligibility check: is `targetState` revivable at all, and has enough
---time passed since the last attempt on this same target (Config.death.
---reviveInterval) to allow another one -- the cooldown exists so a failed
---CPR round can't be retried instantly, without needing per-attempt
---minigame difficulty scaling to enforce pacing.
---@param targetState "alive"|"laststand"|"dead"
---@param lastAttempt integer|nil os.time() of the last attempt, or nil
---@param now integer os.time()
---@return boolean eligible
---@return string|nil reason
function Revive.eligibility(targetState, lastAttempt, now)
    if targetState == 'alive' then
        return false, Kora.lang('error.not_down')
    end

    if lastAttempt then
        local elapsed = (now - lastAttempt) * 1000
        if elapsed < Config.death.reviveInterval then
            return false, Kora.lang('error.another_reviver')
        end
    end

    return true, nil
end

---@param src integer
---@return boolean
local function isOnDutyEMS(src)
    local job = Core:getJob(src)
    return job ~= nil and job.name == Config.job.name and job.onduty == true
end

---Called once the reviver's OWN client reports a completed CPR minigame.
---Re-validates everything server-side (job/duty, item, target state, cooldown)
---rather than trusting the client's "I won the minigame" claim alone -- the
---minigame's pass/fail is already server-validated by Kora.minigames itself,
---but job/duty/item/target-state can all have changed in the meantime.
---@param src integer The reviver.
---@param targetSrc integer The patient.
---@param success boolean Whether the reviver's minigame attempt succeeded.
---@return boolean revived
---@return string|nil reason
function Revive.complete(src, targetSrc, success)
    if not isOnDutyEMS(src) then
        return false, Kora.lang('error.on_duty_paramedic')
    end
    if not Core:hasItem(src, 'defibrillator') then
        return false, Kora.lang('error.no_defibrillator')
    end
    if not nearby(src, targetSrc) then
        return false, Kora.lang('error.patient_too_far')
    end

    local targetState = Death.getState(targetSrc)
    local eligible, reason = Revive.eligibility(targetState, lastAttemptAt[targetSrc], os.time())
    if not eligible then
        return false, reason
    end

    lastAttemptAt[targetSrc] = os.time()

    if not success then
        Kora.bridge.sendNotify(
            src,
            { title = Kora.lang('title.ems'), message = Kora.lang('ui.cpr_failed'), type = 'error' }
        )
        return false, Kora.lang('error.cpr_minigame')
    end

    local removed, removeErr = Core:removeItem(src, 'defibrillator', 1, nil, 'field-revive')
    if not removed then
        return false, removeErr or Kora.lang('error.no_defibrillator')
    end
    Death.reviveInField(targetSrc, Config.death.minimumRevive)

    Kora.bridge.sendNotify(
        src,
        { title = Kora.lang('title.ems'), message = Kora.lang('ui.stabilised'), type = 'success' }
    )
    TriggerEvent('kora_ambulance:server:onPlayerRevivedBy', targetSrc, src)

    return true, nil
end

local function clearAction(src)
    local action = actionsBySrc[src]
    if not action then
        return
    end
    actionsBySrc[src] = nil
    if actionOwnerByTarget[action.target] == src then
        actionOwnerByTarget[action.target] = nil
    end
end

Kora.callback.register('kora_ambulance:server:beginRevive', function(src, targetSrc)
    targetSrc = tonumber(targetSrc)
    if not targetSrc or targetSrc == src then
        return nil, Kora.lang('error.invalid_patient')
    end

    local now = GetGameTimer()
    local current = actionsBySrc[src]
    if current and current.expiresAt < now then
        clearAction(src)
    end

    local owner = actionOwnerByTarget[targetSrc]
    local ownedAction = owner and actionsBySrc[owner]
    if ownedAction and ownedAction.expiresAt < now then
        clearAction(owner)
    end

    if actionsBySrc[src] then
        return nil, Kora.lang('error.revive_progress')
    end
    if actionOwnerByTarget[targetSrc] then
        return nil, Kora.lang('error.another_reviver')
    end
    if not isOnDutyEMS(src) then
        return nil, Kora.lang('error.on_duty_paramedic')
    end
    if not Core:hasItem(src, 'defibrillator') then
        return nil, Kora.lang('error.no_defibrillator')
    end
    if not nearby(src, targetSrc) then
        return nil, Kora.lang('error.patient_too_far')
    end
    local eligible, reason = Revive.eligibility(Death.getState(targetSrc), lastAttemptAt[targetSrc], os.time())
    if not eligible then
        return nil, reason
    end

    local token = ('%s:%s:%s:%s'):format(src, targetSrc, GetGameTimer(), math.random(100000, 999999))
    local authorization = Kora.minigames.authorizeProof(src, 'mash', {
        requiredPresses = 15,
        timeLimit = 8000,
        attempts = 1,
    })
    if not authorization then
        return nil, Kora.lang('error.cpr_authorize')
    end

    actionsBySrc[src] = {
        token = token,
        target = targetSrc,
        authorization = authorization,
        expiresAt = GetGameTimer() + Config.death.reviveActionTtl,
    }
    actionOwnerByTarget[targetSrc] = src
    -- `false`, not nil: a nil hole in a multi-value return is dropped crossing
    -- the kora_lib export/funcref boundary, which silently lost `authorization`.
    return token, false, authorization
end)

Kora.events.register('kora_ambulance:server:completeRevive', function(src, targetSrc, token, proof)
    local action = actionsBySrc[src]
    targetSrc = tonumber(targetSrc)
    if not action or action.target ~= targetSrc or action.token ~= token then
        return
    end
    clearAction(src)
    if action.expiresAt < GetGameTimer() then
        return
    end
    if not Kora.minigames.consumeProof(src, proof, 'mash', action.authorization) then
        lastAttemptAt[targetSrc] = os.time()
        Kora.bridge.sendNotify(
            src,
            { title = Kora.lang('title.ems'), message = Kora.lang('ui.cpr_failed'), type = 'error' }
        )
        return
    end
    local revived, reason = Revive.complete(src, targetSrc, true)
    if not revived and reason then
        Kora.bridge.sendNotify(src, { title = Kora.lang('title.ems'), message = reason, type = 'error' })
    end
end)

AddEventHandler('playerDropped', function()
    clearAction(source)
    local owner = actionOwnerByTarget[source]
    if owner then
        clearAction(owner)
    end
    lastAttemptAt[source] = nil
end)

-- Inventory "Use" on the defibrillator: kora_inventory only offers a working Use
-- when a handler is registered (otherwise "no useable registered"). Picks the
-- nearest downed patient in Config.death.reviveRange and asks the user's client
-- to start the normal CPR flow; beginRevive/completeRevive re-validate duty,
-- item and patient, and only a successful revive consumes the item.
if Config.defibrillator and Config.defibrillator.useable then
    Core:createUseable('defibrillator', function(src)
        if not isOnDutyEMS(src) then
            Kora.bridge.sendNotify(
                src,
                { title = Kora.lang('title.ems'), message = Kora.lang('error.only_on_duty_defib'), type = 'error' }
            )
            return false
        end

        local best, bestDistance
        for _, id in ipairs(GetPlayers()) do
            local target = tonumber(id)
            if target and target ~= src and Death.getState(target) ~= 'alive' and nearby(src, target) then
                local a, b = GetEntityCoords(GetPlayerPed(src)), GetEntityCoords(GetPlayerPed(target))
                local distance = #(a - b)
                if not bestDistance or distance < bestDistance then
                    best, bestDistance = target, distance
                end
            end
        end

        if not best then
            Kora.bridge.sendNotify(
                src,
                { title = Kora.lang('title.ems'), message = Kora.lang('error.no_patient_defib'), type = 'warning' }
            )
            return false
        end

        TriggerClientEvent('kora_ambulance:client:reviveRequested', src, best)
    end)
end
