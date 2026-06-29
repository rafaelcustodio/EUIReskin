-------------------------------------------------------------------------------
--  Regions.lua
--  Mapeamento realm -> região do servidor do líder, para colorir um rótulo na
--  busca por grupos e na lista de candidatos. As listas de realms e a regra de
--  normalização são adaptadas do addon RePGFinder (Regions.lua), com US-West e
--  US-East mesclados num único grupo "EUA" (azul), conforme pedido:
--      Oceania -> vermelho   EUA -> azul   México -> laranja   Brasil -> verde
--
--  A API é exposta no namespace privado do addon (2º retorno de `...`), então
--  LFGFilter.lua a consome via `local ADDON, NS = ...`.
-------------------------------------------------------------------------------
local _, NS = ...
NS = NS or {}

-- Aparência por grupo de região (código de cor |cAARRGGBB + rótulo curto).
local REGION = {
    oce = { tag = "OCE", color = "ffff0000" }, -- Oceania -> vermelho
    us  = { tag = "US",  color = "ff3399ff" }, -- EUA (US-West + US-East) -> azul
    mex = { tag = "MEX", color = "ffff6600" }, -- México -> laranja
    bzl = { tag = "BR",  color = "ff00cc00" }, -- Brasil -> verde
}

-- realm normalizado -> chave de região. Preenchido a partir das listas abaixo.
local REALM_REGION = {}

-- Mesma normalização do RePGFinder: minúsculas + remoção de espaços. Aplicada
-- de forma idêntica ao nome da tabela e ao realm extraído do "Nome-Realm", de
-- modo que apóstrofos (ex.: "Aman'Thul") batem dos dois lados.
local function Normalize(realm)
    if not realm or realm == "" then return nil end
    return realm:lower():gsub("%s+", "")
end

local function Register(regionKey, realms)
    for _, realm in ipairs(realms) do
        local n = Normalize(realm)
        if n then REALM_REGION[n] = regionKey end
    end
end

Register("oce", {
    "Aman'Thul", "Barthilas", "Caelestrasz", "Dath'Remar", "Dreadmaul",
    "Frostmourne", "Gundrak", "Jubei'Thos", "Khaz'goroth", "Nagrand",
    "Saurfang", "Thaurissan",
})

-- US-West (RePGFinder "la") -> EUA
Register("us", {
    "Aegwynn", "Akama", "Antonidas", "Anub'arak", "Arathor", "Azjol-Nerub",
    "Azjolnerub", "Blackrock", "Blackwater Raiders", "Bladefist", "Bloodscalp",
    "Bonechewer", "Borean Tundra", "Boulderfist", "Bronzebeard", "Cairne",
    "Cenarion Circle", "Cenarius", "Chromaggus", "Crushridge", "Daggerspine",
    "Darkspear", "Darrowmere", "Draenor", "Dragonblight", "Dragonmaw",
    "Drak'Tharon", "Drak'thul", "Draka", "Drenden", "Dunemaul", "Echo Isles",
    "Eitrigg", "Eldre'Thalas", "Farstriders", "Feathermoon", "Fenris",
    "Firetree", "Frostmane", "Frostwolf", "Garithos", "Garrosh", "Gurubashi",
    "Hakkar", "Hydraxis", "Hyjal", "Khaz Modan", "Kil'jaeden", "Kilrogg",
    "Korgath", "Korialstrasz", "Kul Tiras", "Lightbringer", "Maiev", "Malorne",
    "Misha", "Mok'Nathal", "Moon Guard", "Mug'thol", "Muradin", "Nathrezim",
    "Nazgrel", "Ner'zhul", "Nesingwary", "Nordrassil", "Perenolde", "Proudmoore",
    "Quel'dorei", "Rexxar", "Rivendare", "Runetotem", "Scarlet Crusade",
    "Sen'jin", "Shadow Council", "Shadowsong", "Shandris", "Shu'halo",
    "Silver Hand", "Silvermoon", "Sisters of Elune", "Skywall", "Smolderthorn",
    "Spirestone", "Stonemaul", "Stormscale", "Suramar", "Terenas",
    "Thorium Brotherhood", "Tichondrius", "Tortheldrin", "Uldum", "Uther",
    "Vashj", "Vek'nilash", "Windrunner", "Winterhoof", "Wyrmrest Accord",
})

