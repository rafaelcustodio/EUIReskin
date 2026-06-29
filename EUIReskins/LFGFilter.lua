-------------------------------------------------------------------------------
--  EUILFGFilter.lua
--  An ElvUI-WindTools-style filter panel that attaches to the Premade Group
--  Finder. Two views:
--    * Quick Access -- weekly M+ affixes, category launchers, "list my key".
--    * Mythic+      -- per-dungeon toggles + leader/dungeon score + role filters.
--
--  How the filtering works (verified against Blizzard_GroupFinder/LFGList.lua):
--    LFGListSearchPanel_UpdateResultList() does
--        self.totalResults, self.results = C_LFGList.GetFilteredSearchResults()
--        LFGListUtil_SortSearchResults(self)      <-- we post-hook HERE
--        LFGListSearchPanel_UpdateResults(self)   <-- reads self.results next
--    So a post-hook of LFGListUtil_SortSearchResults runs after the list is
--    built/sorted but BEFORE it is displayed. We rebuild self.results in place
--    (dropping non-matching IDs) and fix self.totalResults -- the PGF pattern.
--
--    Dungeon match : C_LFGList.GetActivityInfoTable(id).isMythicPlusActivity
--                    + .mapID (the C_ChallengeMode map id).
--    Scores        : searchResultInfo.leaderOverallDungeonScore and
--                    searchResultInfo.leaderDungeonScoreInfo.mapScore.
--    Roles         : C_LFGList.GetSearchResultMemberCounts(id).TANK/HEALER/DAMAGER.
--
--  Only Mythic+ listings are ever touched; every other category passes through
--  untouched, so raid/quest/custom searches are unaffected.
-------------------------------------------------------------------------------
local ADDON, NS = ...

-- In raid instances / combat the Group Finder marks listing fields (activityIDs,
-- numMembers, leaderOverallDungeonScore, ...) as "secret": indexing, comparing,
-- or iterating them from addon code taints execution and throws. issecretvalue()
-- lets us detect and bail before touching any of them.
local issecretvalue = issecretvalue or function() return false end

-- Sub-features (region tags, applicant sort) are gated by toggles in the
-- EUIReskins options panel, stored in EUIReskinsDB.modules (default on). Checked
-- at call time so flipping a switch applies on the next list refresh -- no reload.
local function ModuleOn(key)
    local db = EUIReskinsDB
    return not (db and db.modules and db.modules[key] == false)
end

-- ---- Look (matches the EUIReskins / ElvUI palette) -------------------------
local BG     = { 0.06, 0.06, 0.06 }
local BG_A   = 0.85
local BORDER = { 0, 0, 0, 1 }
local ACCENT = { 0.09, 0.52, 0.82 }
local PANEL_W = 188
local DUNGEONS_CATEGORY = GROUP_FINDER_CATEGORY_ID_DUNGEONS or 2

-- Classes that bring a Bloodlust/Heroism effect: Shaman (Bloodlust/Heroism),
-- Mage (Time Warp), Hunter (Primal Rage, via pet), Evoker (Fury of the Aspects).
local LUST_CLASSES = { MAGE = true, SHAMAN = true, HUNTER = true, EVOKER = true }
local function PlayerHasLust()
    local _, cls = UnitClass("player")
    return cls and LUST_CLASSES[cls] or false
end

local function FontPath()
    return (EllesmereUI and EllesmereUI.GetFontPath and EllesmereUI.GetFontPath("blizzardSkin"))
        or STANDARD_TEXT_FONT
end

-------------------------------------------------------------------------------
--  Saved state
-------------------------------------------------------------------------------
local DB        -- account-wide (filters, UI state)
local CharDB    -- per-character (signup roles + note)
local function InitDB()
    EUILFGFilterDB = EUILFGFilterDB or {}
    DB = EUILFGFilterDB
    EUILFGFilterCharDB = EUILFGFilterCharDB or {}
    CharDB = EUILFGFilterCharDB
    CharDB.signup = CharDB.signup or {}            -- inscrição (por personagem)
    CharDB.signup.roles = CharDB.signup.roles or {}   -- ["TANK"|"HEALER"|"DAMAGER"] = true
    DB.filters = DB.filters or {}
    local f = DB.filters
    f.dungeons     = f.dungeons or {}      -- [challengeMapID] = true (selected)
    f.leaderScore  = f.leaderScore  or 0
    f.dungeonScore = f.dungeonScore or 0
    f.hasTank      = f.hasTank      or false
    f.hasHealer    = f.hasHealer    or false
    f.roleAvailable= f.roleAvailable or false
    f.bloodlust    = f.bloodlust    or false
    f.noMyClass    = f.noMyClass    or false
    f.onlyEligible = f.onlyEligible or false  -- client-side, group-aware: hide groups with no slot for me/my group
    f.raids        = f.raids        or {}  -- [activityGroupID] = true (selected)
    f.raidDiffs    = f.raidDiffs    or {}  -- ["LFR"|"Normal"|"Heroic"|"Mythic"] = true
    if DB.optionsCollapsed == nil then DB.optionsCollapsed = false end  -- "Signup options" section state
    return DB
end

local function Filters() return (DB and DB.filters) or InitDB().filters end

-- Roles de inscrição escolhidas no painel "Signup options" (por personagem). Tabela
-- ["TANK"|"HEALER"|"DAMAGER"] = true; vazia significa "usar minha role atual".
local function SignupRoles() return (CharDB and CharDB.signup and CharDB.signup.roles) or {} end

local function AnyRaidFilterActive()
    local f = Filters()
    return next(f.raids) ~= nil or next(f.raidDiffs) ~= nil
end

local function AnyFilterActive()
    local f = Filters()
    if next(f.dungeons) then return true end
    if (f.leaderScore or 0) > 0 then return true end
    if (f.dungeonScore or 0) > 0 then return true end
    return f.hasTank or f.hasHealer or f.roleAvailable or f.bloodlust or f.noMyClass or f.onlyEligible
end

local function ResetFilters()
    local f = Filters()
    wipe(f.dungeons)
    f.leaderScore, f.dungeonScore = 0, 0
    f.hasTank, f.hasHealer, f.roleAvailable, f.bloodlust, f.noMyClass = false, false, false, false, false
    f.onlyEligible = false
    wipe(f.raids); wipe(f.raidDiffs)
end

-------------------------------------------------------------------------------
--  Small styled widgets (self-contained -- this is a separate addon)
-------------------------------------------------------------------------------
local function Backdrop(f, alpha)
    local bg = f:CreateTexture(nil, "BACKGROUND", nil, -7)
    bg:SetColorTexture(BG[1], BG[2], BG[3], alpha or BG_A)
    bg:SetAllPoints(f)
    f._bg = bg
    local function line()
        local t = f:CreateTexture(nil, "BORDER")
        t:SetColorTexture(BORDER[1], BORDER[2], BORDER[3], BORDER[4])
        return t
    end
    local t, b, l, r = line(), line(), line(), line()
    t:SetPoint("TOPLEFT");    t:SetPoint("TOPRIGHT");    t:SetHeight(1)
    b:SetPoint("BOTTOMLEFT");  b:SetPoint("BOTTOMRIGHT");  b:SetHeight(1)
    l:SetPoint("TOPLEFT");     l:SetPoint("BOTTOMLEFT");   l:SetWidth(1)
    r:SetPoint("TOPRIGHT");    r:SetPoint("BOTTOMRIGHT");  r:SetWidth(1)
    return bg
end

-- A flat button. With toggle=true it gains a persistent selected (accent) state.
local function MakeButton(parent, text, w, h, toggle, template)
    local b = CreateFrame("Button", nil, parent, template)
    b:SetSize(w, h)
    Backdrop(b, BG_A)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(); hl:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.20)
    local fs = b:CreateFontString(nil, "OVERLAY")
    fs:SetFont(FontPath(), 12, ""); fs:SetPoint("CENTER", 0, 0)
    fs:SetText(text); fs:SetTextColor(0.86, 0.86, 0.86)
    b.text = fs
    b._toggle = toggle
    function b:SetSelected(on)
        self._sel = on and true or false
        if on then
            self._bg:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.45)
            self.text:SetTextColor(1, 1, 1)
        else
            self._bg:SetColorTexture(BG[1], BG[2], BG[3], BG_A)
            self.text:SetTextColor(0.86, 0.86, 0.86)
        end
    end
    function b:IsSelected() return self._sel end
    function b:SetLabel(s) self.text:SetText(s) end
    function b:SetEnabledLook(on)
        self:SetEnabled(on)
        self.text:SetTextColor(on and 0.86 or 0.4, on and 0.86 or 0.4, on and 0.86 or 0.4)
    end
    return b
end

local function MakeNumberBox(parent, w, h, onChange)
    local eb = CreateFrame("EditBox", nil, parent)
    eb:SetSize(w, h)
    eb:SetAutoFocus(false); eb:SetNumeric(true); eb:SetMaxLetters(5)
    eb:SetFont(FontPath(), 12, ""); eb:SetJustifyH("CENTER")
    eb:SetTextColor(1, 1, 1); eb:SetTextInsets(4, 4, 0, 0)
    Backdrop(eb, BG_A)
    eb:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    eb:SetScript("OnEditFocusLost", function(self)
        if self:GetText() == "" then self:SetText("0") end
    end)
    eb:SetScript("OnTextChanged", function(self, user)
        if user then onChange(tonumber(self:GetText()) or 0) end
    end)
    return eb
end

local function MakeLabel(parent, text, size, accent)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    fs:SetFont(FontPath(), size or 12, "")
    fs:SetText(text)
    if accent then fs:SetTextColor(ACCENT[1], ACCENT[2], ACCENT[3])
    else fs:SetTextColor(0.86, 0.86, 0.86) end
    return fs
end

-- Texcoords into Interface\LFGFrame\UI-LFG-ICON-ROLES (256x256, 67x67 cells).
-- This is the texture/grid Blizzard's GetTexCoordsForRole uses; we fall back to a
-- manual grid so the crop is right even if that global is unavailable.
local function RoleTexCoords(role)
    if type(GetTexCoordsForRole) == "function" then return GetTexCoordsForRole(role) end
    local tw, th, cw, ch = 256, 256, 67, 67
    if role == "TANK"    then return GetTexCoordsByGrid(1, 2, tw, th, cw, ch)
    elseif role == "HEALER"  then return GetTexCoordsByGrid(2, 1, tw, th, cw, ch)
    elseif role == "DAMAGER" then return GetTexCoordsByGrid(2, 2, tw, th, cw, ch) end
