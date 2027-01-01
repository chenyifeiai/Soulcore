-- ============================================================================
-- 05_BotAutonomousLife.lua
-- 灵魂之核（Soulcore）：V1.5 第一批 — 主机器人自主生活状态推进与家园/小岛桥接引擎
--
-- 职责：
--   1. 每 30 秒执行一次有界 tick（单次最多处理 MAX_BOTS_PER_TICK=8 个主机器人），
--      绝不遍历全服在线玩家列表，绝不调用 AI / LLM。
--   2. 即使当前没有真人在线，也持续按时间窗、作息偏好、人格/职业和精力/情绪边界
--      推进主机器人的自主生活状态（rest_home / farm / workshop / camp / patrol / social_idle）。
--   3. 优先通过公开接口安全接入已有家园/小岛能力（接口缺失或报错时一律 fail-open）：
--      - _G.SoulcoreIslandLife (GetScheduleState / MatchJobBehavior / TickAltBehavior)
--      - _G.SoulcoreGetHomesteadRestInfo (accId, botGuid)
--      - _G.SoulcoreHomesteadBridge (getAccountCampInfo / isPlayerInCampOrHome)
--   4. 所有生活事件均基于真实状态推进结果，以幂等 source_id 写入 soulcore_bot_life_events
--      (confirmed=1)；不在 Lua 侧发台词刷屏，真人上线后由聊天系统自然引用。
-- ============================================================================

local TICK_INTERVAL_MS    = 30000 -- ~30s bounded autonomous life tick
local MAX_BOTS_PER_TICK   = 8     -- hard per-tick cap across all bots
local ACTION_SLOT_SEC     = 180   -- 3-minute idempotency slot bucket
local MIN_ENERGY          = 0
local MAX_ENERGY          = 100
local MIN_MOOD            = 0
local MAX_MOOD            = 100
local LOW_ENERGY_REST     = 25
local SLEEPY_ENERGY_REST  = 45
local LOW_MOOD_RELAX      = 30

local STAND_STATE_STAND   = 0
local STAND_STATE_SIT     = 1
local EMOTE_STATE_NONE    = 0
local EMOTE_STATE_WORK    = 173

local ALLOWED_ACTIONS = {
    rest_home   = true,
    farm        = true,
    workshop    = true,
    camp        = true,
    patrol      = true,
    social_idle = true,
}

local ACTION_SPEC = {
    rest_home = {
        eventType   = "homestead_rest",
        durationSec = 300,
        dEnergy     = 24,
        dMood       = 10,
        standState  = STAND_STATE_SIT,
        emoteState  = EMOTE_STATE_NONE,
    },
    farm = {
        eventType   = "homestead_farm",
        durationSec = 240,
        dEnergy     = -10,
        dMood       = 6,
        standState  = STAND_STATE_STAND,
        emoteState  = EMOTE_STATE_NONE,
    },
    workshop = {
        eventType   = "homestead_workshop",
        durationSec = 240,
        dEnergy     = -12,
        dMood       = 5,
        standState  = STAND_STATE_STAND,
        emoteState  = EMOTE_STATE_WORK,
    },
    camp = {
        eventType   = "camp_rest",
        durationSec = 240,
        dEnergy     = 16,
        dMood       = 8,
        standState  = STAND_STATE_SIT,
        emoteState  = EMOTE_STATE_NONE,
    },
    patrol = {
        eventType   = "patrol",
        durationSec = 210,
        dEnergy     = -14,
        dMood       = 3,
        standState  = STAND_STATE_STAND,
        emoteState  = EMOTE_STATE_NONE,
    },
    social_idle = {
        eventType   = "social_idle",
        durationSec = 180,
        dEnergy     = 6,
        dMood       = 12,
        standState  = STAND_STATE_STAND,
        emoteState  = EMOTE_STATE_NONE,
    },
}

