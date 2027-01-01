-- ============================================================================
-- 04_BotLivingCommitments.lua
-- 灵魂之核（Soulcore）：活世界第一期 — 话语 ↔ 行为双向履约与自然中断兜底引擎
--
-- 职责：
--   1. 执行 soulcore_bot_commitments 中 status='executing' 的真实承诺单：
--      - trade_sell：核对机器人真实背包物品 & 玩家金币 -> 原子扣款移货（包满走邮寄）
--      - trade_buy ：核对玩家背包材料 & 机器人真实金币 & 每日防薅上限 -> 原子结账收货
--      - lfg_real / quest_help：登记同行陪伴状态，联动中断恢复
--   2. 自然中断兜底（挂机提醒/超时告别、退队/下线回收租赁、副本灭团鼓励与休整提示）
--   3. 诊断命令：.活世界 / .living 查看实时承诺单与当日交易账本
--
-- 硬护栏：
--   - 仅遍历 BH.forEachRealPlayer（零 4,800 人全量 GetPlayersInWorld 扫描）
--   - 每日单玩家机器人收购上限 200G / 最多 10 笔，防薅羊毛印钞
--   - 绝不触碰战团家人（BH.isWarbandAlt）与战场内玩家
-- ============================================================================

local BH = _G.SoulcoreBotHumanize or require("BotHumanize.01_BotHumanize_Core")
if not BH then
    print("[Soulcore] 04_BotLivingCommitments skipped: BotHumanize Core missing")
    return
end

local DAILY_BOT_BUY_CAP_COPPER = 200 * 10000 -- 200G / day / real player
local DAILY_TX_CAP             = 10          -- max 10 bot-trade transactions / day / player
local MAX_SINGLE_TRADE_COPPER  = 500 * 10000 -- 500G hard cap per single commitment
local MAX_UNIT_PRICE_COPPER    = 200 * 10000 -- 200G hard cap per unit
local AFK_WARN_SEC             = 60
local AFK_LEAVE_SEC            = 180
local AFK_EXCUSED_SEC          = 300

local ActiveCompanions = {} -- [botGuidLow] = { botGuidObj, playerGuidLow, playerGuidObj, kind, questId, zoneId, startedAt, lastWhisperAt }
local PlayerMoveState  = {} -- [playerGuidLow] = { x, y, mapId, lastMoveTs, warnedAfk, excusedUntil }
local DungeonWipes     = {} -- [groupGuidLow] = { count, lastTs }
local ByeCooldown           = {} -- [botGuidLow] = expireTs
local CompletedCommitments  = {} -- [cid] = doneTs (TTL 300s, prevents double-processing)
local ProcessingCommitments = {} -- [cid] = true (in-flight re-entrancy guard)
local COMPLETED_TTL_SEC     = 300

local function isPlayerInTrade(p)
    if not p then return false end
    if p.IsInTrade then
        local ok, res = pcall(p.IsInTrade, p)
        if ok and res == true then return true end
    end
    if p.GetTradeData then
        local ok, res = pcall(p.GetTradeData, p)
        if ok and res ~= nil then return true end
    end
    return false
end

local function savePlayerNow(p)
    if p and p.SaveToDB then
        pcall(p.SaveToDB, p)
    end
end