end

-- A toggle button showing a single LFG role icon (Tank/Healer/DPS).
local ROLE_LABEL = { TANK = "Tank", HEALER = "Healer", DAMAGER = "DPS" }
local function MakeRoleButton(parent, role, w, h)
    local b = MakeButton(parent, "", w, h, true)
    if b.text then b.text:Hide() end
    local ic = b:CreateTexture(nil, "ARTWORK")
    ic:SetSize(h - 6, h - 6); ic:SetPoint("CENTER")
    ic:SetTexture("Interface\\LFGFrame\\UI-LFG-ICON-ROLES")
    ic:SetTexCoord(RoleTexCoords(role))
    b.icon = ic
    b.role = role
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(ROLE_LABEL[self.role] or self.role)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return b
end

-------------------------------------------------------------------------------
--  Mythic+ data helpers (all guarded -- these APIs are stable but we never
--  want a missing function to error the whole addon).
-------------------------------------------------------------------------------
-- Community abbreviations. Fill / correct these per season; otherwise we derive
-- initials from the dungeon name. Keyed by challengeMapID.
local DUNGEON_ABBR = {
    -- [<challengeMapID>] = "ABBR",
}

local function Abbrev(name, mapID)
    if DUNGEON_ABBR[mapID] then return DUNGEON_ABBR[mapID] end
    if not name then return "?" end
    local n = name:gsub("^[Tt]he ", ""):gsub("^Operation:%s*", "")
    local letters = {}
    for word in n:gmatch("%a+") do letters[#letters + 1] = word:sub(1, 1):upper() end
    local abbr = table.concat(letters)
    if #abbr < 2 then abbr = n:upper():gsub("%s", ""):sub(1, 4) end
    return abbr:sub(1, 4)
end

-- Current-season M+ dungeons as LFG *activity groups* (the IDs the in-game
-- Advanced Filter's `activities` field expects), so selection can be pushed
-- server-side instead of guessed at via challenge-map IDs.
local function GetSeasonDungeons()
    local out = {}
    if not (C_LFGList and C_LFGList.GetAvailableActivityGroups and C_LFGList.GetActivityGroupInfo) then
        return out
    end
    local filter = 0
    if Enum and Enum.LFGListFilter then
        filter = bit.bor(Enum.LFGListFilter.CurrentSeason or 0, Enum.LFGListFilter.PvE or 0)
    end
    local ok, groups = pcall(C_LFGList.GetAvailableActivityGroups, DUNGEONS_CATEGORY, filter)
    if not ok or type(groups) ~= "table" or #groups == 0 then
        ok, groups = pcall(C_LFGList.GetAvailableActivityGroups, DUNGEONS_CATEGORY, 0)
    end
    if ok and type(groups) == "table" then
        for _, gid in ipairs(groups) do
            local name = C_LFGList.GetActivityGroupInfo(gid)
            if name then
                out[#out + 1] = { groupID = gid, name = name, abbr = Abbrev(name, gid) }
            end
        end
    end
    table.sort(out, function(a, b) return (a.name or "") < (b.name or "") end)
    return out
end

-- Dungeon preview icons: build a name -> texture map from the Challenge Mode map
-- list (GetMapUIInfo returns name + the dungeon's icon texture), so each filter
-- toggle can show the dungeon art. Keyed by the localized dungeon name, which is
-- what GetActivityGroupInfo also returns.
local _dungeonTex
local function DungeonTexture(name)
    if not _dungeonTex then
        _dungeonTex = {}
        if C_ChallengeMode and C_ChallengeMode.GetMapTable and C_ChallengeMode.GetMapUIInfo then
            local ok, maps = pcall(C_ChallengeMode.GetMapTable)
            if ok and type(maps) == "table" then
                for _, mapID in ipairs(maps) do
                    local mname, _, _, tex = C_ChallengeMode.GetMapUIInfo(mapID)
                    if mname and tex then _dungeonTex[mname] = tex end
                end
            end
        end
    end
    return name and _dungeonTex[name]
end

local function GetAffixes()
    if not (C_MythicPlus and C_MythicPlus.GetCurrentAffixes) then return nil end
    local ok, affixes = pcall(C_MythicPlus.GetCurrentAffixes)
    if ok and type(affixes) == "table" then return affixes end
    return nil
end

local function GetOwnedKey()
    if not C_MythicPlus then return nil end
    local mapID = C_MythicPlus.GetOwnedKeystoneChallengeMapID and C_MythicPlus.GetOwnedKeystoneChallengeMapID()
    local level = C_MythicPlus.GetOwnedKeystoneLevel and C_MythicPlus.GetOwnedKeystoneLevel()
    if mapID and level and level > 0 then return mapID, level end
    return nil
end

local function MyRole()
    local idx = GetSpecialization and GetSpecialization()
    if idx and GetSpecializationRole then
        local role = GetSpecializationRole(idx)
        if role then return role end
    end
    return "DAMAGER"
end

-------------------------------------------------------------------------------
--  Raid data helpers
-------------------------------------------------------------------------------
local RAIDS_CATEGORY = 3   -- "Raids"; re-resolved by name at hook time

local function ResolveRaidsCategory()
    if not (C_LFGList and C_LFGList.GetAvailableCategories) then return end
    local getInfo = C_LFGList.GetLfgCategoryInfo or C_LFGList.GetCategoryInfo
    if not getInfo then return end
    for _, cid in ipairs(C_LFGList.GetAvailableCategories()) do
        local info = getInfo(cid)
        local name = (type(info) == "table" and info.name) or (type(info) == "string" and info)
        if type(name) == "string" and name:lower():find("raid") then
            RAIDS_CATEGORY = cid
            return
        end
    end
end

-- Current-tier ("Midnight") raids, pulled live from the Raids category's
-- activity groups so the list is always correct without hardcoding names.
local function GetCurrentRaids()
    local out, seen = {}, {}
    if not (C_LFGList and C_LFGList.GetAvailableActivityGroups and C_LFGList.GetActivityGroupInfo) then
        return out
    end
    local filterSets = {}
    if Enum and Enum.LFGListFilter then
        filterSets[#filterSets + 1] = bit.bor(Enum.LFGListFilter.CurrentExpansion or 0, Enum.LFGListFilter.PvE or 0)
        filterSets[#filterSets + 1] = bit.bor(Enum.LFGListFilter.Recommended or 0, Enum.LFGListFilter.PvE or 0)
    end
    filterSets[#filterSets + 1] = 0
    for _, filter in ipairs(filterSets) do
        local ok, groups = pcall(C_LFGList.GetAvailableActivityGroups, RAIDS_CATEGORY, filter)
        if ok and type(groups) == "table" then
            for _, gid in ipairs(groups) do
                if not seen[gid] then
                    local name = C_LFGList.GetActivityGroupInfo(gid)
                    if name then
                        seen[gid] = true
                        out[#out + 1] = { groupID = gid, name = name }
                    end
                end
            end
        end
        if #out > 0 then break end   -- first filter set that yields raids wins
    end
    return out
end

-- Difficulty bucket for a raid activity table.
local RAID_DIFF_BY_ID = { [17] = "LFR", [14] = "Normal", [15] = "Heroic", [16] = "Mythic" }
local function RaidDifficulty(a)
    local byID = a.difficultyID and RAID_DIFF_BY_ID[a.difficultyID]
    if byID then return byID end
    if a.isMythicActivity then return "Mythic"
    elseif a.isHeroicActivity then return "Heroic"
    elseif a.isNormalActivity then return "Normal"
    else return "LFR" end
end

-- Raid activity table for a search result. We're only ever called while the
-- search is on the Raids category, so the first activity IS the raid.
local function ResultRaid(info)
    local acts = info and info.activityIDs
    if type(acts) ~= "table" then return nil end
    for _, aid in ipairs(acts) do
        local a = C_LFGList.GetActivityInfoTable(aid)
        if a then return a end
    end
    return nil
end

-------------------------------------------------------------------------------
--  Result filtering
-------------------------------------------------------------------------------
-- Returns the M+ activity table + its mapID for a search result, or nil if the
-- listing is not a Mythic+ listing (those are left untouched).
local function ResultMythicPlus(info)
    local acts = info and info.activityIDs
    if type(acts) ~= "table" then return nil end
    for _, aid in ipairs(acts) do
        local a = C_LFGList.GetActivityInfoTable(aid)
        if a and a.isMythicPlusActivity then return a, a.mapID end
    end
    return nil
end

local panel, quickView, mplusView, raidView, affixHosts  -- forward (used by filtering below)
local EnsurePremadeShown  -- forward (used by ListMyKey below)
local currentSearchCategory   -- set by the LFGListSearchPanel_SetCategory hook

-- Which filter, if any, applies to the current search. Scoped tightly: the panel
-- must be open on the matching view AND the Blizzard search must be on the
-- matching category, so unrelated searches (and a hidden panel) pass through.
local function FilterContext()
    if not (panel and panel:IsShown()) then return nil end
    if mplusView and mplusView:IsShown() and currentSearchCategory == DUNGEONS_CATEGORY then
        return "mplus"
    end
    if raidView and raidView:IsShown() and currentSearchCategory == RAIDS_CATEGORY then
        return "raid"
    end
    return nil
end

-- Group-aware eligibility (mirrors RePGFinder's HasRemainingSlotsForLocalPlayerRole).
-- True if the listing still has an open slot for my role -- and, when I'm in a
-- party, for every role my whole group brings. Used by the "Only Eligible" filter.
local ROLE_REMAINING_KEY = { TANK = "TANK_REMAINING", HEALER = "HEALER_REMAINING", DAMAGER = "DAMAGER_REMAINING" }
local function HasOpenSlotForMe(resultID)
    local mc = C_LFGList.GetSearchResultMemberCounts(resultID)
    if not mc then return true end            -- can't tell -> don't hide
    if issecretvalue(mc) then return true end
    if IsInGroup() then
        local groupRoles = { TANK = 0, HEALER = 0, DAMAGER = 0 }
        local myRole = MyRole()
        if groupRoles[myRole] then groupRoles[myRole] = groupRoles[myRole] + 1 end
        local n = (GetNumGroupMembers and GetNumGroupMembers()) or 1
        for i = 1, n - 1 do                   -- excludes the player
            local role = UnitGroupRolesAssigned and UnitGroupRolesAssigned("party" .. i)
            if role and groupRoles[role] then groupRoles[role] = groupRoles[role] + 1 end
        end
        for role, amount in pairs(groupRoles) do
            if amount > 0 and (mc[ROLE_REMAINING_KEY[role]] or 0) < amount then return false end
        end
        return true
    end
    local role = MyRole()
    return (mc[ROLE_REMAINING_KEY[role]] or 0) > 0
end

local function PassesMythicPlus(resultID)
    local info = C_LFGList.GetSearchResultInfo(resultID)
    if not info then return true end
    local act = ResultMythicPlus(info)
    if not act then return false end          -- M+ only (server already scoped, belt-and-suspenders)

    local f = Filters()
    if f.onlyEligible and not HasOpenSlotForMe(resultID) then return false end
    -- Dungeon selection is handled server-side by the Advanced Filter; here we
    -- only apply the things the Advanced Filter can't express.
    if (f.leaderScore or 0) > 0 then
        if (info.leaderOverallDungeonScore or 0) < f.leaderScore then return false end
    end
    if (f.dungeonScore or 0) > 0 then
        local ds = info.leaderDungeonScoreInfo and info.leaderDungeonScoreInfo.mapScore or 0
        if ds < f.dungeonScore then return false end
    end
    if f.hasTank or f.hasHealer or f.roleAvailable then
        local mc = C_LFGList.GetSearchResultMemberCounts(resultID)
        if mc then
            if f.hasTank   and (mc.TANK   or 0) < 1 then return false end
            if f.hasHealer and (mc.HEALER or 0) < 1 then return false end
            if f.roleAvailable then
                local role = MyRole()
                local open = (role == "TANK"   and (mc.TANK   or 0) < 1)
                          or (role == "HEALER" and (mc.HEALER or 0) < 1)
                          or (role == "DAMAGER" and (mc.DAMAGER or 0) < 3)
                if not open then return false end
            end
        end
    end
    -- Bloodlust: if you can't bring lust yourself and the group is already 4/5
    -- with no lust-class among them, the final comp would have no lust -> hide.
    -- Groups with room (<4) or any lust present are kept. Bails (shows) if the
    -- member data is secret (instances) since we can't evaluate it.
    if f.bloodlust and not PlayerHasLust() then
        local n = info.numMembers
        if not issecretvalue(n) and n == 4 and C_LFGList.GetSearchResultPlayerInfo then
            local anySecret, hasLust = false, false
            for i = 1, 4 do
                local p = C_LFGList.GetSearchResultPlayerInfo(resultID, i)
                local cls = p and p.classFilename
                if cls == nil or issecretvalue(cls) then anySecret = true; break end
                if LUST_CLASSES[cls] then hasLust = true; break end
            end
            if not anySecret and not hasLust then return false end
        end
    end
    -- Hide groups that already contain your class. Reads each member's class;
    -- skips members whose data is secret (instances) rather than hiding on them.
    if f.noMyClass and C_LFGList.GetSearchResultPlayerInfo then
        local myCls = select(2, UnitClass("player"))
        local n = info.numMembers
        if myCls and not issecretvalue(n) then
            for i = 1, n do
                local p = C_LFGList.GetSearchResultPlayerInfo(resultID, i)
                local cls = p and p.classFilename
                if cls and not issecretvalue(cls) and cls == myCls then return false end
            end
        end
    end
    return true
end

local function PassesRaid(resultID)
    local info = C_LFGList.GetSearchResultInfo(resultID)
    if not info then return true end
    local a = ResultRaid(info)
    if not a then return false end   -- raid view shows only raid listings
    local f = Filters()
    if next(f.raidDiffs) then
        if not f.raidDiffs[RaidDifficulty(a)] then return false end
    end
    if next(f.raids) then
        if not (a.groupFinderActivityGroupID and f.raids[a.groupFinderActivityGroupID]) then
            return false
        end
    end
    return true
end

-- Re-run the (already fetched) result list through our filter and redisplay.
local _filterHooked = false
local function InstallFilterHook()
    if _filterHooked or type(LFGListUtil_SortSearchResults) ~= "function" then return end
    _filterHooked = true
    hooksecurefunc("LFGListUtil_SortSearchResults", function(self)
        if not (self and self.results) then return end
        local ctx = FilterContext()
        if not ctx then return end
        local passes = (ctx == "mplus") and PassesMythicPlus or PassesRaid
        local kept = {}
        for i = 1, #self.results do
            local rid = self.results[i]
            if passes(rid) then kept[#kept + 1] = rid end
        end
        if #kept ~= #self.results then
            wipe(self.results)
            for i = 1, #kept do self.results[i] = kept[i] end
            self.totalResults = #self.results
        end
    end)
end

local function RefreshSearch()
    local sp = LFGListFrame and LFGListFrame.SearchPanel
    if sp and sp:IsVisible() and type(LFGListSearchPanel_UpdateResultList) == "function" then
        LFGListSearchPanel_UpdateResultList(sp)
    end
end

-- One-click sign up: selecting an M+ result applies to it immediately with my
-- current role. Leader-only when grouped, never in combat, M+ only, and skips
-- listings already applied/applying so re-selecting an applied result is a no-op.
local _oneClickHooked = false
local function InstallOneClickHook()
    if _oneClickHooked or type(LFGListSearchPanel_SelectResult) ~= "function" then return end
    _oneClickHooked = true
    hooksecurefunc("LFGListSearchPanel_SelectResult", function(_, resultID)
        if not resultID then return end
        if not ModuleOn("oneClickSignup") then return end
        if InCombatLockdown() then return end
        if IsInGroup() and not UnitIsGroupLeader("player") then return end
        local info = C_LFGList.GetSearchResultInfo(resultID)
        if not info then return end
        if issecretvalue(info.activityIDs) then return end
        if not ResultMythicPlus(info) then return end          -- M+ only
        local _, appStatus = C_LFGList.GetApplicationInfo(resultID)
        if appStatus == "applied" or appStatus == "applying" then return end
        -- Sign up with the roles chosen in "Signup options"; if none are set, fall
        -- back to my current spec's role (the previous behaviour).
        local r = SignupRoles()
        local t, h, d = r.TANK == true, r.HEALER == true, r.DAMAGER == true
        if not (t or h or d) then
            local role = MyRole()
            t, h, d = role == "TANK", role == "HEALER", role == "DAMAGER"
        end
        pcall(C_LFGList.ApplyToGroup, resultID, t, h, d)
    end)
end

-- Push our M+ dungeon selection into Blizzard's server-side Advanced Filter
-- (Dungeons category only). We own only the dungeon list + "M+ difficulty" here;
-- role/score filters stay client-side, so we clear those advanced-filter fields
-- to avoid double-filtering.
local function ApplyMplusAdvancedFilter()
    if not (C_LFGList and C_LFGList.GetAdvancedFilter and C_LFGList.SaveAdvancedFilter) then return end
    local ok, af = pcall(C_LFGList.GetAdvancedFilter)
    if not ok or type(af) ~= "table" then return end
    local f = Filters()
    local acts = {}
    for gid in pairs(f.dungeons) do acts[#acts + 1] = gid end
    af.activities = acts                         -- empty == all M+ dungeons
    af.difficultyNormal  = false
    af.difficultyHeroic  = false
    af.difficultyMythic  = false
    af.difficultyMythicPlus = true               -- scope the search to M+ only
    af.generalPlaystyle1, af.generalPlaystyle2 = true, true
    af.generalPlaystyle3, af.generalPlaystyle4 = true, true
    af.hasTank, af.hasHealer = false, false
    af.needsTank, af.needsHealer, af.needsDamage, af.needsMyClass = false, false, false, false
    af.minimumRating = 0
    pcall(C_LFGList.SaveAdvancedFilter, af)
end

-- Apply the advanced filter and run a fresh server search. DoSearch -> C_LFGList.Search
-- is hardware-event gated, so only call this from a button/key OnClick.
local function MplusReSearch()
    ApplyMplusAdvancedFilter()
    local sp = LFGListFrame and LFGListFrame.SearchPanel
    if sp and type(LFGListSearchPanel_DoSearch) == "function" then
        pcall(LFGListSearchPanel_DoSearch, sp)
    end
end

-------------------------------------------------------------------------------
--  "List my key" -- best-effort prefill of the create-group panel. The final
--  "List Group" click stays with the player (C_LFGList.CreateListing is
--  hardware-event gated); we just select the activity + set title + playstyle.
-------------------------------------------------------------------------------
local function ListMyKey()
    EnsurePremadeShown()
    local lf = LFGListFrame
    if not (lf and lf.CategorySelection) then return end
    local cs = lf.CategorySelection
    -- Select the Dungeons category and show the category-selection screen, leaving
    -- the player one secure click ("Start a Group") from listing.
    --
    -- We deliberately do NOT open the create panel or select the keystone activity
    -- ourselves: LFGListEntryCreation_Select always ends in C_LFGList.SetEntryTitle
    -- for M+ activities, which is a PROTECTED function -- any addon-initiated call
    -- taints and is blocked (ADDON_ACTION_BLOCKED). When the player clicks
    -- Blizzard's own "Start a Group", Blizzard's secure code auto-selects the owned
    -- keystone (GetOwnedKeystoneActivityAndGroupAndLevel) and fills the title.
    if type(LFGListCategorySelection_SelectCategory) == "function" then
        pcall(LFGListCategorySelection_SelectCategory, cs, DUNGEONS_CATEGORY, 0)
    end
    if type(LFGListFrame_SetActivePanel) == "function" then
        pcall(LFGListFrame_SetActivePanel, lf, cs)
    end
end

-------------------------------------------------------------------------------
--  Panel
-------------------------------------------------------------------------------
panel, quickView, mplusView, raidView, affixHosts = nil, nil, nil, nil, {}

local function RefreshAffixRow(host)
    host.icons = host.icons or {}
    for _, ic in ipairs(host.icons) do ic:Hide() end
    local affixes = GetAffixes()
    if not affixes then return end
    local size, gap = 30, 5
    local total = #affixes
    local rowW = total * size + (total - 1) * gap
    for i, a in ipairs(affixes) do
        local ic = host.icons[i]
        if not ic then
            ic = CreateFrame("Button", nil, host)
            ic:SetSize(size, size)
            ic.tex = ic:CreateTexture(nil, "ARTWORK")
            ic.tex:SetAllPoints(); ic.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            Backdrop(ic, 0)
            ic:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
                local n, d = C_ChallengeMode.GetAffixInfo(self.affixID)
                GameTooltip:SetText(n or "")
                if d then GameTooltip:AddLine(d, 1, 1, 1, true) end
                GameTooltip:Show()
            end)
            ic:SetScript("OnLeave", function() GameTooltip:Hide() end)
            host.icons[i] = ic
        end
        local _, _, fileID = C_ChallengeMode.GetAffixInfo(a.id)
        ic.tex:SetTexture(fileID)
        ic.affixID = a.id
        ic:ClearAllPoints()
        ic:SetPoint("TOP", host, "TOP", -rowW / 2 + (i - 1) * (size + gap) + size / 2, -6)
        ic:Show()
    end
end

local keyButtons = {}
local function RefreshKeyButtons()
    local mapID, level = GetOwnedKey()
    local dungeon
    if mapID and C_ChallengeMode and C_ChallengeMode.GetMapUIInfo then
        dungeon = C_ChallengeMode.GetMapUIInfo(mapID)
    end
    for _, b in ipairs(keyButtons) do
        if mapID then
            if dungeon and dungeon ~= "" then
                b:SetLabel(("%s  +%d"):format(dungeon, level))
            else
                b:SetLabel(("List Key:  +%d"):format(level))
            end
            b:SetEnabledLook(true)
        else
            b:SetLabel("No Keystone")
            b:SetEnabledLook(false)
        end
    end
end

local dungeonButtons = {}
local mplusGrid, dungeonGridBuilt, RebuildDungeonGrid   -- lazy dungeon grid (data may not be ready at build time)
local function RefreshDungeonButtons()
    local f = Filters()
    for _, b in ipairs(dungeonButtons) do
        b:SetSelected(f.dungeons[b.groupID] == true)
    end
end

-- The List Key button forwards a *hardware* click into Blizzard's own
-- "Start a Group" button via a SecureActionButton (type="click"). Blizzard's
-- secure handler opens the create panel and -- for the Dungeons category --
-- auto-selects the owned keystone and sets its (protected) title, which an addon
-- cannot do directly without ADDON_ACTION_BLOCKED. PreClick first navigates to
-- the Dungeons category so the forwarded click lands there; if the secure click
-- can't fire (no keystone, not the group leader, in combat, ...) the player is
-- simply left on the Dungeons screen one manual click from listing.
local function MakeListKeyButton(parent)
    local key = MakeButton(parent, "List Key", PANEL_W - 24, 30, false, "SecureActionButtonTemplate")
    key:SetPoint("BOTTOM", 0, 8)
    key:RegisterForClicks("AnyUp", "AnyDown")
    key:SetAttribute("type", "click")
    key:SetScript("PreClick", function(self)
        if InCombatLockdown() then return end
        EnsurePremadeShown()
        local lf = LFGListFrame
        local cs = lf and lf.CategorySelection
        if not cs then return end
        if cs.selectedCategory ~= DUNGEONS_CATEGORY then
            if type(LFGListCategorySelection_SelectCategory) == "function" then
                pcall(LFGListCategorySelection_SelectCategory, cs, DUNGEONS_CATEGORY, 0)
            end
            if type(LFGListFrame_SetActivePanel) == "function" then
                pcall(LFGListFrame_SetActivePanel, lf, cs)
            end
        end
        if cs.StartGroupButton then
            self:SetAttribute("clickbutton", cs.StartGroupButton)
        end
    end)
    keyButtons[#keyButtons + 1] = key
    return key
end

local roleWidgets = {}
local function RefreshRoleWidgets()
    local f = Filters()
    if roleWidgets.roleAvailable then roleWidgets.roleAvailable:SetSelected(f.roleAvailable) end
    if roleWidgets.hasTank then roleWidgets.hasTank:SetSelected(f.hasTank) end
    if roleWidgets.hasHealer then roleWidgets.hasHealer:SetSelected(f.hasHealer) end
    if roleWidgets.bloodlust then roleWidgets.bloodlust:SetSelected(f.bloodlust) end
    if roleWidgets.noMyClass then roleWidgets.noMyClass:SetSelected(f.noMyClass) end
    if roleWidgets.onlyEligible then roleWidgets.onlyEligible:SetSelected(f.onlyEligible) end
    if roleWidgets.leaderBox then roleWidgets.leaderBox:SetText(tostring(f.leaderScore or 0)) end
    if roleWidgets.dungeonBox then roleWidgets.dungeonBox:SetText(tostring(f.dungeonScore or 0)) end
end

local raidButtons, raidDiffButtons = {}, {}
local function RefreshRaidButtons()
    local f = Filters()
    for _, b in ipairs(raidButtons)     do b:SetSelected(f.raids[b.groupID] == true) end
    for _, b in ipairs(raidDiffButtons) do b:SetSelected(f.raidDiffs[b.diff] == true) end
end

local ShowView, SelectLFGCategoryByName, GoToCategory, GoToRaids  -- forward

-- Force the Group Finder tab + the Premade Groups sub-frame (LFGListPVEStub) to
-- be visible, so a category launch always lands on the premade page.
EnsurePremadeShown = function()
    if InCombatLockdown() then return end   -- calling these taints PVEFrame:SetWidth() (protected in combat)
    if type(PVEFrame_ShowFrame) == "function" then
        pcall(PVEFrame_ShowFrame, "GroupFinderFrame")
    end
    local stub = _G.LFGListPVEStub
    if stub and type(GroupFinderFrame_ShowGroupFrame) == "function" then
        pcall(GroupFinderFrame_ShowGroupFrame, stub)
    end
end

local function BuildQuickView()
    local v = CreateFrame("Frame", nil, panel)
    v:SetAllPoints(panel)

    local affix = CreateFrame("Frame", nil, v)
    affix:SetPoint("TOPLEFT", 6, -6); affix:SetPoint("TOPRIGHT", -6, -6); affix:SetHeight(40)
    affixHosts[#affixHosts + 1] = affix

    local title = MakeLabel(v, "Quick Access", 16, true)
    title:SetPoint("TOP", affix, "BOTTOM", 0, -10)

    local cats = {
        { "Mythic+", function() ShowView("mplus"); ApplyMplusAdvancedFilter(); GoToCategory(DUNGEONS_CATEGORY, 0) end },
        { "Raids",   function() GoToRaids() end },
        { "Delves",  function() SelectLFGCategoryByName("delves") end },
        { "Quest",   function() SelectLFGCategoryByName("quest") end },
        { "Custom",  function() SelectLFGCategoryByName("custom") end },
    }
    local y = -78
    for _, c in ipairs(cats) do
        local b = MakeButton(v, c[1], PANEL_W - 24, 30)
        b:SetPoint("TOP", 0, y)
        b:SetScript("OnClick", c[2])
        y = y - 36
    end

    MakeListKeyButton(v)

    v:Hide()
    return v
end

local function BuildMplusView()
    local v = CreateFrame("Frame", nil, panel)
    v:SetAllPoints(panel)

    local affix = CreateFrame("Frame", nil, v)
    affix:SetPoint("TOPLEFT", 6, -6); affix:SetPoint("TOPRIGHT", -6, -6); affix:SetHeight(40)
    affixHosts[#affixHosts + 1] = affix

    local back = MakeButton(v, "<", 22, 18)
    back:SetPoint("TOPLEFT", 12, -50)
    back:SetScript("OnClick", function() ShowView("quick") end)

    -- Reset (X) -- top-right, same line as the back button. Clears all M+ filters.
    local reset = MakeButton(v, "X", 22, 18)
    reset:SetPoint("TOPRIGHT", -12, -50)
    reset:SetScript("OnClick", function()
        ResetFilters(); RefreshDungeonButtons(); RefreshRoleWidgets(); MplusReSearch()
    end)

    -- The dungeon toggles live in their own container so everything below can
    -- anchor to its BOTTOM and reflow when it fills. The Premade activity list is
    -- frequently NOT available when the panel first builds, so the grid is built
    -- lazily and retried on every mplus-view show until C_LFGList returns the
    -- season's dungeons. The default height reserves ~4 rows so the layout reads
    -- correctly before the data arrives (this was the "dungeons never show, but
    -- the rating/role filters do" bug -- the grid was built once, while empty).
    local colW = (PANEL_W - 24 - 8) / 2
    local grid = CreateFrame("Frame", nil, v)
    grid:SetPoint("TOPLEFT", 12, -74)
    grid:SetWidth(PANEL_W - 24)
    grid:SetHeight(120)
    mplusGrid = grid

    RebuildDungeonGrid = function()
        if dungeonGridBuilt or not mplusGrid then return end
        local dungeons = GetSeasonDungeons()
        if #dungeons == 0 then return end          -- data not ready yet; try again next show
        for i, d in ipairs(dungeons) do
            local b = MakeButton(mplusGrid, d.abbr, colW, 26, true)
            local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
            b:SetPoint("TOPLEFT", col * (colW + 8), -row * 30)
            b.groupID, b.dungeonName = d.groupID, d.name
            -- preview icon (left-center) + abbreviation (right-center)
            local tex = DungeonTexture(d.name)
            if tex and b.text then
                local ic = b:CreateTexture(nil, "ARTWORK")
                ic:SetSize(20, 20)
                ic:SetPoint("LEFT", 4, 0)
                ic:SetTexture(tex)
                ic:SetTexCoord(0.10, 0.90, 0.10, 0.90)
                b.preview = ic
                b.text:ClearAllPoints()
                b.text:SetPoint("RIGHT", -8, 0)
            end
            b:SetScript("OnClick", function(self)
                local f = Filters()
                f.dungeons[self.groupID] = (not f.dungeons[self.groupID]) or nil
                self:SetSelected(f.dungeons[self.groupID] == true)
                MplusReSearch()
            end)
            b:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(self.dungeonName or self.text:GetText())
                GameTooltip:Show()
            end)
            b:SetScript("OnLeave", function() GameTooltip:Hide() end)
            dungeonButtons[#dungeonButtons + 1] = b
        end
        local rows = math.max(math.ceil(#dungeons / 2), 1)
        mplusGrid:SetHeight(rows * 30)
        dungeonGridBuilt = true
        RefreshDungeonButtons()
    end

    -- Score inputs (anchored under the grid so they move when it fills).
    local function scoreRow(label, yoff, key)
        local row = CreateFrame("Frame", nil, v)
        row:SetSize(PANEL_W - 24, 24)
        row:SetPoint("TOPLEFT", grid, "BOTTOMLEFT", 0, yoff)
        Backdrop(row, BG_A)
        local lbl = MakeLabel(row, label, 11)
        lbl:SetPoint("LEFT", 8, 0)
        local box = MakeNumberBox(row, 44, 18, function(val)
            Filters()[key] = val; RefreshSearch()
        end)
        box:SetPoint("RIGHT", -5, 0)
        return box
    end
    roleWidgets.leaderBox  = scoreRow("Leader Score Over",  -8,  "leaderScore")
    roleWidgets.dungeonBox = scoreRow("Dungeon Score Over", -38, "dungeonScore")

    -- Role Available / Only Eligible (split, same line). Both answer "is there
    -- room for me?": Role Available checks my role against a fixed 1/1/3 comp;
    -- Only Eligible uses the leader's declared open slots and is group-aware.
    local sideMargin, midGap = 12, 8
    local halfW = (PANEL_W - sideMargin * 2 - midGap) / 2
    local ra = MakeButton(v, "Role Available", halfW, 24, true)
    ra:SetPoint("TOPLEFT", grid, "BOTTOMLEFT", 0, -72)
    ra:SetScript("OnClick", function(self)
        local f = Filters(); f.roleAvailable = not f.roleAvailable
        self:SetSelected(f.roleAvailable); RefreshSearch()
    end)
    roleWidgets.roleAvailable = ra

    local oe = MakeButton(v, "Only Eligible", halfW, 24, true)
    oe:SetPoint("TOPRIGHT", grid, "BOTTOMRIGHT", 0, -72)
    oe:SetScript("OnClick", function(self)
        local f = Filters(); f.onlyEligible = not f.onlyEligible
        self:SetSelected(f.onlyEligible); RefreshSearch()
    end)
    roleWidgets.onlyEligible = oe

    -- Has Tank / Has Healer (split) -- same 12px margins as the rows above.
    local ht = MakeButton(v, "Has Tank", halfW, 24, true)
    ht:SetPoint("TOPLEFT", grid, "BOTTOMLEFT", 0, -100)
    ht:SetScript("OnClick", function(self)
        local f = Filters(); f.hasTank = not f.hasTank
        self:SetSelected(f.hasTank); RefreshSearch()
    end)
    roleWidgets.hasTank = ht
    local hh = MakeButton(v, "Has Healer", halfW, 24, true)
    hh:SetPoint("TOPRIGHT", grid, "BOTTOMRIGHT", 0, -100)
    hh:SetScript("OnClick", function(self)
        local f = Filters(); f.hasHealer = not f.hasHealer
        self:SetSelected(f.hasHealer); RefreshSearch()
    end)
    roleWidgets.hasHealer = hh

    -- Bloodlust / Hide Class (split, like Has Tank/Has Healer) -- extra gap above.
    local bl = MakeButton(v, "Bloodlust", halfW, 24, true)
    bl:SetPoint("TOPLEFT", grid, "BOTTOMLEFT", 0, -134)
    bl:SetScript("OnClick", function(self)
        local f = Filters(); f.bloodlust = not f.bloodlust
        self:SetSelected(f.bloodlust); MplusReSearch()
    end)
    roleWidgets.bloodlust = bl

    local nmc = MakeButton(v, "Hide Class", halfW, 24, true)
    nmc:SetPoint("TOPRIGHT", grid, "BOTTOMRIGHT", 0, -134)
    nmc:SetScript("OnClick", function(self)
        local f = Filters(); f.noMyClass = not f.noMyClass
        self:SetSelected(f.noMyClass); MplusReSearch()
    end)
    roleWidgets.noMyClass = nmc

    -- List key (bottom).
    MakeListKeyButton(v)

    RebuildDungeonGrid()      -- first attempt (no-op if the activity list isn't ready)

    v:Hide()
    return v
end

local function BuildRaidView()
    local v = CreateFrame("Frame", nil, panel)
    v:SetAllPoints(panel)

    local back = MakeButton(v, "<", 22, 18)
    back:SetPoint("TOPLEFT", 12, -10)
    back:SetScript("OnClick", function() ShowView("quick") end)

    local title = MakeLabel(v, "Raids", 16, true)
    title:SetPoint("TOP", 0, -12)

    -- Difficulty row (LFR / Normal / Heroic / Mythic) as two rows of two.
    local diffLabel = MakeLabel(v, "Difficulty", 11)
    diffLabel:SetPoint("TOPLEFT", 12, -42)
    local diffs = { "LFR", "Normal", "Heroic", "Mythic" }
    local sideMargin, midGap = 12, 8
    local halfW = (PANEL_W - sideMargin * 2 - midGap) / 2
    for i, d in ipairs(diffs) do
        local b = MakeButton(v, d, halfW, 24, true)
        local col = (i - 1) % 2
        local row = math.floor((i - 1) / 2)
        b:SetPoint("TOPLEFT", sideMargin + col * (halfW + midGap), -58 - row * 28)
        b.diff = d
        b:SetScript("OnClick", function(self)
            local f = Filters()
            f.raidDiffs[self.diff] = (not f.raidDiffs[self.diff]) or nil
            self:SetSelected(f.raidDiffs[self.diff] == true)
            RefreshSearch()
        end)
        raidDiffButtons[#raidDiffButtons + 1] = b
    end

    -- Raid selection (one per row, dynamic from the current tier).
    local raidLabel = MakeLabel(v, "Raids", 11)
    raidLabel:SetPoint("TOPLEFT", 12, -120)
    local raids = GetCurrentRaids()
    local ry = -136
    for _, r in ipairs(raids) do
        local b = MakeButton(v, r.name, PANEL_W - 24, 24, true)
        b:SetPoint("TOP", 0, ry)
        b.groupID = r.groupID
        b:SetScript("OnClick", function(self)
            local f = Filters()
            f.raids[self.groupID] = (not f.raids[self.groupID]) or nil
            self:SetSelected(f.raids[self.groupID] == true)
            RefreshSearch()
        end)
        raidButtons[#raidButtons + 1] = b
        ry = ry - 28
    end
    if #raids == 0 then
        local none = MakeLabel(v, "Open the raid list once to populate.", 10)
        none:SetPoint("TOP", 0, ry); none:SetTextColor(0.6, 0.6, 0.6)
    end

    -- Default (reset).
    local def = MakeButton(v, "Default", PANEL_W - 24, 24)
    def:SetPoint("BOTTOM", 0, 12)
    def:SetScript("OnClick", function()
        ResetFilters(); RefreshRaidButtons(); RefreshSearch()
    end)

    v:Hide()
    return v
end

ShowView = function(which)
    if not panel then return end
    quickView:Hide(); mplusView:Hide(); if raidView then raidView:Hide() end
    if which == "mplus" then
        mplusView:Show()
        if RebuildDungeonGrid then RebuildDungeonGrid() end   -- fill the grid once data is ready
        RefreshDungeonButtons(); RefreshRoleWidgets()
    elseif which == "raid" then
        if raidView then raidView:Show(); RefreshRaidButtons() end
    else
        quickView:Show()
    end
    for _, host in ipairs(affixHosts) do RefreshAffixRow(host) end
    RefreshKeyButtons()
end

-- Navigate the Premade Group Finder to a category AND run the search, exactly
-- like clicking a category + "Find a Group" (verified against Blizzard's
-- LFGListCategorySelection_StartFindGroup). Must be called from a button
-- OnClick -- LFGListSearchPanel_DoSearch inside it is hardware-event gated.
GoToCategory = function(categoryID, filters)
    EnsurePremadeShown()
    local lf = LFGListFrame
    if not (lf and lf.CategorySelection) then return end
    local cs = lf.CategorySelection
    if type(LFGListCategorySelection_SelectCategory) == "function" then
        pcall(LFGListCategorySelection_SelectCategory, cs, categoryID, filters or 0)
    end
    if type(LFGListCategorySelection_StartFindGroup) == "function" then
        pcall(LFGListCategorySelection_StartFindGroup, cs)   -- clears, sets category, searches, shows results
    end
end

-- Raids: jump straight to the current-tier ("Midnight") raid listing.
GoToRaids = function()
    ShowView("raid")
    local recommended = (Enum and Enum.LFGListFilter and Enum.LFGListFilter.Recommended) or 0
    GoToCategory(RAIDS_CATEGORY, recommended)
end

-- Resolve a category by display name, then navigate to it.
SelectLFGCategoryByName = function(want)
    if not (C_LFGList and C_LFGList.GetAvailableCategories) then return end
    local getInfo = C_LFGList.GetLfgCategoryInfo or C_LFGList.GetCategoryInfo
    if not getInfo then return end
    for _, cid in ipairs(C_LFGList.GetAvailableCategories()) do
        local info = getInfo(cid)
        local name = (type(info) == "table" and info.name) or (type(info) == "string" and info)
        if type(name) == "string" then
            local low = name:lower()
            if (want == "delves" and low:find("delve"))
            or (want == "quest"  and low:find("quest"))
            or (want == "custom" and low:find("custom")) then
                ShowView("quick")
                GoToCategory(cid, 0)
                return
            end
        end
    end
end

-------------------------------------------------------------------------------
--  "LFG Options" -- collapsible section pinned just below the filter panel.
--  For now it only provides the expand/collapse chrome (empty body); option
--  widgets get added here later. Collapsed state persists in EUILFGFilterDB.
-------------------------------------------------------------------------------
local optionsSection, optionsBody, optionsArrow
local OPTIONS_HEADER_H = 24
local OPTIONS_BODY_H   = 116

local signupRoleButtons = {}

-- Sync the role toggles with the saved state, disabling role buttons the player's
-- spec can't fill (UnitGetAvailableRoles). The note box is Blizzard's protected
-- EditBox, so it's not touched here.
local function RefreshSignupWidgets()
    if not (CharDB and CharDB.signup) then return end
    local r = CharDB.signup.roles or {}
    local canTank, canHeal, canDPS = UnitGetAvailableRoles("player")
    local canRole = { TANK = canTank, HEALER = canHeal, DAMAGER = canDPS }
    for _, b in ipairs(signupRoleButtons) do
        local allowed = canRole[b.role] and true or false
        b:SetSelected(r[b.role] == true)
        b:SetEnabled(allowed)
        if b.icon then b.icon:SetDesaturated(not allowed); b.icon:SetAlpha(allowed and 1 or 0.35) end
    end
end

local function RefreshOptionsCollapsed()
    if not optionsSection then return end
    local collapsed = DB and DB.optionsCollapsed
    if collapsed then
        optionsBody:Hide()
        optionsSection:SetHeight(OPTIONS_HEADER_H)
        optionsArrow:SetText("+")
    else
        optionsBody:Show()
        optionsSection:SetHeight(OPTIONS_HEADER_H + OPTIONS_BODY_H)
        optionsArrow:SetText("\226\128\147")   -- en dash "–" as the open (minus) glyph
    end
end

local function BuildOptionsSection()
    local s = CreateFrame("Frame", nil, panel)
    s:SetPoint("TOPLEFT", panel, "BOTTOMLEFT", 0, -6)
    s:SetPoint("TOPRIGHT", panel, "BOTTOMRIGHT", 0, -6)
    s:SetHeight(OPTIONS_HEADER_H)
    Backdrop(s, BG_A)
    optionsSection = s

    -- Clickable header bar -- whole bar toggles collapse/expand.
    local header = CreateFrame("Button", nil, s)
    header:SetPoint("TOPLEFT"); header:SetPoint("TOPRIGHT")
    header:SetHeight(OPTIONS_HEADER_H)
    local hl = header:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(); hl:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.18)

    local title = MakeLabel(header, "Signup options", 13, true)
    title:SetPoint("LEFT", 8, 0)

    optionsArrow = MakeLabel(header, "\226\128\147", 16, false)
    optionsArrow:SetPoint("RIGHT", -10, 0)

    header:SetScript("OnClick", function()
        if not DB then return end
        DB.optionsCollapsed = not DB.optionsCollapsed
        RefreshOptionsCollapsed()
    end)

    -- Body -- signup role selection + application note.
    local body = CreateFrame("Frame", nil, s)
    body:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, 0)
    body:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, 0)
    body:SetHeight(OPTIONS_BODY_H)
    optionsBody = body

    -- Thin separator under the header.
    local sep = body:CreateTexture(nil, "ARTWORK")
    sep:SetColorTexture(BORDER[1], BORDER[2], BORDER[3], BORDER[4])
    sep:SetPoint("TOPLEFT", 0, 0); sep:SetPoint("TOPRIGHT", 0, 0); sep:SetHeight(1)

    -- "Sign up as:" -- role toggles (Tank / Healer / DPS). These drive the role(s)
    -- the one-click signup applies with (see InstallOneClickHook).
    local roleLabel = MakeLabel(body, "Sign up as:", 11)
    roleLabel:SetPoint("TOPLEFT", 8, -10)

    local rbW, rbH, rbGap = 30, 24, 6
    for i, role in ipairs({ "TANK", "HEALER", "DAMAGER" }) do
        local b = MakeRoleButton(body, role, rbW, rbH)
        b:SetPoint("TOPLEFT", roleLabel, "BOTTOMLEFT", (i - 1) * (rbW + rbGap), -6)
        b:SetScript("OnClick", function(self)
            local sg = CharDB.signup; sg.roles = sg.roles or {}
            sg.roles[self.role] = (not sg.roles[self.role]) or nil
            self:SetSelected(sg.roles[self.role] == true)
        end)
        signupRoleButtons[#signupRoleButtons + 1] = b
    end

    -- Application note. We RE-PARENT Blizzard's native note box
    -- (LFGListApplicationDialog.Description) into our panel -- the exact approach
    -- PGFinder uses. Because it stays the live note widget, C_LFGList.ApplyToGroup
    -- sends whatever is typed here even on a one-click signup (which never opens
    -- the dialog). Its text is also persisted per-character.
    local noteLabel = MakeLabel(body, "Note", 11)
    noteLabel:SetPoint("TOPLEFT", roleLabel, "BOTTOMLEFT", 0, -40)

    local desc = _G.LFGListApplicationDialog and _G.LFGListApplicationDialog.Description
    if desc and desc.EditBox then
        desc:SetParent(body)
        desc:ClearAllPoints()
        desc:SetPoint("TOPLEFT", noteLabel, "BOTTOMLEFT", 0, -6)
        desc:SetSize(PANEL_W - 24, 22)
        Backdrop(desc, BG_A)
        local eb = desc.EditBox
        eb:SetMaxLetters(50)
        eb:SetSize(PANEL_W - 24, 22)
        eb:SetTextColor(1, 1, 1)
        -- This is Blizzard's PROTECTED note EditBox: addons may re-anchor/resize it
        -- (as PGFinder does), but calling :SetText is illegal ("disabled by security
        -- settings"). So the note can't be pre-filled or persisted -- the player
        -- types it each session, and it's the live buffer ApplyToGroup reads.
    end

    -- Default the role selection to my current spec's role the first time.
    if not next(CharDB.signup.roles) then CharDB.signup.roles[MyRole()] = true end
    RefreshSignupWidgets()

    RefreshOptionsCollapsed()
end

local HookRaiderIO
local function BuildPanel()
    if panel then return end
    -- Guard against two copies of this feature loading at once (e.g. the old
    -- standalone EUILFGFilter still installed alongside this one) -- otherwise
    -- both build a panel at the same anchor and they overlap.
    if _G.__EUILFGFilterBuilt then return end
    _G.__EUILFGFilterBuilt = true
    InitDB()
    -- RaiderIO's profile anchors to the right of a frame named
    -- "PremadeGroupsFilterDialog" (its built-in filter-addon integration). If PGF
    -- itself isn't loaded, we take that name so RaiderIO snaps to OUR right
    -- instead of overlapping us. Otherwise use our own name and let PGF have it.
    local name = (_G.PremadeGroupsFilterDialog == nil) and "PremadeGroupsFilterDialog" or "EUILFGFilterPanel"
    -- Parent to UIParent (not PVEFrame) and merely ANCHOR to PVEFrame. As an
    -- addon-created (tainted) child of PVEFrame the panel gets walked during
    -- PVEFrame's combat relayout, which taints Blizzard's protected
    -- PVEFrame:SetWidth() and blocks opening the Group Finder in combat.
    panel = CreateFrame("Frame", name, UIParent)
    panel:SetWidth(PANEL_W)
    if PVEFrame then
        -- Sit just off the right edge of the whole PVE frame (small gap), full
        -- height, consistent across every PVE tab.
        panel:SetPoint("TOPLEFT", PVEFrame, "TOPRIGHT", 8, 0)
        panel:SetPoint("BOTTOMLEFT", PVEFrame, "BOTTOMRIGHT", 8, 0)
    else
        panel:SetPoint("CENTER"); panel:SetHeight(420)
    end
    panel:SetFrameStrata(PVEFrame and PVEFrame:GetFrameStrata() or "HIGH")
    Backdrop(panel, BG_A)

    quickView = BuildQuickView()
    mplusView = BuildMplusView()
    raidView  = BuildRaidView()
    BuildOptionsSection()
    ShowView("quick")
    panel:Hide()

    HookRaiderIO()
end

-- Belt-and-suspenders for RaiderIO: it anchors its LFG profile to the right of a
-- frame named "PremadeGroupsFilterDialog" (which we adopt above). In case that
-- name was taken, we also actively pin RaiderIO's profile tooltip to our right
-- whenever it appears, so it can never clip over the panel.
HookRaiderIO = function()
    local anchor = _G.RaiderIO_ProfileTooltipAnchor
    local tip    = _G.RaiderIO_ProfileTooltip
    if not (anchor and tip) then return end
    local function pin()
        if not (panel and panel:IsShown()) then return end
        anchor:ClearAllPoints()
        anchor:SetPoint("TOPLEFT", panel, "TOPRIGHT", 4, 0)
    end
    tip:HookScript("OnShow", pin)
end

-------------------------------------------------------------------------------
--  Visibility: shown whenever the PVE frame is up, EXCEPT on the PvP tab.
-------------------------------------------------------------------------------
local _lfgDisabled = false   -- set when the user picks "Disable LFG Filter" in the conflict popup
local function ShouldShow()
    if _lfgDisabled then return false end
    if not (PVEFrame and PVEFrame:IsShown()) then return false end
    if PVPUIFrame and PVPUIFrame:IsShown() then return false end   -- PvP tab active
    return true
end

local function UpdatePanelVisibility()
    if not panel then return end
    if ShouldShow() then
        panel:Show()
        for _, host in ipairs(affixHosts) do RefreshAffixRow(host) end
        RefreshKeyButtons(); RefreshDungeonButtons(); RefreshRoleWidgets(); RefreshRaidButtons(); RefreshSignupWidgets()
    else
        panel:Hide()
    end
end

-- Keep our M+ view in sync with whatever category the Premade search is on,
-- whether the player got there via our buttons or Blizzard's own UI.
local function SyncViewToCategory(categoryID)
    currentSearchCategory = categoryID
    if not panel then return end
    if categoryID == DUNGEONS_CATEGORY then
        ShowView("mplus")
    elseif categoryID == RAIDS_CATEGORY then
        ShowView("raid")
    else
        ShowView("quick")
    end
end

-- This feature ships inside EUIReskins as a toggleable module. It stays dormant
-- unless EUIReskinsDB.modules.lfgFilter is enabled (defaults on; toggles apply on
-- reload, matching the other reskin modules).
local function LFGFilterEnabled()
    return not (EUIReskinsDB and EUIReskinsDB.modules and EUIReskinsDB.modules.lfgFilter == false)
end

-- Premade Groups Filter (PGF) drives + reskins the same Group Finder we do, so
-- running both at once double-skins and double-filters. If both are active we put
-- up an EUI-styled warning offering to turn our module off.
local function PGFLoaded()
    local f = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    return (f and f("PremadeGroupsFilter")) and true or false
end

local function DisableLFGFilter()
    EUIReskinsDB = EUIReskinsDB or {}
    EUIReskinsDB.modules = EUIReskinsDB.modules or {}
    EUIReskinsDB.modules.lfgFilter = false
    _lfgDisabled = true
    if panel then panel:Hide() end
    print("|cff1a85d1EUI|r LFG Filter disabled. It will stay off until you re-enable the module.")
end

local _pgfPopup
local function ShowPGFConflictPopup()
    if _pgfPopup then _pgfPopup:Show(); return end
    local p = CreateFrame("Frame", "EUILFGFilterConflictPopup", UIParent)
    p:SetSize(384, 168)
    p:SetPoint("CENTER", 0, 120)
    p:SetFrameStrata("FULLSCREEN_DIALOG")
    if p.SetToplevel then p:SetToplevel(true) end
    Backdrop(p, 0.97)

    local title = p:CreateFontString(nil, "OVERLAY")
    title:SetFont(FontPath(), 15, "OUTLINE")
    title:SetPoint("TOP", 0, -16)
    title:SetText("Addon Conflict")
    title:SetTextColor(0.30, 0.68, 1.00)

    local msg = p:CreateFontString(nil, "OVERLAY")
    msg:SetFont(FontPath(), 12, "")
    msg:SetPoint("TOP", 0, -46)
    msg:SetWidth(344)
    msg:SetJustifyH("CENTER")
    msg:SetText("The EUI Reskins |cffffffffLFG Filter|r and |cffffffffPremade Groups Filter|r are both enabled. "
        .. "They drive and reskin the same Group Finder and will conflict.\n\nDisable the EUI LFG Filter?")
    msg:SetTextColor(0.82, 0.82, 0.82)

    local disable = MakeButton(p, "Disable LFG Filter", 168, 26)
    disable:SetPoint("BOTTOMLEFT", 18, 18)
    disable:SetScript("OnClick", function() DisableLFGFilter(); p:Hide() end)

    local later = MakeButton(p, "Later", 120, 26)
    later:SetPoint("BOTTOMRIGHT", -18, 18)
    later:SetScript("OnClick", function() p:Hide() end)

    _pgfPopup = p
end

local _pgfChecked
local function CheckPGFConflict()
    if _pgfChecked then return end          -- once per session; "Later" dismisses until next login
    if not LFGFilterEnabled() or _lfgDisabled then return end
    if not PGFLoaded() then return end
    _pgfChecked = true
    ShowPGFConflictPopup()
end

-------------------------------------------------------------------------------
--  Search-result preview: spec icons + leader M+ score (dungeons only).
--  Verified against LFGListInfoDocumentation:
--    entry.resultID -> C_LFGList.GetSearchResultInfo(resultID):
--        .activityIDs / .numMembers / .leaderOverallDungeonScore / .isDelisted
--    C_LFGList.GetSearchResultPlayerInfo(resultID, i):
--        .classFilename / .specName / .assignedRole
--    C_LFGList.GetActivityInfoTable(id).isMythicPlusActivity / .categoryID
-------------------------------------------------------------------------------
local _entryFFD = setmetatable({}, { __mode = "k" })
local function EntryData(f) local t = _entryFFD[f]; if not t then t = {}; _entryFFD[f] = t end return t end
local ROLE_RANK = { TANK = 1, HEALER = 2, DAMAGER = 3, NONE = 4 }

local _specIcon
local function BuildSpecIcons()
    if _specIcon then return end
    _specIcon = {}
    local num = (GetNumClasses and GetNumClasses()) or 13
    for cid = 1, num do
        local file
        if C_CreatureInfo and C_CreatureInfo.GetClassInfo then
            local ci = C_CreatureInfo.GetClassInfo(cid); file = ci and ci.classFile
        end
        if file and GetNumSpecializationsForClassID and GetSpecializationInfoForClassID then
            _specIcon[file] = {}
            for s = 1, (GetNumSpecializationsForClassID(cid) or 0) do
                local _, name, _, icon = GetSpecializationInfoForClassID(cid, s)
                if name and icon then _specIcon[file][name] = icon end
            end
        end
    end
end
local function SpecIconFor(classFile, specName)
    BuildSpecIcons()
    return classFile and specName and _specIcon[classFile] and _specIcon[classFile][specName] or nil
end

-- A single preview slot: a dark bordered box (a clear "a spec goes here" marker)
-- with a spec/role icon on top; left as just the box when no member fills it.
local function MakePreviewSlot(parent, size)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(size, size)
    local bg = f:CreateTexture(nil, "BACKGROUND")
    bg:SetColorTexture(0.05, 0.05, 0.05, 0.85); bg:SetAllPoints(f)
    local icon = f:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("TOPLEFT", 1, -1); icon:SetPoint("BOTTOMRIGHT", -1, 1)
    local edges = {}
    local function edge() local t = f:CreateTexture(nil, "OVERLAY"); t:SetColorTexture(0, 0, 0, 1); edges[#edges + 1] = t; return t end
    local a, b, c, e = edge(), edge(), edge(), edge()
    a:SetPoint("TOPLEFT");    a:SetPoint("TOPRIGHT");    a:SetHeight(1)
    b:SetPoint("BOTTOMLEFT"); b:SetPoint("BOTTOMRIGHT"); b:SetHeight(1)
    c:SetPoint("TOPLEFT");    c:SetPoint("BOTTOMLEFT");  c:SetWidth(1)
    e:SetPoint("TOPRIGHT");   e:SetPoint("BOTTOMRIGHT"); e:SetWidth(1)
    return { frame = f, icon = icon, bg = bg, edges = edges }
end

local function UpdateEntryPreview(entry)
    if not entry or entry:IsForbidden() then return end
    if not (C_LFGList and C_LFGList.GetSearchResultInfo) then return end
    local resultID = entry.resultID
    if not resultID then return end
    local info = C_LFGList.GetSearchResultInfo(resultID)
    if not info then return end

    local d = EntryData(entry)
    if not d.specRow then
        d.specRow = CreateFrame("Frame", nil, entry)
        d.specRow:SetFrameLevel((entry:GetFrameLevel() or 1) + 5)
        d.slots = {}
        d.io = entry:CreateFontString(nil, "OVERLAY")
        d.io:SetFont(FontPath(), 10, "OUTLINE")
    end
    if d.slots then for _, s in ipairs(d.slots) do s.frame:Hide() end end
    d.io:Hide()

    -- In raid instances / combat the listing fields are secret. Touching them
    -- (index/compare/loop) taints execution and errors, which then breaks
    -- Blizzard's own entry update. Detect it and bail, restoring Blizzard's
    -- display, before reading anything secret.
    if issecretvalue(info.activityIDs) or issecretvalue(info.numMembers)
       or issecretvalue(info.leaderOverallDungeonScore) then
        if entry.DataDisplay then entry.DataDisplay:SetAlpha(1) end
        return
    end

    local actID = info.activityIDs and info.activityIDs[1]
    local act = actID and C_LFGList.GetActivityInfoTable and C_LFGList.GetActivityInfoTable(actID)
    local isDungeon = act and (act.isMythicPlusActivity or act.categoryID == DUNGEONS_CATEGORY)
    local dd = entry.DataDisplay

    if not (isDungeon and not entry.isApplication and not info.isDelisted) then
        if dd then dd:SetAlpha(1) end          -- non-dungeon: leave Blizzard's display alone
        return
    end

    -- Present members, sorted into the standard role order (T, H, D, D, D).
    local members = {}
    for i = 1, (info.numMembers or 0) do
        local p = C_LFGList.GetSearchResultPlayerInfo and C_LFGList.GetSearchResultPlayerInfo(resultID, i)
        if p then members[#members + 1] = p end
    end
    table.sort(members, function(a, b) return (ROLE_RANK[a.assignedRole] or 9) < (ROLE_RANK[b.assignedRole] or 9) end)

    local maxSlots = (act and act.maxNumPlayers) or 5
    if maxSlots < 1 then maxSlots = 5 end
    local size, gap = 18, 2

    -- Swap Blizzard's circles for our row. Anchor to the ENTRY's right edge (not the
    -- data-display) so the row never clips off the right side, sitting just below
    -- centre to leave room for the score above it.
    if dd then dd:SetAlpha(0) end
    d.specRow:SetSize(maxSlots * size + (maxSlots - 1) * gap, size)
    d.specRow:ClearAllPoints()
    d.specRow:SetPoint("RIGHT", entry, "RIGHT", -10, -4)

    -- Fill slots left->right with present members; the rest stay as dim empty
    -- markers (e.g. Healer + 2 DPS -> H / D / D / [] / []).
    for slot = 1, maxSlots do
        local s = d.slots[slot]
        if not s then s = MakePreviewSlot(d.specRow, size); d.slots[slot] = s end
        s.frame:ClearAllPoints()
        s.frame:SetSize(size, size)
        s.frame:SetPoint("LEFT", d.specRow, "LEFT", (slot - 1) * (size + gap), 0)
        local p = members[slot]
        if p then
            local icon = SpecIconFor(p.classFilename, p.specName)
            if icon then
                s.icon:SetTexture(icon); s.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            elseif GetTexCoordsForRoleSmallCircle and p.assignedRole and p.assignedRole ~= "NONE" then
                s.icon:SetTexture("Interface\\LFGFrame\\UI-LFG-ICON-PORTRAITROLES")
                s.icon:SetTexCoord(GetTexCoordsForRoleSmallCircle(p.assignedRole))
            else
                s.icon:SetTexture(nil)
            end
            s.icon:SetAlpha(1)
            s.bg:SetAlpha(0.85)
            for _, ed in ipairs(s.edges) do ed:SetAlpha(1) end
        else
            s.icon:SetTexture(nil)             -- empty slot -> faint marker only
            s.bg:SetAlpha(0.22)
            for _, ed in ipairs(s.edges) do ed:SetAlpha(0.22) end
        end
        s.frame:Show()
    end

    -- Leader score, smaller and lifted ABOVE the row, coloured by the dungeon-score
    -- rarity (the RIO-style tiers).
    local score = info.leaderOverallDungeonScore
    if score and score > 0 then
        local r, g, b = 1, 0.82, 0
        if C_ChallengeMode and C_ChallengeMode.GetDungeonScoreRarityColor then
            local col = C_ChallengeMode.GetDungeonScoreRarityColor(score)
            if col then r, g, b = col.r or r, col.g or g, col.b or b end
        end
        d.io:SetTextColor(r, g, b)
        d.io:ClearAllPoints()
        d.io:SetPoint("BOTTOMRIGHT", d.specRow, "TOPRIGHT", 0, 1)
        d.io:SetText(tostring(score))
        d.io:Show()
    end
end

-- Região do servidor do líder, prefixada (colorida) no nome do grupo. Vale para
-- TODA categoria (não só M+) -- a região depende do realm do líder, não da
-- atividade. Blizzard reescreve entry.Name:SetText() a cada update antes deste
-- post-hook, então o prefixo nunca acumula; mesmo assim guardamos o último texto
-- composto em EntryData para o caso raro de o update não redefinir o nome.
local function UpdateEntryRegion(entry)
    if not entry or entry:IsForbidden() then return end
    if not ModuleOn("regionTags") then return end
    if not (entry.Name and NS and NS.GetRegionTag) then return end
    local resultID = entry.resultID
    if not resultID then return end
    if not (C_LFGList and C_LFGList.GetSearchResultInfo) then return end
    local info = C_LFGList.GetSearchResultInfo(resultID)
    if not info then return end

    local leaderName = info.leaderName
    if not leaderName or issecretvalue(leaderName) or leaderName == "" then return end
    local tag = NS.GetRegionTag(leaderName)
    if not tag then return end

    local d = EntryData(entry)
    local base = entry.Name:GetText() or ""
    if d.regionComposed and base == d.regionComposed then return end   -- já é nosso (não foi redefinido)
    local newText = tag .. " " .. base
    entry.Name:SetText(newText)
    d.regionComposed = newText
end

local _previewHook = false
local function InstallEntryPreviewHook()
    if _previewHook or type(LFGListSearchEntry_Update) ~= "function" then return end
    _previewHook = true
    hooksecurefunc("LFGListSearchEntry_Update", function(entry)
        pcall(UpdateEntryPreview, entry)
        pcall(UpdateEntryRegion, entry)
    end)
end

-- Região do servidor do candidato, anexada (colorida) ao nome. O nome (1º retorno
-- de GetApplicantMemberInfo) vem como "Nome-Realm" para cross-realm; candidatos do
-- mesmo realm caem no GetRealmName() dentro de NS.GetRegion. Vale para toda
-- categoria. Blizzard reescreve member.Name a cada update, então não acumula;
-- ainda assim guardamos o texto composto em EntryData por segurança.
local function UpdateApplicantRegion(member, appID, memberIdx)
    if not member or member:IsForbidden() then return end
    if not ModuleOn("regionTags") then return end
    if not (member.Name and NS and NS.GetRegionTag) then return end
    if not (appID and memberIdx) then return end
    if not (C_LFGList and C_LFGList.GetApplicantMemberInfo) then return end

    local name = C_LFGList.GetApplicantMemberInfo(appID, memberIdx)
    if not name or issecretvalue(name) or name == "" then return end
    local tag = NS.GetRegionTag(name)
    if not tag then return end

    local d = EntryData(member)
    local base = member.Name:GetText() or ""
    if d.regionComposed and base == d.regionComposed then return end   -- já é nosso
    local newText = tag .. "  " .. base   -- região à esquerda do nome
    member.Name:SetText(newText)
    d.regionComposed = newText
end

local _applicantRegionHook = false
local function InstallApplicantRegionHook()
    if _applicantRegionHook or type(LFGListApplicationViewer_UpdateApplicantMember) ~= "function" then return end
    _applicantRegionHook = true
    hooksecurefunc("LFGListApplicationViewer_UpdateApplicantMember", function(member, appID, memberIdx)
        pcall(UpdateApplicantRegion, member, appID, memberIdx)
    end)
end

-------------------------------------------------------------------------------
--  Applicant sort: order candidates by overall M+ rating, highest first.
--  Post-hook of LFGListUtil_SortApplicants (the PGF pattern, like our
--  LFGListUtil_SortSearchResults hook) -- re-sorts the SAME table in place by
--  each applicant's overall dungeon score, for M+ listings only; other
--  categories pass through untouched. Gated by the "Sort Applicants" toggle,
--  checked at call time so it applies without a /reload.
--    GetApplicantMemberInfo's 12th return is the overall M+ rating (dungeonScore);
--    the honorLevel at #6 is the classic off-by-one to watch for here.
-------------------------------------------------------------------------------
local function ApplicantNumMembers(appID)
    if not (C_LFGList and C_LFGList.GetApplicantInfo) then return 1 end
    local _, _, _, numMembers = C_LFGList.GetApplicantInfo(appID)
    if type(numMembers) ~= "number" or issecretvalue(numMembers) or numMembers < 1 then return 1 end
    return numMembers
end

local function ApplicantOverallScore(appID)
    if not appID or issecretvalue(appID) then return -1 end
    if not (C_LFGList and C_LFGList.GetApplicantMemberInfo) then return -1 end
    local best = -1
    for i = 1, ApplicantNumMembers(appID) do
        local _name, _class, _lclass, _level, _ilvl, _honor,
              _tank, _heal, _dmg, _role, _rel, dungeonScore
              = C_LFGList.GetApplicantMemberInfo(appID, i)
        if type(dungeonScore) == "number" and not issecretvalue(dungeonScore)
            and dungeonScore > best then
            best = dungeonScore
        end
    end
    return best
end

local _applicantSortHook = false
local function InstallApplicantSortHook()
    if _applicantSortHook or type(LFGListUtil_SortApplicants) ~= "function" then return end
    _applicantSortHook = true
    hooksecurefunc("LFGListUtil_SortApplicants", function(applicants)
        if type(applicants) ~= "table" then return end
        if not ModuleOn("applicantSort") then return end

        -- M+ listings only (gate on the active entry's activity).
        local entry = C_LFGList.GetActiveEntryInfo and C_LFGList.GetActiveEntryInfo()
        local actID = entry and entry.activityIDs and entry.activityIDs[1]
        if not actID or issecretvalue(actID) then return end
        local act = C_LFGList.GetActivityInfoTable and C_LFGList.GetActivityInfoTable(actID)
        if not (act and act.isMythicPlusActivity) then return end

        -- Cache scores so the comparator never re-queries the API mid-sort.
        local score = {}
        for _, appID in ipairs(applicants) do
            score[appID] = ApplicantOverallScore(appID)
        end
        table.sort(applicants, function(a, b)
            local sa, sb = score[a] or -1, score[b] or -1
            if sa ~= sb then return sa > sb end
            return a < b   -- stable tiebreak by appID
        end)
    end)
end

local _lfgHooked = false
local function HookLFG()
    if _lfgHooked or not LFGListFrame then return end
    if not LFGFilterEnabled() then return end
    _lfgHooked = true
    ResolveRaidsCategory()
    BuildPanel()
    InstallFilterHook()
    InstallOneClickHook()
    InstallEntryPreviewHook()
    InstallApplicantRegionHook()
    InstallApplicantSortHook()

    -- Re-evaluate visibility on every relevant navigation (mirrors how PGF stays
    -- pinned). PVPUIFrame is load-on-demand, so we also catch its show frame.
    if PVEFrame then
        PVEFrame:HookScript("OnShow", UpdatePanelVisibility)
        PVEFrame:HookScript("OnHide", UpdatePanelVisibility)
    end
    if type(PVEFrame_ShowFrame) == "function" then
        hooksecurefunc("PVEFrame_ShowFrame", UpdatePanelVisibility)
    end
    if type(GroupFinderFrame_ShowGroupFrame) == "function" then
        hooksecurefunc("GroupFinderFrame_ShowGroupFrame", UpdatePanelVisibility)
    end
    if type(LFGListFrame_SetActivePanel) == "function" then
        hooksecurefunc("LFGListFrame_SetActivePanel", UpdatePanelVisibility)
    end
    if type(LFGListSearchPanel_SetCategory) == "function" then
        hooksecurefunc("LFGListSearchPanel_SetCategory", function(_, categoryID)
            SyncViewToCategory(categoryID)
        end)
    end

    UpdatePanelVisibility()
end

-------------------------------------------------------------------------------
--  Slash + boot
-------------------------------------------------------------------------------
SLASH_EUILFG1 = "/euilfg"
SLASH_EUILFG2 = "/lfgfilter"
SlashCmdList["EUILFG"] = function(msg)
    msg = (msg or ""):lower():gsub("%s+", "")
    if msg == "reset" then
        ResetFilters(); RefreshDungeonButtons(); RefreshRoleWidgets(); RefreshRaidButtons(); RefreshSearch()
        print("|cff0cd29fEUI LFG Filter|r filters reset.")
    elseif panel then
        panel:SetShown(not panel:IsShown())
    else
        print("|cff0cd29fEUI LFG Filter|r open the Premade Group Finder first.")
    end
end

local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:RegisterEvent("ADDON_LOADED")
boot:SetScript("OnEvent", function(_, event, name)
    if event == "ADDON_LOADED" and name == "Blizzard_GroupFinder" then
        HookLFG()
    elseif event == "PLAYER_LOGIN" then
        InitDB()
        if C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("Blizzard_GroupFinder") then
            HookLFG()
        end
        if C_Timer and C_Timer.After then C_Timer.After(4, CheckPGFConflict) else CheckPGFConflict() end
    end
end)