-- US-East (RePGFinder "chi") -> EUA
Register("us", {
    "Aerie Peak", "Agamaggan", "Aggramar", "Alexstrasza", "Alleria",
    "Altar of Storms", "Alterac Mountains", "Andorhal", "Anetheron", "Anvilmar",
    "Archimonde", "Area 52", "Argent Dawn", "Arthas", "Arygos", "Auchindoun",
    "Azgalor", "Azshara", "Azuremyst", "Baelgun", "Balnazzar",
    "Black Dragonflight", "Blackhand", "Blackwing Lair", "Blade's Edge",
    "Bleeding Hollow", "Blood Furnace", "Bloodhoof", "Burning Blade",
    "Burning Legion", "Cho'gall", "Coilfang", "Dalaran", "Dalvengyr",
    "Dark Iron", "Dawnbringer", "Deathwing", "Demon Soul", "Dentarg",
    "Destromath", "Dethecus", "Detheroc", "Doomhammer", "Durotan", "Duskwood",
    "Earthen Ring", "Elune", "Emerald Dream", "Eonar", "Eredar", "Executus",
    "Exodar", "Fizzcrank", "Galakrond", "Garona", "Ghostlands", "Gilneas",
    "Gnomeregan", "Gorefiend", "Gorgonnash", "Greymane", "Grizzly Hills",
    "Gul'dan", "Haomarush", "Hellscream", "Icecrown", "Illidan", "Jaedenar",
    "Kael'thas", "Kalecgos", "Kargath", "Kel'Thuzad", "Khadgar", "Kirin Tor",
    "Laughing Skull", "Lethon", "Lightning's Blade", "Lightninghoof", "Llane",
    "Lothar", "Madoran", "Maelstrom", "Magtheridon", "Mal'Ganis", "Malfurion",
    "Malygos", "Mannoroth", "Medivh", "Moonrunner", "Nazjatar", "Norgannon",
    "Onyxia", "Ravencrest", "Ravenholdt", "Sargeras", "Scilla", "Sentinels",
    "Shadowmoon", "Shattered Halls", "Shattered Hand", "Skullcrusher",
    "Spinebreaker", "Staghelm", "Steamwheedle Cartel", "Stormrage",
    "Stormreaver", "Tanaris", "Terokkar", "The Forgotten Coast", "The Scryers",
    "The Underbog", "The Venture Co", "Thrall", "Thunderhorn", "Thunderlord",
    "Trollbane", "Turalyon", "Twisting Nether", "Uldaman", "Undermine", "Ursin",
    "Velen", "Warsong", "Whisperwind", "Wildhammer", "Ysera", "Ysondre",
    "Zangarmarsh", "Zul'jin", "Zuluhed",
})

Register("mex", {
    "Drakkari", "Quel'Thalas", "Ragnaros",
})

Register("bzl", {
    "Azralon", "Gallywix", "Goldrinn", "Nemesis", "Tol Barad",
})

-- Resolve a chave de região para um "Nome-Realm". Mesma lógica do RePGFinder:
-- só vale para a região "US" (Américas/Oceania); fora dela retorna nil. Se o
-- nome não trouxer realm (mesmo realm do jogador), cai no GetRealmName().
function NS.GetRegion(name)
    if not name then return nil end
    if GetCurrentRegionName and GetCurrentRegionName() ~= "US" then return nil end

    local realm = name:match("%-(.+)")
    if realm then
        realm = Normalize(realm)
    else
        realm = Normalize(GetRealmName and GetRealmName() or nil)
    end
    if not realm then return nil end

    return REALM_REGION[realm]
end

-- Rótulo colorido pronto (ex.: "|cff00cc00BR|r") ou nil se a região é desconhecida.
function NS.GetRegionTag(name)
    local key = NS.GetRegion(name)
    if not key then return nil end
    local r = REGION[key]
    return ("|c%s%s|r"):format(r.color, r.tag)
end