-- 幂等建表（防止独立加载顺序差异）
if CharDBExecute then
    CharDBExecute([[
CREATE TABLE IF NOT EXISTS `soulcore_bot_commitments` (
  `id` int unsigned NOT NULL AUTO_INCREMENT,
  `kind` enum('trade_sell','trade_buy','lfg_real','quest_help','guild_recruit') NOT NULL,
  `status` enum('open','reserved','executing','fulfilled','expired','cancelled') NOT NULL DEFAULT 'open',
  `team` tinyint unsigned NOT NULL DEFAULT 0,
  `bot_guid` int unsigned NOT NULL,
  `bot_name` varchar(64) NOT NULL DEFAULT '',
  `target_player_guid` int unsigned NOT NULL DEFAULT 0,
  `target_player_name` varchar(64) NOT NULL DEFAULT '',
  `item_entry` int unsigned NOT NULL DEFAULT 0,
  `item_name` varchar(128) NOT NULL DEFAULT '',
  `item_count` int unsigned NOT NULL DEFAULT 0,
  `unit_price_copper` int unsigned NOT NULL DEFAULT 0,
  `total_price_copper` int unsigned NOT NULL DEFAULT 0,
  `quest_id` int unsigned NOT NULL DEFAULT 0,
  `zone_id` int unsigned NOT NULL DEFAULT 0,
  `guild_id` int unsigned NOT NULL DEFAULT 0,
  `ad_text` varchar(512) NOT NULL DEFAULT '',
  `meta_json` varchar(512) NOT NULL DEFAULT '',
  `created_at` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `expires_at` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_bot_status` (`bot_guid`, `status`, `expires_at`),
  KEY `idx_status_exp` (`status`, `expires_at`),
  KEY `idx_player_status` (`target_player_guid`, `status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
]])
    CharDBExecute([[
CREATE TABLE IF NOT EXISTS `soulcore_bot_trade_daily` (
  `day_key` char(10) NOT NULL,
  `player_guid` int unsigned NOT NULL,
  `bot_buy_copper` bigint unsigned NOT NULL DEFAULT 0,
  `bot_sell_copper` bigint unsigned NOT NULL DEFAULT 0,
  `tx_count` int unsigned NOT NULL DEFAULT 0,
  PRIMARY KEY (`day_key`, `player_guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
]])
end

local function todayKey()
    return os.date("%Y-%m-%d")
end

local function fmtPrice(copper)
    local c = math.max(0, math.floor(tonumber(copper) or 0))
    local g = math.floor(c / 10000)
    local s = math.floor((c % 10000) / 100)
    if g > 0 and s > 0 then
        return string.format("%dG%dY", g, s)
    elseif g > 0 then
        return string.format("%dG", g)
    elseif s > 0 then
        return string.format("%dY", s)
    end
    return string.format("%dT", math.max(1, c))
end

local function resolvePlayer(guidLow)
    if not guidLow or guidLow <= 0 then return nil end
    if type(GetPlayerGUID) == "function" then
        local full = GetPlayerGUID(guidLow)
        if full then
            return GetPlayerByGUID(full)
        end
    end
    return GetPlayerByGUID(guidLow)
end

local function safeWhisper(bot, target, msg)
    if not bot or not target or not msg or msg == "" then return end
    local lang = (bot.GetTeam and bot:GetTeam() == 0) and 7 or 1
    if bot.Whisper then
        pcall(bot.Whisper, bot, msg, lang, target)
    end
end

local function safePartySay(bot, msg)
    if not bot or not msg or msg == "" then return end
    local lang = (bot.GetTeam and bot:GetTeam() == 0) and 7 or 1
    local grp = bot.GetGroup and bot:GetGroup() or nil
    if not grp then return end
    if bot.Say then
        pcall(bot.Say, bot, msg, lang)
    end
end

local function getDailyTrade(playerGuidLow)
    local day = todayKey()
    local q = CharDBQuery(string.format(
        "SELECT bot_buy_copper, bot_sell_copper, tx_count FROM soulcore_bot_trade_daily WHERE day_key='%s' AND player_guid=%u",
        day, playerGuidLow
    ))
    if not q then
        return 0, 0, 0
    end
    return tonumber(q:GetString(0)) or 0, tonumber(q:GetString(1)) or 0, tonumber(q:GetUInt32(2)) or 0
end

local function execDbSync(sql)
    if CharDBQuery then
        CharDBQuery(sql)
    elseif CharDBExecute then
        CharDBExecute(sql)
    end
end

local function recordDailyTrade(playerGuidLow, addBuy, addSell)
    local day = todayKey()
    execDbSync(string.format(
        "INSERT INTO soulcore_bot_trade_daily (day_key, player_guid, bot_buy_copper, bot_sell_copper, tx_count) " ..
        "VALUES ('%s', %u, %u, %u, 1) " ..
        "ON DUPLICATE KEY UPDATE bot_buy_copper=bot_buy_copper+%u, bot_sell_copper=bot_sell_copper+%u, tx_count=tx_count+1",
        day, playerGuidLow, math.floor(addBuy), math.floor(addSell), math.floor(addBuy), math.floor(addSell)
    ))
end

local function setCommitmentStatus(cid, status, extraSet)
    local tail = extraSet and (", " .. extraSet) or ""
    execDbSync(string.format(
        "UPDATE soulcore_bot_commitments SET status='%s'%s WHERE id=%u",
        status, tail, cid
    ))
    if status == "fulfilled" or status == "cancelled" or status == "expired" then
        CompletedCommitments[cid] = os.time()
    end
end

local function handleTradeSell(cid, bot, player, pGuidLow, itemEntry, itemName, itemCount, totalCopper)
    if (not itemEntry) or itemEntry <= 0 or (not itemCount) or itemCount <= 0
       or (not totalCopper) or totalCopper <= 0 or totalCopper > MAX_SINGLE_TRADE_COPPER then
        setCommitmentStatus(cid, "cancelled")
        safeWhisper(bot, player, "这单价格数据有点异常，我先取消了，稍等再重新挂")
        return
    end
    local _, _, txCnt = getDailyTrade(pGuidLow)
    if txCnt >= DAILY_TX_CAP then
        setCommitmentStatus(cid, "cancelled")
        safeWhisper(bot, player, "今天咱俩交易次数够多啦，明天再聊哈")
        return
    end

    local bCount = (bot.GetItemCount and bot:GetItemCount(itemEntry, false)) or 0
    if bCount < itemCount then
        setCommitmentStatus(cid, "cancelled")
        safeWhisper(bot, player, string.format("哎呀不好意思，刚看包里[%s]已经不够%d个了，下次有货再喊你", itemName, itemCount))
        return
    end

    if isPlayerInTrade(player) then
        setCommitmentStatus(cid, "open", "target_player_guid=0, target_player_name=''")
        safeWhisper(bot, player, "你现在正在交易中，先把眼前这单做完再密我「买」哈")
        return
    end

    local pMoney = (player.GetCoinage and player:GetCoinage()) or 0
    if pMoney < totalCopper then
        setCommitmentStatus(cid, "open", "target_player_guid=0, target_player_name=''")
        safeWhisper(bot, player, string.format("老哥你身上金币不太够呀（需要%s），凑够了再密我「买」", fmtPrice(totalCopper)))
        return
    end

    player:ModifyMoney(-totalCopper)
    bot:ModifyMoney(totalCopper)
    bot:RemoveItem(itemEntry, itemCount)

    local added = player.AddItem and player:AddItem(itemEntry, itemCount) or nil
    if not added then
        local okMail = false
        if type(SendMail) == "function" then
            local bGuid = bot:GetGUIDLow()
            local pcallOk, mailErr = pcall(
                SendMail,
                "交易物品送达：" .. itemName,
                string.format("%s 已将你购买的 [%s]x%d 寄给你（你包满已自动转邮箱），请查收！", bot:GetName(), itemName, itemCount),
                pGuidLow, bGuid, 41, 0, 0, 0, itemEntry, itemCount
            )
            okMail = (pcallOk == true and mailErr ~= false)
        end
        if not okMail then
            player:ModifyMoney(totalCopper)
            bot:ModifyMoney(-totalCopper)
            if bot.AddItem then
                pcall(bot.AddItem, bot, itemEntry, itemCount)
            end
            setCommitmentStatus(cid, "cancelled")
            savePlayerNow(player)
            safeWhisper(bot, player, "哎呀，你包满了而且邮件暂时寄不过去，钱已经原路退你啦，等腾出格子再来！")
            return
        end
        safeWhisper(bot, player, string.format("交易完成！扣了%s，看你包满了，[%s]x%d已发你邮箱啦", fmtPrice(totalCopper), itemName, itemCount))
    else
        safeWhisper(bot, player, string.format("交易完成！[%s]x%d放你包里了，收你%s，谢啦", itemName, itemCount, fmtPrice(totalCopper)))
    end

    recordDailyTrade(pGuidLow, 0, totalCopper)
    setCommitmentStatus(cid, "fulfilled")
    savePlayerNow(player)
end

local function handleTradeBuy(cid, bot, player, pGuidLow, itemEntry, itemName, itemCount, unitCopper)
    if (not itemEntry) or itemEntry <= 0 or (not itemCount) or itemCount <= 0
       or (not unitCopper) or unitCopper <= 0 or unitCopper > MAX_UNIT_PRICE_COPPER then
        setCommitmentStatus(cid, "cancelled")
        safeWhisper(bot, player, "这单收购价有点异常，我先取消了")
        return
    end
    local usedBuy, _, txCnt = getDailyTrade(pGuidLow)
    local remainCap = DAILY_BOT_BUY_CAP_COPPER - usedBuy
    if txCnt >= DAILY_TX_CAP or remainCap < unitCopper then
        setCommitmentStatus(cid, "cancelled")
        safeWhisper(bot, player, "今天我收得够多啦，明天再继续收你的货哈")
        return
    end

    local pCount = (player.GetItemCount and player:GetItemCount(itemEntry, false)) or 0
    if pCount <= 0 then
        setCommitmentStatus(cid, "open", "target_player_guid=0, target_player_name=''")
        safeWhisper(bot, player, string.format("我看你包里好像没有[%s]呀，拿出来再密我「卖」就行", itemName))
        return
    end

    local botMoney = (bot.GetCoinage and bot:GetCoinage()) or 0
    local maxByBotGold = math.floor(botMoney / unitCopper)
    local maxByCap = math.floor(remainCap / unitCopper)
    local actualCount = math.min(itemCount, pCount, maxByBotGold, maxByCap)
    if actualCount <= 0 then
        setCommitmentStatus(cid, "cancelled")
        safeWhisper(bot, player, "刚修装花了不少钱，身上金币不够收了，不好意思啊")
        return
    end

    if isPlayerInTrade(player) then
        setCommitmentStatus(cid, "open", "target_player_guid=0, target_player_name=''")
        safeWhisper(bot, player, "你现在正在交易中，先把眼前这单做完再密我「卖」哈")
        return
    end

    local beforeCnt = (player.GetItemCount and player:GetItemCount(itemEntry, false)) or 0
    player:RemoveItem(itemEntry, actualCount)
    local afterCnt = (player.GetItemCount and player:GetItemCount(itemEntry, false)) or 0
    if (beforeCnt - afterCnt) < actualCount then
        setCommitmentStatus(cid, "cancelled")
        safeWhisper(bot, player, string.format("扣取[%s]异常，本单已取消且未结算金币，请检查背包后重试", itemName))
        return
    end

    local payout = actualCount * unitCopper
    bot:ModifyMoney(-payout)
    player:ModifyMoney(payout)
    if bot.AddItem then
        pcall(bot.AddItem, bot, itemEntry, actualCount)
    end

    recordDailyTrade(pGuidLow, payout, 0)
    savePlayerNow(player)
    if actualCount >= itemCount then
        setCommitmentStatus(cid, "fulfilled")
        safeWhisper(bot, player, string.format("收到！[%s]x%d，给你结了%s，痛快！", itemName, actualCount, fmtPrice(payout)))
    else
        local left = itemCount - actualCount
        local leftTotal = left * unitCopper
        setCommitmentStatus(
            cid,
            "open",
            string.format("target_player_guid=0, target_player_name='', item_count=%u, total_price_copper=%u", left, leftTotal)
        )
        safeWhisper(bot, player, string.format("先收了%d个[%s]，给你%s，我还缺%d个呢", actualCount, itemName, fmtPrice(payout), left))
    end
end

local function tickCommitments()
    if not BH.hasRealPlayerOnline or not BH.hasRealPlayerOnline() then
        return
    end
    -- Waiting invitations must not block the four existing trade slots.
    local columns = "SELECT id, kind, bot_guid, target_player_guid, item_entry, item_name, item_count, " ..
        "unit_price_copper, total_price_copper, quest_id, zone_id, " ..
        "(expires_at <= NOW()), (updated_at <= NOW() - INTERVAL 60 SECOND) " ..
        "FROM soulcore_bot_commitments WHERE status='executing' AND kind "
    local q = CharDBQuery(
        "(" .. columns .. "NOT IN ('lfg_real','quest_help') ORDER BY id LIMIT 4) UNION ALL " ..
        "(" .. columns .. "IN ('lfg_real','quest_help') ORDER BY id LIMIT 20)"
    )
    if not q then return end

    local nowTs = os.time()
    for doneId, doneTs in pairs(CompletedCommitments) do
        if (nowTs - doneTs) > COMPLETED_TTL_SEC then
            CompletedCommitments[doneId] = nil
        end
    end

    repeat
        local cid         = q:GetUInt32(0)
        if not CompletedCommitments[cid] and not ProcessingCommitments[cid] then
            ProcessingCommitments[cid] = true
            local kind        = q:GetString(1)
            local bGuidLow    = q:GetUInt32(2)
            local pGuidLow    = q:GetUInt32(3)
            local itemEntry   = q:GetUInt32(4)
            local itemName    = q:GetString(5) or ""
            local itemCount   = q:GetUInt32(6)
            local unitCopper  = q:GetUInt32(7)
            local totalCopper = q:GetUInt32(8)
            local questId     = q:GetUInt32(9)
            local zoneId      = q:GetUInt32(10)

            local bot    = resolvePlayer(bGuidLow)
            local player = resolvePlayer(pGuidLow)
            if not bot or not player or not bot:IsInWorld() or not player:IsInWorld() then
                setCommitmentStatus(cid, "cancelled")
            elseif (not BH.isBot(bot)) or (not BH.isRealPlayer(player)) or bot:GetTeam() ~= player:GetTeam() then
                setCommitmentStatus(cid, "cancelled")
            elseif kind == "trade_sell" then
                local ok, err = pcall(handleTradeSell, cid, bot, player, pGuidLow, itemEntry, itemName, itemCount, totalCopper)
                if not ok then
                    print("[SoulcoreLiving] handleTradeSell err #" .. tostring(cid) .. ": " .. tostring(err))
                    setCommitmentStatus(cid, "cancelled")
                end
            elseif kind == "trade_buy" then
                local ok, err = pcall(handleTradeBuy, cid, bot, player, pGuidLow, itemEntry, itemName, itemCount, unitCopper)
                if not ok then
                    print("[SoulcoreLiving] handleTradeBuy err #" .. tostring(cid) .. ": " .. tostring(err))
                    setCommitmentStatus(cid, "cancelled")
                end
            elseif kind == "lfg_real" or kind == "quest_help" then
                local group = bot:GetGroup()
                local joined = false
                if group then
                    for _, member in pairs(group:GetMembers()) do
                        if member:GetGUIDLow() == pGuidLow then
                            joined = true
                            break
                        end
                    end
                end
                if joined then
                    ActiveCompanions[bGuidLow] = {
                        botGuidObj    = bot:GetGUID(),
                        playerGuidLow = pGuidLow,
                        playerGuidObj = player:GetGUID(),
                        kind          = kind,
                        questId       = questId,
                        zoneId        = zoneId,
                        startedAt     = os.time(),
                    }
                    setCommitmentStatus(cid, "fulfilled")
                elseif q:GetUInt32(11) == 1 then
                    setCommitmentStatus(cid, "expired")
                elseif q:GetUInt32(12) == 1 then
                    setCommitmentStatus(cid, "open", "target_player_guid=0, target_player_name='' ")
                end
            else
                setCommitmentStatus(cid, "fulfilled")
            end
            ProcessingCommitments[cid] = nil
        end
    until not q:NextRow()
end

-- ============================================================================
-- 自然中断兜底：野外挂机等待/告别、退队告别、副本灭团鼓励
-- ============================================================================
local function tickCompanionRecovery()
    if not BH.forEachRealPlayer then return end
    local now = os.time()

    BH.forEachRealPlayer(function(p)
        local pLow = p:GetGUIDLow()
        local x, y = p:GetX(), p:GetY()
        local mapId = p:GetMapId()
        local ms = PlayerMoveState[pLow]
        if not ms then
            ms = { x = x, y = y, mapId = mapId, lastMoveTs = now, warnedAfk = false, excusedUntil = 0 }
            PlayerMoveState[pLow] = ms
        else
            local dx = x - ms.x
            local dy = y - ms.y
            if mapId ~= ms.mapId or (dx * dx + dy * dy) > 4.0 or p:IsInCombat() then
                ms.x, ms.y, ms.mapId = x, y, mapId
                ms.lastMoveTs = now
                ms.warnedAfk = false
            end
        end

        local grp = p:GetGroup()
        if not grp then return end
        if p.InBattleground and p:InBattleground() then return end
        local map = p:GetMap()
        if (map and map:IsDungeon()) or mapId == BH.HOMESTEAD_MAP_ID then return end
        if not p:IsAlive() then return end

        local idleSec = now - ms.lastMoveTs
        local excused = (ms.excusedUntil and ms.excusedUntil > now)
        local warnAt = excused and math.max(AFK_WARN_SEC, 180) or AFK_WARN_SEC
        local leaveAt = excused and AFK_EXCUSED_SEC or AFK_LEAVE_SEC

        if idleSec < warnAt then return end

        local members = grp:GetMembers()
        if not members then return end
        for _, m in ipairs(members) do
            if m and m:IsInWorld() and BH.isBot(m) and (not BH.isWarbandAlt(m)) and m:IsAlive() and not m:IsInCombat() then
                local mLow = m:GetGUIDLow()
                if idleSec >= leaveAt then
                    if not ByeCooldown[mLow] or ByeCooldown[mLow] <= now then
                        ByeCooldown[mLow] = now + 600
                        safePartySay(m, "我先去把剩下的任务做了，你回来再密我")
                    end
                    if BH.releaseLease then pcall(BH.releaseLease, m) end
                    ActiveCompanions[mLow] = nil
                    if m.RemoveFromGroup then
                        pcall(m.RemoveFromGroup, m)
                    end
                elseif not ms.warnedAfk then
                    ms.warnedAfk = true
                    if BH.leaseStrategy then
                        BH.leaseStrategy(m, "", "-grind,-rpg,+stay", "", "+grind,+rpg,-stay", 125, "living_wait_afk")
                    end
                    safePartySay(m, "还在吗？我先在这边等你一下")
                    break
                end
            end
        end
    end)

    -- 清理已不在同一队的陪伴状态
    for bLow, info in pairs(ActiveCompanions) do
        local bot = GetPlayerByGUID(info.botGuidObj)
        local pl  = GetPlayerByGUID(info.playerGuidObj)
        if not bot or not bot:IsInWorld() then
            ActiveCompanions[bLow] = nil
        elseif not pl or not pl:IsInWorld() then
            if BH.releaseLease then pcall(BH.releaseLease, bot) end
            ActiveCompanions[bLow] = nil
        else
            local gB = bot:GetGroup()
            local gP = pl:GetGroup()
            if (not gB or not gP or gB:GetGUID() ~= gP:GetGUID()) then
                if (now - info.startedAt) >= 20 and (not ByeCooldown[bLow] or ByeCooldown[bLow] <= now) then
                    ByeCooldown[bLow] = now + 600
                    safeWhisper(bot, pl, "行，那下次再一起刷")
                end
                if BH.releaseLease then pcall(BH.releaseLease, bot) end
                ActiveCompanions[bLow] = nil
            end
        end
    end
end

local function onPartyChatExcuse(_, player, msg)
    if not player or not BH.isRealPlayer(player) or not msg then return end
    if string.find(msg, "等") or string.find(msg, "稍等") or string.find(msg, "马上") or string.find(msg, "挂机") or string.find(msg, "接电话") or string.find(msg, "快递") then
        local pLow = player:GetGUIDLow()
        local ms = PlayerMoveState[pLow]
        if ms then
            ms.excusedUntil = os.time() + AFK_EXCUSED_SEC
            ms.warnedAfk = false
        end
    end
end

local function onRealPlayerKilledInDungeon(_, _, killed)
    if not killed or not killed.GetGroup or not BH.isRealPlayer(killed) then return end
    local map = killed:GetMap()
    if not map or not map:IsDungeon() then return end
    local grp = killed:GetGroup()
    if not grp then return end
    local gLow = grp:GetGUID()
    local now = os.time()
    local rec = DungeonWipes[gLow] or { count = 0, lastTs = 0 }
    if now - rec.lastTs < 30 then return end
    rec.count = rec.count + 1
    rec.lastTs = now
    DungeonWipes[gLow] = rec

    local members = grp:GetMembers()
    if not members then return end
    for _, m in ipairs(members) do
        if m and m:IsInWorld() and BH.isBot(m) and not BH.isWarbandAlt(m) then
            if rec.count == 1 then
                safePartySay(m, "没事 跑尸再来，刚才怪拉得稍微有点多")
            elseif rec.count >= 3 then
                safePartySay(m, "连灭几把了，先修下装歇会儿还是继续冲？")
            end
            break
        end
    end
end

local function onLivingCommand(_, player, cmd)
    if not player or not cmd then return end
    local trimmed = cmd:gsub("^%s+", ""):gsub("%s+$", "")
    if trimmed ~= "活世界" and trimmed ~= "living" then return end

    local isGm = (player.IsGM and player:IsGM() == true) or ((player.GetGMRank and player:GetGMRank() or 0) >= 1)
    if not isGm then return end

    player:SendBroadcastMessage("|cff00d8ff[活世界 · 承诺账本]|r 当前状态汇总：")
    local q = CharDBQuery(
        "SELECT kind, status, COUNT(*) FROM soulcore_bot_commitments " ..
        "WHERE created_at >= DATE_SUB(NOW(), INTERVAL 1 HOUR) " ..
        "GROUP BY kind, status ORDER BY kind, status"
    )
    if q then
        repeat
            player:SendBroadcastMessage(string.format("  · %s / %s = %d", q:GetString(0), q:GetString(1), q:GetUInt32(2)))
        until not q:NextRow()
    else
        player:SendBroadcastMessage("  · 近1小时暂无新承诺单")
    end

    local bUsed, sUsed, txCnt = getDailyTrade(player:GetGUIDLow())
    player:SendBroadcastMessage(string.format(
        "|cffFFD700[今日交易账本]|r 机器人向你收购：%s / 上限%s | 向你出售：%s | 成交笔数：%d/%d",
        fmtPrice(bUsed), fmtPrice(DAILY_BOT_BUY_CAP_COPPER), fmtPrice(sUsed), txCnt, DAILY_TX_CAP
    ))

    local qOpen = CharDBQuery(
        "SELECT id, kind, bot_name, ad_text FROM soulcore_bot_commitments " ..
        "WHERE status='open' AND expires_at > NOW() ORDER BY id DESC LIMIT 5"
    )
    if qOpen then
        player:SendBroadcastMessage("|cff90EE90[当前有效喊话单（前5条）]|r")
        repeat
            player:SendBroadcastMessage(string.format("  #%d [%s] %s: %s", qOpen:GetUInt32(0), qOpen:GetString(1), qOpen:GetString(2), qOpen:GetString(3)))
        until not qOpen:NextRow()
    end
    return false
end

if RegisterPlayerEvent then
    RegisterPlayerEvent(4, function(_, player)
        if not player then return end
        local low = player:GetGUIDLow()
        PlayerMoveState[low] = nil
        ActiveCompanions[low] = nil
        ByeCooldown[low] = nil
    end)
    RegisterPlayerEvent(19, onPartyChatExcuse) -- PARTY
    RegisterPlayerEvent(20, onPartyChatExcuse) -- RAID
    RegisterPlayerEvent(8, onRealPlayerKilledInDungeon)
    RegisterPlayerEvent(42, onLivingCommand)
end

if CreateLuaEvent then
    CreateLuaEvent(tickCommitments, 2000, 0)
    CreateLuaEvent(tickCompanionRecovery, 5000, 0)
end

print("[Soulcore] 04_BotLivingCommitments v1 loaded (RealTradeSwap + AFKRecovery + WipeRecovery + .活世界)")
