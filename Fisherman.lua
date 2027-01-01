-- Fisherman (WoW: Forever)
--
-- Classic rule: chance = skill - base + 5 percent, and nothing below the base.
-- So fish stop getting away at base + 95. The base skills are Classic's
-- (CMaNGOS, MaNGOS Zero and AzerothCore agree on every one); Blizzard hasn't
-- published Forever's.

local _, ns = ...

local FISHING_SKILL_LINE = 356
local FISHING_SPELL = 7620
local MAX_SKILL = 300
local QUICK_RESPAWN_BASE = -20

-- Camp buffs that add better fish to the catch, best first. Skill has no such
-- tiers: past 100% it changes nothing about what you catch.
local QUALITY_BUFFS = {
	{ spellID = 1280342, stars = "**" }, -- Rare Fishing (Fishing Hut)
	{ spellID = 1280341, stars = "*" }, -- Uncommon Fishing (Fishing Rack)
}

-- Luremaster (Legacy perk): a chance at an extra fish while a lure is on.
local LUREMASTER_NODE = 110293
local LURE_ENCHANTS = { [263] = true, [264] = true, [265] = true, [266] = true, [8773] = true }

-- Area IDs by base skill. Names come from the client, so any language works.
-- stylua: ignore
local AREAS_BY_BASE = {
	[-70] = { 1, 12, 14, 85, 141, 215 }, -- starting zones
	[-20] = {
		17, 38, 40, 130, 148, -- Barrens, Loch Modan, Westfall, Silverpine, Darkshore
		1497, 1519, 1537, 1637, 1638, 1657, -- capitals
		718, 719, 1581, -- Wailing Caverns, Blackfathom Deeps, Deadmines
	},
	[55] = { 10, 11, 44, 267, 331, 406 }, -- Duskwood, Wetlands, Redridge, Hillsbrad, Ashenvale, Stonetalon
	[130] = {
		8, 15, 33, 36, 45, 400, 405, -- Swamp of Sorrows, Dustwallow, Stranglethorn, Alterac, Arathi, Thousand Needles, Desolace
		796, -- Scarlet Monastery
	},
	[205] = {
		16, 28, 47, 357, 361, 440, 490, 493, -- Azshara, W. Plaguelands, Hinterlands, Feralas, Felwood, Tanaris, Un'Goro, Moonglade
		297, -- Jaguero Isle (Stranglethorn)
		1417, 1477, 2100, -- Sunken Temple (both of its names), Maraudon
	},
	[330] = {
		41, 46, 139, 618, 1377, -- Deadwind Pass, Burning Steppes, E. Plaguelands, Winterspring, Silithus
		1112, 1222, 1227, 3140, -- Jademir Lake (Feralas); Hetaera's Clutch, Bay of Storms, Scalebeard's Cave (Azshara)
		1977, 2017, 2057, -- Zul'Gurub, Stratholme, Scholomance
	},
}

-- Casting at a pool often takes a few tries, so wait until a recast would have
-- happened. Times are the Keystroke-Level Model's for one look-decide-press.
local LOOK = 0.23 -- move the eyes to the bobber
local DECIDE = 1.35 -- judge whether it landed in the pool
local PRESS = 0.28 -- press the key again, average user
local EPSILON = 0.25
local RECAST_WINDOW = LOOK + DECIDE + PRESS + EPSILON

local TRUNKS = {
	[20708] = true, -- Tightly Sealed Trunk
	[21113] = true, -- Watertight Trunk
	[21150] = true, -- Iron Bound Trunk
	[21228] = true, -- Mithril Bound Trunk
}

local baseByName = {}
local pendingPrint

local GREEN, YELLOW, RED = "40ff40", "ffd200", "ff4040"
local WHITE = "ffffff"
local RAINBOW = { "ff4040", "ff9900", "ffff00", "40ff40", "40a0ff", "c060ff" }

-- Skill-ups per catch since login. A print starts the count for a cast and a
-- fishing loot window ends it, so casts that catch nothing never count.
local session = { catches = 0, skillUps = 0 }
local openRank -- skill at the last print, while its catch is still to come
local caughtRank -- the same once caught, until the next print sees the result

-- Catches and how many had a trunk: since login here, all time in db.trunks.
local sessionTrunks = { catches = 0, trunks = 0 }
local lootCounted, lootHadTrunk = false, false -- for the open loot window
local db

local function Print(msg)
	print("|cff4da6ffFisherman:|r " .. msg)
end

local function CatchChance(skill, base)
	if skill < base then
		return 0
	end
	return min(skill - base + 5, 100)
end

local function Color(text, color)
	return ("|cff%s%s|r"):format(color, text)
end

local function ColorByChance(text, chance)
	return Color(text, chance == 100 and GREEN or chance >= 80 and YELLOW or RED)
end