-- 默认作息提示映射（当数据库无 schedule_hint 时按 archetype 稳定推导）
local DEFAULT_SCHEDULE_BY_ARCH = {
    crafter_gatherer = "早起干活",
    casual_collector = "早起采风",
    guild_elder      = "白天常驻",
    goblin_trader    = "白天盯盘",
    raider           = "夜晚开荒",
    pvper            = "夜战活跃",
    world_ganker     = "深夜巡游",
    dungeoneer       = "晚间下本",
    leveler          = "早起清任务",
}

local SIDE_JOB_BY_ARCH = {
    crafter_gatherer = "锻造打铁",
    casual_collector = "草药园丁",
    guild_elder      = "账房学者",
    goblin_trader    = "账房学者",
    raider           = "篝火厨师",
    pvper            = "巡林哨卫",
    world_ganker     = "巡林哨卫",
    dungeoneer       = "巡林哨卫",
    leveler          = "垂钓渔夫",
}

-- 幂等建表（只新增 V1.5 独立表，绝不修改任何旧业务表）
local function ensureLifeTables()
    if not CharDBExecute then return end
    CharDBExecute([[
CREATE TABLE IF NOT EXISTS `soulcore_bot_life_state` (
  `bot_guid` int unsigned NOT NULL,
  `archetype` varchar(32) NOT NULL DEFAULT '',
  `schedule_hint` varchar(32) NOT NULL DEFAULT '',
  `life_state` varchar(32) NOT NULL DEFAULT 'social_idle',
  `energy` tinyint unsigned NOT NULL DEFAULT 80,
  `mood` tinyint unsigned NOT NULL DEFAULT 75,
  `home_account_id` int unsigned NOT NULL DEFAULT 0,
  `next_action_at` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `last_action` varchar(64) NOT NULL DEFAULT '',
  `updated_at` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`bot_guid`),
  KEY `idx_life_next_action` (`next_action_at`),
  KEY `idx_life_state` (`life_state`),
  KEY `idx_life_home_acc` (`home_account_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
]])
    CharDBExecute([[
CREATE TABLE IF NOT EXISTS `soulcore_bot_life_events` (
  `id` bigint unsigned NOT NULL AUTO_INCREMENT,
  `source_id` varchar(64) NOT NULL,
  `bot_guid` int unsigned NOT NULL,
  `player_guid` int unsigned NOT NULL DEFAULT 0,
  `account_id` int unsigned NOT NULL DEFAULT 0,
  `event_type` varchar(32) NOT NULL DEFAULT 'life_action',
  `action_key` varchar(32) NOT NULL,
  `summary` varchar(255) NOT NULL DEFAULT '',
  `confirmed` tinyint unsigned NOT NULL DEFAULT 1,
  `created_at` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_life_event_source` (`source_id`),
  KEY `idx_life_ev_bot_conf_created` (`bot_guid`, `confirmed`, `created_at`),
  KEY `idx_life_ev_acc_created` (`account_id`, `created_at`),
  KEY `idx_life_ev_created` (`created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
]])
end

pcall(ensureLifeTables)

-- ============================================================================
-- 1. 基础安全工具
-- ============================================================================
local function sqlEsc(s, maxLen)
    s = tostring(s or "")
    s = s:gsub("%z", ""):gsub("[%c]", " ")
    s = s:gsub("\\", "\\\\"):gsub("'", "\\'"):gsub('"', '\\"')
    local lim = maxLen or 180
    if #s > lim then
        s = s:sub(1, lim)
        local sl = s:match("(\\+)$")
        if sl and (#sl % 2 == 1) then
            s = s:sub(1, #s - 1)
        end
    end
    return s
end

local function clampMetric(val, lo, hi)
    local n = tonumber(val)
    if not n or n ~= n then
        n = lo
    end
    n = math.floor(n + 0.5)
    if n < lo then return lo end
    if n > hi then return hi end
    return n
end

local function resolvePlayer(guidLow)
    if not guidLow or guidLow <= 0 then return nil end
    if type(GetPlayerGUID) == "function" then
        local okFull, full = pcall(GetPlayerGUID, guidLow)
        if okFull and full and type(GetPlayerByGUID) == "function" then
            local okP, p = pcall(GetPlayerByGUID, full)
            if okP then return p end
        end
    end
    if type(GetPlayerByGUID) == "function" then
        local okP, p = pcall(GetPlayerByGUID, guidLow)
        if okP then return p end
    end
    return nil
end

local function isBotBusyWithHumanOrCombat(bot)
    if not bot then return false end
    local okW, inWorld = pcall(function() return bot:IsInWorld() end)
    if not okW or not inWorld then return false end

    local okAlive, alive = pcall(function() return bot:IsAlive() end)
    if okAlive and not alive then return true end

    local okCombat, inCombat = pcall(function() return bot:IsInCombat() end)
    if okCombat and inCombat then return true end

    local okBg, inBg = pcall(function() return bot.InBattleground and bot:InBattleground() end)
    if okBg and inBg then return true end

    local okMap, map = pcall(function() return bot.GetMap and bot:GetMap() end)
    if okMap and map then
        local okDg, isDg = pcall(function() return map.IsDungeon and map:IsDungeon() end)
        if okDg and isDg then return true end
    end

    -- 在队里陪真人时绝不打断
    local okGrp, grp = pcall(function() return bot.GetGroup and bot:GetGroup() end)
    if okGrp and grp and grp.GetMembers then
        local okM, members = pcall(grp.GetMembers, grp)
        if okM and type(members) == "table" then
            local BH = _G.SoulcoreBotHumanize
            for _, m in pairs(members) do
                if m and m ~= bot then
                    local isReal = false
                    if BH and type(BH.isRealPlayer) == "function" then
                        local okR, r = pcall(BH.isRealPlayer, m)
                        if okR and r then isReal = true end
                    else
                        local okB, bflag = pcall(function()
                            if m.IsPlayerbot and m:IsPlayerbot() then return true end
                            if m.IsBot and m:IsBot() then return true end
                            return false
                        end)
                        if okB and not bflag then isReal = true end
                    end
                    if isReal then
                        return true
                    end
                end
            end
        end
    end
    return false
end

-- ============================================================================
-- 2. 公开接口桥接（全部 fail-open，接口不存在或报错时平稳回退）
-- ============================================================================
local function getScheduleState(scheduleHint, hour)
    local hint = tostring(scheduleHint or "")
    local h = clampMetric(hour, 0, 23)
    local il = _G.SoulcoreIslandLife
    if type(il) == "table" and type(il.GetScheduleState) == "function" then
        local ok, st, factor = pcall(il.GetScheduleState, hint, h)
        if ok and type(st) == "string" and st ~= "" then
            return st, tonumber(factor) or 0.75, true
        end
    end
    local isNightOwl = string.find(hint, "夜", 1, true)
        or string.find(hint, "凌晨", 1, true)
        or string.find(hint, "晚", 1, true)
    local isEarly = string.find(hint, "清", 1, true)
        or string.find(hint, "早", 1, true)
        or string.find(hint, "白", 1, true)
    if isNightOwl and (h >= 20 or h < 4) then
        return "active", 1.0, false
    elseif isEarly and (h >= 6 and h < 14) then
        return "active", 1.0, false
    elseif (h >= 1 and h < 6) and not isNightOwl then
        return "sleepy", 0.35, false
    end
    return "normal", 0.75, false
end

local function probeIslandLifeBehavior(botGuid, botName, sideJob, scheduleHint, hour, now)
    local il = _G.SoulcoreIslandLife
    if type(il) ~= "table" then
        return nil
    end
    if type(il.TickAltBehavior) == "function" then
        local card = {
            guid          = botGuid,
            char_name     = botName or "",
            side_job      = sideJob or "",
            schedule_hint = scheduleHint or "",
        }
        local ok, res = pcall(il.TickAltBehavior, card, hour, now)
        if ok and type(res) == "table" then
            return res
        end
    end
    if type(il.MatchJobBehavior) == "function" then
        local ok, beh = pcall(il.MatchJobBehavior, sideJob or "")
        if ok and type(beh) == "table" then
            return { job_key = beh.key, emote = beh.emote }
        end
    end
    return nil
end

local function probeHomesteadRestInfo(homeAccountId, botGuid)
    local accId = tonumber(homeAccountId) or 0
    if accId <= 0 then
        return 0, false, false
    end
    local fn = _G.SoulcoreGetHomesteadRestInfo
    if type(fn) ~= "function" then
        return 0, false, false
    end
    local ok, score, hasBed = pcall(fn, accId, botGuid)
    if not ok then
        return 0, false, false
    end
    return math.max(0, tonumber(score) or 0), (hasBed == true), true
end

local function probeHomesteadBridge(homeAccountId, liveBot)
    local out = {
        usedBridge = false,
        hasCamp    = false,
        inHome     = false,
        inCamp     = false,
        where      = "world",
    }
    local br = _G.SoulcoreHomesteadBridge
    if type(br) ~= "table" then
        return out
    end
    local accId = tonumber(homeAccountId) or 0
    local campInfo = nil
    if accId > 0 and type(br.getAccountCampInfo) == "function" then
        local ok, info = pcall(br.getAccountCampInfo, accId)
        if ok and type(info) == "table" then
            out.usedBridge = true
            campInfo = info
            out.hasCamp = (info.hasCamp == true)
        end
    end
    if liveBot and type(br.isPlayerInCampOrHome) == "function" then
        local ok, inSafe, where = pcall(br.isPlayerInCampOrHome, liveBot, campInfo)
        if ok then
            out.usedBridge = true
            out.where = tostring(where or "world")
            if inSafe and out.where == "homestead" then
                out.inHome = true
            elseif inSafe and out.where == "camp" then
                out.inCamp = true
            end
        end
    end
    return out
end

-- ============================================================================
-- 3. 时间窗 × 作息 × 人格/职业 × 状态边界 动作选择器
-- ============================================================================
local function chooseLifeAction(ctx)
    local hour         = clampMetric(ctx.hour, 0, 23)
    local scheduleHint = tostring(ctx.schedule_hint or "")
    local archetype    = tostring(ctx.archetype or "")
    local classId      = tonumber(ctx.class_id) or 0
    local energy       = clampMetric(ctx.energy, MIN_ENERGY, MAX_ENERGY)
    local mood         = clampMetric(ctx.mood, MIN_MOOD, MAX_MOOD)
    local hasHome      = (ctx.has_home == true) or ((tonumber(ctx.home_account_id) or 0) > 0)
    local hasCamp      = (ctx.has_camp == true)
    local islandJobKey = tostring(ctx.island_job_key or "")

    local schedState = ctx.schedule_state
    if not schedState or schedState == "" then
        schedState = getScheduleState(scheduleHint, hour)
    end

    -- 1. 硬状态边界：低精力或深夜犯困时强制休整
    if energy <= LOW_ENERGY_REST then
        return hasHome and "rest_home" or "camp"
    end
    if schedState == "sleepy" and energy <= SLEEPY_ENERGY_REST then
        return hasHome and "rest_home" or "camp"
    end

    -- 2. 低情绪且精力尚可：优先放松社交或烤火
    if mood <= LOW_MOOD_RELAX then
        if hasCamp or not hasHome then
            return (hour >= 18 or hour < 6) and "camp" or "social_idle"
        end
        return "social_idle"
    end

    -- 3. 深夜/凌晨时间窗（非夜猫子归家/营地歇息）
    if schedState == "sleepy" then
        return hasHome and "rest_home" or "camp"
    end
    if hour == 23 or hour == 0 then
        local isNightOwl = string.find(scheduleHint, "夜", 1, true)
            or string.find(scheduleHint, "凌晨", 1, true)
            or string.find(scheduleHint, "晚", 1, true)
        if not isNightOwl then
            return hasHome and "rest_home" or "camp"
        end
    end

    -- 4. 晨间窗（06-10）：家园耕作/工坊打理/早巡
    if hour >= 6 and hour < 11 then
        if islandJobKey == "forging" or archetype == "crafter_gatherer" or archetype == "goblin_trader" then
            return "workshop"
        elseif islandJobKey == "herbal" or islandJobKey == "fishing" or archetype == "casual_collector" or hasHome then
            return "farm"
        elseif classId == 1 or classId == 2 or classId == 3 or classId == 4 or classId == 6 then
            return "patrol"
        end
        return "camp"
    end

    -- 5. 白天主活跃窗（11-17）：按人格、小岛分工与职业分流
    if hour >= 11 and hour < 18 then
        if islandJobKey == "forging" or archetype == "crafter_gatherer" or archetype == "goblin_trader" then
            return "workshop"
        elseif islandJobKey == "herbal" or archetype == "casual_collector" then
            return hasHome and "farm" or "social_idle"
        elseif archetype == "guild_elder" then
            return "social_idle"
        elseif archetype == "pvper" or archetype == "world_ganker" or archetype == "raider" or archetype == "dungeoneer" then
            return "patrol"
        elseif classId == 1 or classId == 2 or classId == 3 or classId == 4 or classId == 6 then
            return "patrol"
        elseif classId == 11 or classId == 7 then
            return "farm"
        end
        return "social_idle"
    end

    -- 6. 傍晚与夜间社交窗（18-22）
    if hour >= 18 and hour < 23 then
        if archetype == "crafter_gatherer" or islandJobKey == "forging" then
            return "workshop"
        elseif archetype == "guild_elder" or archetype == "casual_collector" then
            return "social_idle"
        elseif hasCamp or archetype == "raider" or archetype == "dungeoneer" then
            return "camp"
        elseif archetype == "pvper" or archetype == "world_ganker" then
            return "patrol"
        end
        return "social_idle"
    end

    -- 7. 夜猫子凌晨活跃窗（01-05 且 schedState == "active"）
    if archetype == "crafter_gatherer" then
        return "workshop"
    elseif archetype == "pvper" or archetype == "world_ganker" or archetype == "dungeoneer" then
        return "patrol"
    end
    return hasCamp and "camp" or "social_idle"
end

local function applyActionTransition(actionKey, energy, mood, comfortScore, hasBed)
    local spec = ACTION_SPEC[actionKey] or ACTION_SPEC.social_idle
    local dEnergy = spec.dEnergy
    local dMood = spec.dMood
    if actionKey == "rest_home" then
        if hasBed then
            dEnergy = dEnergy + 8
            dMood = dMood + 4
        end
        if (tonumber(comfortScore) or 0) >= 40 then
            dEnergy = dEnergy + 6
            dMood = dMood + 4
        end
    end
    local nextEnergy = clampMetric((tonumber(energy) or 80) + dEnergy, MIN_ENERGY, MAX_ENERGY)
    local nextMood = clampMetric((tonumber(mood) or 75) + dMood, MIN_MOOD, MAX_MOOD)
    return nextEnergy, nextMood, spec.durationSec, spec.eventType
end

local function buildActionSummary(actionKey, ctx)
    local comfortScore = tonumber(ctx.comfort_score) or 0
    local hasBed = (ctx.has_bed == true)
    local inHome = (ctx.in_home == true)
    local inCamp = (ctx.in_camp == true)
    if actionKey == "rest_home" then
        if hasBed and comfortScore > 0 then
            return string.format("回暗月家园自己的床上歇了会儿（舒适度%d）", comfortScore)
        elseif inHome or comfortScore > 0 then
            return "在暗月家园院子里歇了会儿养神"
        end
        return "回住处歇了会儿恢复精力"
    elseif actionKey == "farm" then
        if (tonumber(ctx.home_account_id) or 0) > 0 then
            return "去家园菜园浇水打理草药和作物"
        end
        return "在野外顺手采了些草药和杂物"
    elseif actionKey == "workshop" then
        return "在工坊铁砧边敲打整备装备和材料"
    elseif actionKey == "camp" then
        if inCamp or ctx.has_camp then
            return "在营地篝火旁坐下烤火整备补给"
        end
        return "找了个避风营地歇脚整理背包"
    elseif actionKey == "patrol" then
        return "在附近路口和野外巡逻转了一圈"
    end
    return "在城里广场和旅店附近闲逛歇脚"
end

local function buildEventSourceId(botGuid, now, actionKey)
    local slot = math.floor((tonumber(now) or os.time()) / ACTION_SLOT_SEC)
    return string.format("life:%u:%u:%s", tonumber(botGuid) or 0, slot, tostring(actionKey or "social_idle"))
end

-- 对在世界且空闲的在线机器人应用轻量真实动作姿态（不发台词，不干扰真人）
local function applyLightweightWorldAction(liveBot, actionKey)
    if not liveBot then return false end
    local spec = ACTION_SPEC[actionKey]
    if not spec then return false end
    local applied = false
    if liveBot.EmoteState then
        local ok = pcall(liveBot.EmoteState, liveBot, spec.emoteState)
        if ok then applied = true end
    end
    if liveBot.SetStandState then
        local ok = pcall(liveBot.SetStandState, liveBot, spec.standState)
        if ok then applied = true end
    end
    return applied
end

-- ============================================================================
-- 4. 单机器人状态推进与持久化（有真实状态落库依据才写事件）
-- ============================================================================
local function persistBotLifeState(botGuid, archetype, scheduleHint, actionKey, energy, mood, homeAccId, durationSec)
    if not CharDBExecute then return false end
    local dur = math.max(60, math.floor(tonumber(durationSec) or 180))
    local sql = string.format(
        "INSERT INTO soulcore_bot_life_state "
        .. "(bot_guid, archetype, schedule_hint, life_state, energy, mood, home_account_id, next_action_at, last_action) "
        .. "VALUES (%u, '%s', '%s', '%s', %u, %u, %u, DATE_ADD(NOW(), INTERVAL %u SECOND), '%s') "
        .. "ON DUPLICATE KEY UPDATE "
        .. "archetype=VALUES(archetype), schedule_hint=VALUES(schedule_hint), "
        .. "life_state=VALUES(life_state), energy=VALUES(energy), mood=VALUES(mood), "
        .. "home_account_id=VALUES(home_account_id), next_action_at=VALUES(next_action_at), "
        .. "last_action=VALUES(last_action)",
        botGuid,
        sqlEsc(archetype, 32),
        sqlEsc(scheduleHint, 32),
        sqlEsc(actionKey, 32),
        clampMetric(energy, MIN_ENERGY, MAX_ENERGY),
        clampMetric(mood, MIN_MOOD, MAX_MOOD),
        math.max(0, tonumber(homeAccId) or 0),
        dur,
        sqlEsc(actionKey, 64)
    )
    local ok = pcall(CharDBExecute, sql)
    return ok
end

local function recordConfirmedLifeEvent(sourceId, botGuid, accountId, eventType, actionKey, summary)
    if not CharDBExecute then return false end
    if not sourceId or sourceId == "" or not ALLOWED_ACTIONS[actionKey] then
        return false
    end
    local sql = string.format(
        "INSERT IGNORE INTO soulcore_bot_life_events "
        .. "(source_id, bot_guid, player_guid, account_id, event_type, action_key, summary, confirmed) "
        .. "VALUES ('%s', %u, 0, %u, '%s', '%s', '%s', 1)",
        sqlEsc(sourceId, 64),
        botGuid,
        math.max(0, tonumber(accountId) or 0),
        sqlEsc(eventType, 32),
        sqlEsc(actionKey, 32),
        sqlEsc(summary, 240)
    )
    local ok = pcall(CharDBExecute, sql)
    return ok
end

local function processBotLife(row, now, hour)
    local botGuid = tonumber(row.bot_guid) or 0
    if botGuid <= 0 then
        return nil, "invalid_guid"
    end

    local liveBot = resolvePlayer(botGuid)
    if liveBot and isBotBusyWithHumanOrCombat(liveBot) then
        return nil, "busy"
    end

    local archetype = tostring(row.archetype or "")
    local scheduleHint = tostring(row.schedule_hint or "")
    if scheduleHint == "" then
        scheduleHint = DEFAULT_SCHEDULE_BY_ARCH[archetype] or "白天常驻"
    end
    local sideJob = SIDE_JOB_BY_ARCH[archetype] or "巡林哨卫"
    local homeAccId = math.max(0, tonumber(row.home_account_id) or 0)
    local curEnergy = clampMetric(row.energy ~= nil and row.energy or 80, MIN_ENERGY, MAX_ENERGY)
    local curMood   = clampMetric(row.mood ~= nil and row.mood or 75, MIN_MOOD, MAX_MOOD)

    -- 优先调用三个公开接口，任何接口缺失或异常均 fail-open
    local schedState, schedFactor, usedIslandSchedule = getScheduleState(scheduleHint, hour)
    local islandAct = probeIslandLifeBehavior(botGuid, row.bot_name or "", sideJob, scheduleHint, hour, now)
    local comfortScore, hasBed, usedRestInfo = probeHomesteadRestInfo(homeAccId, botGuid)
    local bridgeInfo = probeHomesteadBridge(homeAccId, liveBot)

    local hasHome = (homeAccId > 0) or bridgeInfo.inHome or hasBed or (comfortScore > 0)
    local actionKey = chooseLifeAction({
        hour            = hour,
        schedule_hint   = scheduleHint,
        schedule_state  = schedState,
        archetype       = archetype,
        class_id        = row.class_id or 0,
        energy          = curEnergy,
        mood            = curMood,
        home_account_id = homeAccId,
        has_home        = hasHome,
        has_camp        = bridgeInfo.hasCamp or bridgeInfo.inCamp,
        island_job_key  = islandAct and islandAct.job_key or "",
    })
    if not ALLOWED_ACTIONS[actionKey] then
        actionKey = "social_idle"
    end

    local nextEnergy, nextMood, durationSec, eventType = applyActionTransition(
        actionKey, curEnergy, curMood, comfortScore, hasBed
    )

    -- 在线空闲机器人应用轻量世界姿态（离线或不在场时同样基于真实状态机推进）
    local worldApplied = applyLightweightWorldAction(liveBot, actionKey)

    local stateSaved = persistBotLifeState(
        botGuid, archetype, scheduleHint, actionKey, nextEnergy, nextMood, homeAccId, durationSec
    )
    if not stateSaved then
        return nil, "state_persist_failed"
    end

    local summary = buildActionSummary(actionKey, {
        comfort_score   = comfortScore,
        has_bed         = hasBed,
        in_home         = bridgeInfo.inHome,
        in_camp         = bridgeInfo.inCamp,
        has_camp        = bridgeInfo.hasCamp,
        home_account_id = homeAccId,
    })
    local sourceId = buildEventSourceId(botGuid, now, actionKey)
    local eventSaved = recordConfirmedLifeEvent(sourceId, botGuid, homeAccId, eventType, actionKey, summary)

    return {
        bot_guid         = botGuid,
        action_key       = actionKey,
        event_type       = eventType,
        energy           = nextEnergy,
        mood             = nextMood,
        duration_sec     = durationSec,
        source_id        = sourceId,
        summary          = summary,
        world_applied    = worldApplied,
        state_saved      = stateSaved,
        event_saved      = eventSaved,
        used_island_life = usedIslandSchedule or (islandAct ~= nil),
        used_rest_info   = usedRestInfo,
        used_bridge      = bridgeInfo.usedBridge,
        schedule_state   = schedState,
        schedule_factor  = schedFactor,
    }, nil
end

-- ============================================================================
-- 5. 有界 30 秒 Tick（无真人在线时同样稳定推进主机器人生活状态）
-- ============================================================================
local function fetchDueBots(limit)
    if not CharDBQuery then return {} end
    local cap = math.max(1, math.min(math.floor(tonumber(limit) or MAX_BOTS_PER_TICK), MAX_BOTS_PER_TICK))
    local sql = string.format(
        "SELECT r.bot_guid, r.bot_name, r.archetype, "
        .. "COALESCE(c.class, 0) AS class_id, "
        .. "COALESCE(ls.schedule_hint, '') AS schedule_hint, "
        .. "COALESCE(ls.energy, 80) AS energy, "
        .. "COALESCE(ls.mood, 75) AS mood, "
        .. "COALESCE(ls.home_account_id, 0) AS home_account_id, "
        .. "COALESCE(ls.life_state, 'social_idle') AS life_state "
        .. "FROM soulcore_bot_regulars r "
        .. "LEFT JOIN characters c ON c.guid = r.bot_guid "
        .. "LEFT JOIN soulcore_bot_life_state ls ON ls.bot_guid = r.bot_guid "
        .. "WHERE ls.bot_guid IS NULL OR ls.next_action_at <= NOW() "
        .. "ORDER BY COALESCE(ls.next_action_at, '1970-01-01 00:00:00') ASC, r.bot_guid ASC "
        .. "LIMIT %u",
        cap
    )
    local ok, q = pcall(CharDBQuery, sql)
    if not ok or not q then
        return {}
    end
    local rows = {}
    repeat
        table.insert(rows, {
            bot_guid        = q:GetUInt32(0) or 0,
            bot_name        = q:GetString(1) or "",
            archetype       = q:GetString(2) or "",
            class_id        = q:GetUInt32(3) or 0,
            schedule_hint   = q:GetString(4) or "",
            energy          = q:GetUInt32(5) or 80,
            mood            = q:GetUInt32(6) or 75,
            home_account_id = q:GetUInt32(7) or 0,
            life_state      = q:GetString(8) or "social_idle",
        })
        if #rows >= cap then
            break
        end
    until not q:NextRow()
    return rows
end

local function tickAutonomousLife(nowOverride, hourOverride)
    local now = tonumber(nowOverride) or os.time()
    local hour = (hourOverride ~= nil) and clampMetric(hourOverride, 0, 23) or (tonumber(os.date("%H", now)) or 12)
    local rows = fetchDueBots(MAX_BOTS_PER_TICK)
    local processed = 0
    local results = {}
    for i = 1, math.min(#rows, MAX_BOTS_PER_TICK) do
        local ok, res = pcall(processBotLife, rows[i], now, hour)
        if ok and res then
            processed = processed + 1
            table.insert(results, res)
        elseif not ok then
            print(string.format("[Soulcore] V1.5 processBotLife error guid=%u: %s", tonumber(rows[i].bot_guid) or 0, tostring(res)))
        end
    end
    return processed, results
end

if CreateLuaEvent then
    CreateLuaEvent(function()
        local ok, result = pcall(tickAutonomousLife)
        if not ok then
            print(string.format("[Soulcore] V1.5 tick error: %s", tostring(result)))
        end
    end, TICK_INTERVAL_MS, 0)
end

-- 导出给离线单测与跨脚本只读诊断
_G.SoulcoreBotAutonomousLife = {
    TICK_INTERVAL_MS     = TICK_INTERVAL_MS,
    MAX_BOTS_PER_TICK    = MAX_BOTS_PER_TICK,
    ACTION_SLOT_SEC      = ACTION_SLOT_SEC,
    ALLOWED_ACTIONS      = ALLOWED_ACTIONS,
    ACTION_SPEC          = ACTION_SPEC,
    clampMetric          = clampMetric,
    getScheduleState     = getScheduleState,
    chooseLifeAction     = chooseLifeAction,
    applyActionTransition = applyActionTransition,
    buildActionSummary   = buildActionSummary,
    buildEventSourceId   = buildEventSourceId,
    processBotLife       = processBotLife,
    fetchDueBots         = fetchDueBots,
    tickAutonomousLife   = tickAutonomousLife,
}

print(string.format(
    "[Soulcore] 05_BotAutonomousLife v1.5 loaded (interval=%dms, maxPerTick=%d, AI=OFF)",
    TICK_INTERVAL_MS, MAX_BOTS_PER_TICK
))