-- The skill-up can arrive before or after the loot window, so it is only
-- counted here, at the next print, when both are in.
local function UpdateSession(info)
	if caughtRank then
		session.catches = session.catches + 1
		session.skillUps = session.skillUps + max(info.rank - caughtRank, 0)
		caughtRank = nil
	end
	openRank = info.rank < info.maxRank and info.rank or nil
end

-- One color per letter, skipping spaces. Walks whole UTF-8 characters, since
-- item names are localized.
local function Rainbow(text)
	local index = 0
	return (
		text:gsub("[^%s\128-\191][\128-\191]*", function(letter)
			index = index + 1
			return Color(letter, RAINBOW[(index - 1) % #RAINBOW + 1])
		end)
	)
end

-- The name of the trunk in the open loot window, if there is one.
local function FindTrunk()
	for slot = 1, GetNumLootItems() do
		local link = GetLootSlotLink(slot) -- nil for coins
		local itemID = link and tonumber(link:match("item:(%d+)"))
		if itemID and TRUNKS[itemID] then
			return link:match("%[(.+)%]") or "Trunk"
		end
	end
end

-- "Iron Bound Trunk! 2.5% this session (1.3% lifetime)"
local function PrintTrunk(name)
	local function Rate(counts)
		return floor(counts.trunks / counts.catches * 1000 + 0.5) / 10
	end
	-- Compared as shown, so equal means the two printed numbers match.
	local rate, lifetime = Rate(sessionTrunks), Rate(db.trunks)
	local color = rate > lifetime and GREEN or rate == lifetime and WHITE or RED
	Print(
		("%s %s this session (%.1f%% lifetime)"):format(Rainbow(name .. "!"), Color(("%.1f%%"):format(rate), color), lifetime)
	)
end

-- Runs for both loot events, since auto-loot can empty the window before the
-- second. Each window counts as one catch, with or without a trunk.
local function OnLoot()
	if not IsFishingLoot() then
		return
	end
	if openRank then
		caughtRank, openRank = openRank, nil
	end

	if not lootCounted then
		lootCounted = true
		sessionTrunks.catches = sessionTrunks.catches + 1
		db.trunks.catches = db.trunks.catches + 1

		local newPool = ns.OnFishingCatch()
		if newPool and not db.disabled then
			Print(newPool .. " added to your maps.")
		end
	end
	local trunk = not lootHadTrunk and FindTrunk()
	if trunk then
		lootHadTrunk = true
		sessionTrunks.trunks = sessionTrunks.trunks + 1
		db.trunks.trunks = db.trunks.trunks + 1
		if not db.disabled then
			PrintTrunk(trunk)
		end
	end
end

-- Chance that a successful catch raises fishing, from the skill without
-- bonuses: one point per (skill / 25 - 2) catches on average.
local function SkillUpPerCatch(info)
	if info.rank <= 75 then
		return 1
	end
	return 25 / (info.rank - 50)
end

-- ", 15% skill-up (20%)": the estimate per catch, then this session's real rate.
-- Nothing while skill is capped.
local function SkillUpText(info, canCatch)
	if info.rank >= MAX_SKILL or info.rank >= info.maxRank then
		return ""
	end
	if not canCatch then
		return ", 0% skill-up"
	end

	local estimate = floor(SkillUpPerCatch(info) * 100 + 0.5)
	local text = (", %d%% skill-up"):format(estimate)
	if session.catches == 0 then
		return text
	end

	-- Compared as shown, so equal means the two printed numbers match.
	local actual = floor(session.skillUps / session.catches * 100 + 0.5)
	local color = actual > estimate and GREEN or actual == estimate and YELLOW or RED
	return ("%s (%s)"):format(text, Color(actual .. "%", color))
end

local function HasBuff(spellID)
	return C_UnitAuras.GetPlayerAuraBySpellID(spellID) ~= nil
end

local function HasLuremasterBonus()
	local configID = C_Traits.GetConfigIDByTreeID(Constants.LegacyConsts.LEGACY_TREE_PROFESSIONS_ID)
	local node = configID and C_Traits.GetNodeInfo(configID, LUREMASTER_NODE)
	if not node or node.activeRank < 1 then
		return false
	end

	for _, enchant in ipairs(C_Item.GetWeaponEnchantInfo(Enum.WeaponSlot.MainHand)) do
		if enchant.hasEnchant and LURE_ENCHANTS[enchant.enchantID] then
			return true
		end
	end
	return false
end

-- Reading buffs can throw in combat; a mark that can't be checked is left off.
local function IsActive(check, ...)
	local ok, active = pcall(check, ...)
	return ok and active
end

-- Stars for better fish, plus for extra fish.
local function BonusMarks()
	local marks = ""
	for _, buff in ipairs(QUALITY_BUFFS) do
		if IsActive(HasBuff, buff.spellID) then
			marks = buff.stars
			break
		end
	end
	if IsActive(HasLuremasterBonus) then
		marks = marks .. "+"
	end
	return marks ~= "" and "|cff40ff40" .. marks .. "|r" or ""
end

-- A subzone with its own value overrides the zone around it.
local function CurrentPlace()
	local zone, subzone = GetRealZoneText(), GetSubZoneText()
	local place = baseByName[subzone] and subzone or zone
	return place, baseByName[place]
end

-- Pools come back within minutes in the lowest zones.
function ns.IsQuickRespawnZone()
	local _, base = CurrentPlace()
	return base ~= nil and base <= QUICK_RESPAWN_BASE
end

local function PrintOdds()
	local info = C_SkillInfo.GetSkillLineInfoByID(FISHING_SKILL_LINE)
	if not info then
		return
	end

	UpdateSession(info)

	local place, base = CurrentPlace()
	if not base then
		Print(("no known fishing level for %s%s%s"):format(place, SkillUpText(info, true), BonusMarks()))
		return
	end

	local chance = CatchChance(info.rank + info.modifier, base)
	-- skill:bonus. Skill is colored by the chance it gives alone, the bonus by
	-- the chance with it included.
	local skillText = ColorByChance(info.rank, CatchChance(info.rank, base))
	if info.modifier ~= 0 then
		skillText = skillText .. ":" .. ColorByChance(info.modifier, chance)
	end
	if chance > 0 then
		skillText = skillText .. BonusMarks()
	end

	local catchText = ColorByChance(chance .. "% catch", chance)
	Print(("%s%s in %s (%s)"):format(catchText, SkillUpText(info, chance > 0), place, skillText))
end

-- Every fishing rank has its own spell ID but the same name.
local function IsFishing(spellName)
	return not issecretvalue(spellName) and spellName == C_Spell.GetSpellName(FISHING_SPELL)
end

local function PrintIfStillFishing()
	pendingPrint = nil
	if not db.disabled and IsFishing((UnitChannelInfo("player"))) then
		PrintOdds()
	end
end

-- Each new cast restarts the wait, so only the cast you keep is printed.
local function QueuePrint()
	if pendingPrint then
		pendingPrint:Cancel()
	end
	local _, _, _, worldLatency = GetNetStats() -- ms; a recast has to reach the server and back
	pendingPrint = C_Timer.NewTimer(RECAST_WINDOW + worldLatency / 1000, PrintIfStillFishing)
end

SLASH_FISHERMAN1 = "/fisherman"
SlashCmdList.FISHERMAN = function(input)
	local command = strtrim(input):lower()
	if command == "" then
		db.disabled = not db.disabled
	elseif command == "on" or command == "off" then
		db.disabled = command == "off"
	elseif command == "pools" then
		Print(ns.TogglePools() and "pools shown on your maps." or "pools hidden from your maps.")
		return
	elseif command == "tournament" then
		Print(ns.ToggleTournament() and "tournament timer shown." or "tournament timer hidden.")
		return
	elseif command == "forget" then
		local name = ns.ForgetPool()
		Print(name and (name .. " removed from your maps.") or "no saved pool close by.")
		return
	else
		Print("commands:")
		print("  /fisherman - turn messages on or off (or: on, off)")
		print("  /fisherman pools - show or hide saved pools on your maps")
		print("  /fisherman forget - remove the saved pool closest to you")
		print("  /fisherman tournament - show or hide the tournament timer")
		return
	end
	Print(db.disabled and "off." or "on.")
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("LOOT_READY")
events:RegisterEvent("LOOT_OPENED")
events:RegisterEvent("LOOT_CLOSED")
events:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_START", "player")
events:SetScript("OnEvent", function(_, event, _, _, spellID)
	if event == "PLAYER_LOGIN" then
		FishermanDB = FishermanDB or {}
		db = FishermanDB
		db.trunks = db.trunks or { catches = 0, trunks = 0 }
		db.pools = db.pools or { maps = {} }
		ns.StartPools(db.pools)
		db.tournament = db.tournament or {}
		ns.StartTournament(db.tournament)
		for base, areas in pairs(AREAS_BY_BASE) do
			for _, areaID in ipairs(areas) do
				local name = C_Map.GetAreaInfo(areaID)
				if name then
					baseByName[name] = base
				end
			end
		end
		return
	end

	if event == "LOOT_CLOSED" then
		lootCounted, lootHadTrunk = false, false
		return
	end
	if event == "LOOT_READY" or event == "LOOT_OPENED" then
		OnLoot()
		return
	end

	if not db or issecretvalue(spellID) or not IsFishing(C_Spell.GetSpellName(spellID)) then
		return
	end
	ns.OnFishingCast()
	if not db.disabled then
		QueuePrint()
	end
end)
