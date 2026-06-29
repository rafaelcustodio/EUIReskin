-------------------------------------------------------------------------------
--  EUIReskins.lua  (formerly EUIGroupFinderSkin)
--  A dark, semi-transparent reskin of Blizzard's Group Finder (PVEFrame) --
--  Dungeon Finder, Premade Groups, Raid Finder, and the M+ panel -- colored
--  to match ElvUI, while still pulling EllesmereUI's font + pixel-perfect
--  border helper when EUI is present.
--
--  Look (ElvUI defaults):
--    panel backdrop : { 0.06, 0.06, 0.06, 0.8 }  (transparent -> picks up the
--                       scene behind it, which is why it reads slightly blue)
--    border         : { 0, 0, 0, 1 }             (black, 1px)
--    accent (hover) : { 0.09, 0.52, 0.82 }       (ElvUI "value" blue)
--
--  Technique (ElvUI-style): StripTextures() iterates a frame's texture regions
--  (and its NineSlice) and SetAlpha(0)'s them -- this is what kills the blue
--  bluemenu-main gradients, gold rings, corner art, and the top/bottom
--  filigree. We then lay our own flat backdrop + border underneath.
--
--  Safety (mirrors EUI's BlizzardSkin): per-frame state in a weak-keyed
--  EXTERNAL table (no taint), issecretvalue() guards, post-hooks only, and we
--  never Hide/Show/SetParent a Blizzard frame -- only SetAlpha + our own layers.
-------------------------------------------------------------------------------
local ADDON_NAME = ...

local issecretvalue = issecretvalue or function() return false end

-- Weak-keyed external state (prevents tainting Blizzard frames) ----------------
local FFD = setmetatable({}, { __mode = "k" })
local function GetFFD(frame)
    local d = FFD[frame]
    if not d then d = {}; FFD[frame] = d end
    return d
end

-- ---- Tunable look (dial these in-game, then /reload) ------------------------
local CONFIG = {
    BG          = { 0.06, 0.06, 0.06 }, -- ElvUI backdropfadecolor RGB
    PANEL_ALPHA = 0.80,                 -- 0 = fully transparent, 1 = opaque
    BORDER      = { 0, 0, 0, 1 },       -- ElvUI bordercolor (black 1px)
    ACCENT      = { 0.09, 0.52, 0.82 }, -- ElvUI valuecolor (hover/selected)
}
-- -----------------------------------------------------------------------------

local Theme = {}
local function ResolveTheme()
    Theme.bgR, Theme.bgG, Theme.bgB = CONFIG.BG[1], CONFIG.BG[2], CONFIG.BG[3]
    Theme.bgA = CONFIG.PANEL_ALPHA
    Theme.brdR, Theme.brdG, Theme.brdB, Theme.brdA =
        CONFIG.BORDER[1], CONFIG.BORDER[2], CONFIG.BORDER[3], CONFIG.BORDER[4]
    Theme.accR, Theme.accG, Theme.accB = CONFIG.ACCENT[1], CONFIG.ACCENT[2], CONFIG.ACCENT[3]
    Theme.fontPath = (EllesmereUI and EllesmereUI.GetFontPath
        and EllesmereUI.GetFontPath("blizzardSkin")) or STANDARD_TEXT_FONT
    Theme.fontFlag = (EllesmereUI and EllesmereUI.GetFontOutlineFlag
        and EllesmereUI.GetFontOutlineFlag("blizzardSkin")) or ""
end

-- Border via EUI's pixel-perfect helper, 4-strip fallback if EUI absent --------
local function CreateBorder(frame)
    local d = GetFFD(frame)
    if d.border then return end
    local PP = EllesmereUI and (EllesmereUI.PanelPP or EllesmereUI.PP)
    if PP and PP.CreateBorder then
        PP.CreateBorder(frame, Theme.brdR, Theme.brdG, Theme.brdB, Theme.brdA, 1, "OVERLAY", 7)
        d.border = true
        return
    end
    local c = CreateFrame("Frame", nil, frame)
    c:SetAllPoints(frame)
    c:SetFrameLevel(frame:GetFrameLevel() + 1)
    local function strip()
        local t = c:CreateTexture(nil, "OVERLAY")
        t:SetColorTexture(Theme.brdR, Theme.brdG, Theme.brdB, Theme.brdA)
        return t
    end
    local top, bot, left, right = strip(), strip(), strip(), strip()
    top:SetPoint("TOPLEFT");     top:SetPoint("TOPRIGHT");      top:SetHeight(1)
    bot:SetPoint("BOTTOMLEFT");  bot:SetPoint("BOTTOMRIGHT");   bot:SetHeight(1)
    left:SetPoint("TOPLEFT");    left:SetPoint("BOTTOMLEFT");   left:SetWidth(1)
    right:SetPoint("TOPRIGHT");  right:SetPoint("BOTTOMRIGHT"); right:SetWidth(1)
    d.border = c
end

-- Group Finder selection/state colors -----------------------------------------
local COL_SEL_CAT   = { 0.13, 0.78, 0.45 }  -- green/ElvUI-blue indicator for a selected category
local COL_SEL_GROUP = { 1.00, 0.82, 0.00 }  -- yellow border for a selected search result
local COL_APPLIED   = { 0.12, 0.52, 0.16 }  -- green fill for a group with an active application

-- A toggleable COLORED border (distinct from the black CreateBorder). Returns the
-- child frame holding the 4 edges; Show()/Hide() it to flag a state.
local function CreateAccentBorder(frame, col, thickness)
    thickness = thickness or 2
    local c = CreateFrame("Frame", nil, frame)
    c:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    c:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    c:SetFrameLevel(frame:GetFrameLevel() + 3)
    local function edge()
        local t = c:CreateTexture(nil, "OVERLAY", nil, 7)
        t:SetColorTexture(col[1], col[2], col[3], 1)
        return t
    end
    local top, bot, left, right = edge(), edge(), edge(), edge()
    top:SetPoint("TOPLEFT");     top:SetPoint("TOPRIGHT");      top:SetHeight(thickness)
    bot:SetPoint("BOTTOMLEFT");  bot:SetPoint("BOTTOMRIGHT");   bot:SetHeight(thickness)
    left:SetPoint("TOPLEFT");    left:SetPoint("BOTTOMLEFT");   left:SetWidth(thickness)
    right:SetPoint("TOPRIGHT");  right:SetPoint("BOTTOMRIGHT"); right:SetWidth(thickness)
    c.edges = { top, bot, left, right }
    function c:SetColor(r, g, b, a)
        for _, e in ipairs(self.edges) do e:SetColorTexture(r, g, b, a or 1) end
    end
    return c
end

-------------------------------------------------------------------------------
--  StripTextures: alpha-out every texture region on a frame (+ its NineSlice).
--  `keep` is a set of texture objects to leave alone (e.g. a button's icon,
--  or our own backdrop). Visual-only: no Hide(), no taint.
-------------------------------------------------------------------------------
local function StripTextures(frame, keep)
    if not frame or frame:IsForbidden() then return end
    if not frame.GetRegions then           -- a Texture/FontString was passed in
        if frame.SetAlpha and frame.IsObjectType and frame:IsObjectType("Texture") then
            frame:SetAlpha(0)
        end
        return
    end
    local regions = { frame:GetRegions() }
    for _, region in ipairs(regions) do
        if region and region.IsObjectType and region:IsObjectType("Texture")
           and not (keep and keep[region]) then
            region:SetAlpha(0)
        end
    end
    if frame.NineSlice then StripTextures(frame.NineSlice, keep) end
end

-- Frames we've skinned, re-stripped whenever Blizzard might repaint -----------
local _restrip = {}  -- frame -> keep (table) | true
local function Register(frame, keep) _restrip[frame] = keep or true end
local function Restrip()
    for frame, keep in pairs(_restrip) do
        if frame and not frame:IsForbidden() then
            local k = (type(keep) == "table") and keep or {}
            local d = FFD[frame]
            if d and d.bg then k[d.bg] = true end                -- never strip our own backdrop
            if d and d.underline then k[d.underline] = true end  -- nor a tab's selected underline
            StripTextures(frame, k)
        end
    end
end

-------------------------------------------------------------------------------
--  Primitive skinners
-------------------------------------------------------------------------------

-- Flat dark backdrop + optional border, with Blizzard art stripped.
local function SkinPanel(frame, opts)
    if not frame or frame:IsForbidden() then return end
    opts = opts or {}
    local d = GetFFD(frame)
    -- Protect our own backdrop: without this, the StripTextures below zeroes
    -- the alpha of the bg we created on a previous pass (RefreshAll re-runs
    -- this constantly), making the panel look fully transparent regardless of
    -- PANEL_ALPHA. This was the "opacity does nothing" bug.
    local keep = {}
    if d.bg then keep[d.bg] = true end
    StripTextures(frame, keep)
    Register(frame, true)
    if not d.bg and not opts.noBg then
        local bg = frame:CreateTexture(nil, "BACKGROUND", nil, -7)
        bg:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, Theme.bgA)
        bg:SetAllPoints(frame)
        d.bg = bg
    end
    if not opts.noBorder then CreateBorder(frame) end
end

local function SkinFontString(fs, accent)
    if not fs or fs:IsForbidden() then return end
    local _, size = fs:GetFont()
    if size and issecretvalue(size) then return end
    fs:SetFont(Theme.fontPath, size or 12, Theme.fontFlag)
    if accent then fs:SetTextColor(Theme.accR, Theme.accG, Theme.accB) end
end

-- The left-column category buttons (GroupFinderGroupButtonTemplate):
-- regions = bg(blue), ring(gold), icon, name. Keep icon + name, flatten rest.
local function SkinCategoryButton(btn)
    if not btn or btn:IsForbidden() then return end

    -- Always re-square + shrink the icon: Blizzard re-applies the circle mask
    -- and full-size icon on selection/update, so this must run every pass
    -- (RefreshGroupFinder calls us on show/tab/select), not just once.
    if btn.icon then
        local h = btn:GetHeight()
        local size = (h and h > 0) and (h - 14) or 36
        btn.icon:ClearAllPoints()
        btn.icon:SetPoint("LEFT", btn, "LEFT", 6, 0)
        btn.icon:SetSize(size, size)
        btn.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    end

    local d = GetFFD(btn)
    if d.skinned then return end
    d.skinned = true

    local keep = {}
    if btn.icon then keep[btn.icon] = true end  -- keep the class/role icon
    StripTextures(btn, keep)
    local hl = btn.GetHighlightTexture and btn:GetHighlightTexture()
    if hl then hl:SetAlpha(0) end

    local fill = btn:CreateTexture(nil, "BACKGROUND")
    fill:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, Theme.bgA)
    fill:SetAllPoints(btn)
    d.bg = fill
    CreateBorder(btn)

    local hover = btn:CreateTexture(nil, "HIGHLIGHT")
    hover:SetColorTexture(Theme.accR, Theme.accG, Theme.accB, 0.20)
    hover:SetAllPoints(btn)

    if btn.name then SkinFontString(btn.name) end
    Register(btn, keep)
end

-- Premade-Group category buttons (LFGListCategoryTemplate): unlike the generic
-- SkinCategoryButton above, here we KEEP the scene art (.Icon) and just square it
-- off ElvUI-style -- drop the rounded bevel (.Cover), add a flat 1px border, and
-- show a green/ElvUI-blue accent border when the category is selected.
local function SkinLFGCategory(btn)
    if not btn or btn:IsForbidden() then return end
    local d = GetFFD(btn)

    -- Run every pass (Blizzard re-applies these on category update):
    if btn.Cover then btn.Cover:SetAlpha(0) end                 -- rounded bevel chrome -> gone (square look)
    if btn.HighlightTexture then btn.HighlightTexture:SetAlpha(0) end
    if btn.Icon then                                             -- keep the scene art, square + inset it
        btn.Icon:ClearAllPoints()
        btn.Icon:SetPoint("TOPLEFT", btn, "TOPLEFT", 1, -1)
        btn.Icon:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -1, 1)
        btn.Icon:SetVertexColor(0.72, 0.72, 0.72)               -- darken slightly for the flat ElvUI tone
    end
    -- Keep SelectedTexture as the selection *signal* (Blizzard toggles its shown
    -- state) but hide its glow; we render our own accent border instead.
    if btn.SelectedTexture then btn.SelectedTexture:SetAlpha(0) end

    if not d.lfgcat then
        d.lfgcat = true
        CreateBorder(btn)
        local hov = btn:CreateTexture(nil, "HIGHLIGHT")
        hov:SetColorTexture(Theme.accR, Theme.accG, Theme.accB, 0.18)
        hov:SetPoint("TOPLEFT", 1, -1); hov:SetPoint("BOTTOMRIGHT", -1, 1)
        d.selBorder = CreateAccentBorder(btn, COL_SEL_CAT, 1)
        d.selBorder:Hide()
        if btn.Label then SkinFontString(btn.Label) end
    end

    local selected = btn.SelectedTexture and btn.SelectedTexture:IsShown()
    if d.selBorder then d.selBorder:SetShown(selected and true or false) end
end

-- EllesmereUI's live accent colour (verified against EllesmereUI.lua:
-- EllesmereUI.GetAccentColor() returns r,g,b; ELLESMERE_GREEN holds the same and
-- is refreshed at login). Only used when the user opts in AND EUI is present.
local function GetEUIAccent()
    if not EllesmereUI then return nil end
    if EllesmereUI.GetAccentColor then
        local r, g, b = EllesmereUI.GetAccentColor()
        if r and g and b then return { r, g, b } end
    end
    local c = EllesmereUI.ELLESMERE_GREEN
    if type(c) == "table" and c.r and c.g and c.b then return { c.r, c.g, c.b } end
    return nil
end
-- Selected-tab outline colour: COL_SEL_CAT by default; EUI accent if opted in.
local function TabAccentColor()
    if EUIReskinsDB and EUIReskinsDB.modules and EUIReskinsDB.modules.tabAccentEUI then
        local c = GetEUIAccent(); if c then return c end
    end
    return COL_SEL_CAT
end

local _skinnedTabs = setmetatable({}, { __mode = "k" })
-- Robust "is this the active tab?" across the tab systems we skin: PanelTemplates
-- (PVEFrame/EJ/Mail/Collections), TabSystemTemplate (PlayerSpells), or a plain
-- isSelected flag.
local function TabIsSelected(tab)
    if tab.isSelected ~= nil then return tab.isSelected and true or false end
    local parent = tab:GetParent()
    if parent then
        if parent.selectedTabID ~= nil and tab.tabID ~= nil then return parent.selectedTabID == tab.tabID end
        if PanelTemplates_GetSelectedTab and tab.GetID then
            local s = PanelTemplates_GetSelectedTab(parent)
            if s ~= nil then return s == tab:GetID() end
        end
    end
    return false
end
local function UpdateTabSelection(tab)
    if not tab or tab:IsForbidden() then return end
    local d = GetFFD(tab)
    local ul = d.underline
    if not ul then return end
    -- "Tab Outline" feature toggle: when off, never show the underline.
    if EUIReskinsDB and EUIReskinsDB.modules and EUIReskinsDB.modules.tabOutline == false then
        ul:Hide(); return
    end
    local c = TabAccentColor()
    ul:SetColorTexture(c[1], c[2], c[3], 1)   -- live: re-resolve colour every pass
    ul:SetShown(TabIsSelected(tab))
end
-- Re-resolve colour + visibility on every skinned tab (accent change / toggle).
local function RecolorAllTabs()
    for tab in pairs(_skinnedTabs) do UpdateTabSelection(tab) end
end
local _tabSelHooked = false
local function HookTabSelection()
    if _tabSelHooked then return end
    _tabSelHooked = true
    if PanelTemplates_SetTab then
        hooksecurefunc("PanelTemplates_SetTab", function()
            for tab in pairs(_skinnedTabs) do UpdateTabSelection(tab) end
        end)
    end
    -- Live-follow EllesmereUI's accent when the user changes it in EUI.
    if EllesmereUI and EllesmereUI.RefreshAccent then
        hooksecurefunc(EllesmereUI, "RefreshAccent", RecolorAllTabs)
    end
end

-- PVEFrame top tabs (PanelTabButtonTemplate): strip Left/Middle/Right, keep Text.
-- Tabs sit flush at Blizzard's anchor (no downward nudge) so they meet the frame
-- cleanly. Selected tab gets a faint accent outline.
local function SkinTab(tab)
    if not tab or tab:IsForbidden() then return end
    local d = GetFFD(tab)
    if not d.bg then
        StripTextures(tab)
        -- Flat dark block + an accent UNDERLINE on the selected tab (no box
        -- border). This sidesteps tab overlap entirely -- nothing to clip.
        local fill = tab:CreateTexture(nil, "BACKGROUND")
        fill:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, Theme.bgA)
        fill:SetAllPoints(tab)
        d.bg = fill
        Register(tab, true)
        -- Tab underline temporarily disabled (commented out per request).
        -- local ul = tab:CreateTexture(nil, "OVERLAY", nil, 7)
        -- ul:SetPoint("BOTTOMLEFT", tab, "BOTTOMLEFT", 4, 3)
        -- ul:SetPoint("BOTTOMRIGHT", tab, "BOTTOMRIGHT", -4, 3)
        -- ul:SetHeight(2)
        -- ul:Hide()
        -- d.underline = ul
        _skinnedTabs[tab] = true
        HookTabSelection()
        -- Update ALL skinned tabs after a click (TabSystem tabs don't fire
        -- PanelTemplates_SetTab, so refresh selection state here too).
        tab:HookScript("OnClick", function()
            local function after()
                Restrip()
                for t in pairs(_skinnedTabs) do UpdateTabSelection(t) end
            end
            if C_Timer then C_Timer.After(0, after) else after() end
        end)
    end
    if tab.Text then SkinFontString(tab.Text) end
    UpdateTabSelection(tab)
end

-- Generic action button (UIPanelButton / MagicButton / dropdown) -> flat block.
-- keepKeys: optional list of parentKey strings to preserve (e.g. {"Icon"}).
local function SkinButton(btn, keepKeys)
    if not btn or btn:IsForbidden() then return end
    local d = GetFFD(btn)
    if d.skinned then return end
    d.skinned = true

    local keep = {}
    if keepKeys then
        for _, k in ipairs(keepKeys) do
            local r = btn[k]; if r then keep[r] = true end
        end
    end
    StripTextures(btn, keep)
    -- Special textures aren't returned by GetRegions(); fade them explicitly.
    for _, getter in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetDisabledTexture", "GetHighlightTexture" }) do
        local fn = btn[getter]
        local t = fn and fn(btn)
        if t and not keep[t] then t:SetAlpha(0) end
    end
    for _, k in ipairs({ "Left", "Middle", "Right", "LeftSeparator", "RightSeparator" }) do
        local r = btn[k]; if r and not keep[r] and r.SetAlpha then r:SetAlpha(0) end
    end

    local fill = btn:CreateTexture(nil, "BACKGROUND")
    fill:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, Theme.bgA)
    fill:SetAllPoints(btn)
    d.bg = fill
    CreateBorder(btn)

    local hover = btn:CreateTexture(nil, "HIGHLIGHT")
    hover:SetColorTexture(Theme.accR, Theme.accG, Theme.accB, 0.20)
    hover:SetAllPoints(btn)

    local fs = btn.GetFontString and btn:GetFontString()
    if fs then SkinFontString(fs) end
    Register(btn, keep)
end

-- Search / input boxes -> flat block, keep the magnifier + clear button.
-- stripAll=true also alphas anonymous texture regions (e.g. the guild ChatEditBox
-- whose border is unnamed Left/Right + a "Mid" texture, not parentKey'd).
local function SkinEditBox(eb, stripAll)
    if not eb or eb:IsForbidden() then return end
    local d = GetFFD(eb)
    if d.bg or d.input then return end   -- already skinned (here or by SkinInput)
    d.input = true
    for _, k in ipairs({ "Left", "Right", "Middle", "Mid" }) do
        local r = eb[k]; if r and r.SetAlpha then r:SetAlpha(0) end
    end
    if stripAll and eb.GetRegions then
        for _, r in ipairs({ eb:GetRegions() }) do
            if r and r.GetObjectType and r:GetObjectType() == "Texture" and r.SetAlpha then r:SetAlpha(0) end
        end
    end
    local fill = eb:CreateTexture(nil, "BACKGROUND")
    fill:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, Theme.bgA)
    fill:SetAllPoints(eb)
    d.bg = fill
    CreateBorder(eb)
end

-- MinimalScrollBar (and legacy) -> strip track/arrows, flat accent thumb.
local function SkinScrollBar(sb)
    if not sb or sb:IsForbidden() then return end
    local d = GetFFD(sb)
    if d.skinned then return end
    d.skinned = true
    for _, k in ipairs({ "Back", "Forward" }) do
        local b = sb[k]
        if b then
            StripTextures(b)
            if b.Texture then b.Texture:SetAlpha(0) end
        end
    end
    local track = sb.Track
    if track then StripTextures(track) end
    local thumb = (track and track.Thumb) or (sb.GetThumb and sb:GetThumb())
    if thumb and not GetFFD(thumb).bg then
        StripTextures(thumb)
        local t = thumb:CreateTexture(nil, "ARTWORK")
        t:SetColorTexture(Theme.accR, Theme.accG, Theme.accB, 0.55)
        t:SetAllPoints(thumb)
        GetFFD(thumb).bg = t
    end
end

-- Strip an InsetFrameTemplate child (its Bg + rounded NineSlice box) so the
-- panel blends into the main backdrop instead of showing a nested box.
local function StripChildInset(inset)
    if not inset or inset:IsForbidden() then return end
    StripTextures(inset)
    if inset.Bg then inset.Bg:SetAlpha(0) end
    Register(inset, true)
end

-- Robustly kill a NineSlice border (corners, edges, filigree). Blizzard re-runs
-- NineSliceUtil layout on update which re-shows the pieces, so we alpha each named
-- piece AND the NineSlice frame itself.
local NINESLICE_PIECES = {
    "TopLeftCorner", "TopRightCorner", "BottomLeftCorner", "BottomRightCorner",
    "TopEdge", "BottomEdge", "LeftEdge", "RightEdge", "Center",
    "TopLeftCornerActive", "TopRightCornerActive", "BottomLeftCornerActive", "BottomRightCornerActive",
}
local function HideNineSlice(ns)
    if not ns then return end
    StripTextures(ns)
    for _, k in ipairs(NINESLICE_PIECES) do
        local p = ns[k]
        if p then
            if p.SetAlpha then p:SetAlpha(0) end
            if p.SetTexture then pcall(p.SetTexture, p, nil) end
            if p.Hide then p:Hide() end
        end
    end
    if ns.SetAlpha then ns:SetAlpha(0) end
    if ns.Hide then ns:Hide() end
    Register(ns, true)
end

-- Definitively remove a decorative overlay/filigree frame (and any nested
-- corner/bar pieces): strip its textures, alpha it, hide it.
local function HideOverlay(o)
    if not o then return end
    StripTextures(o)
    for _, child in ipairs({ o.GetChildren and o:GetChildren() }) do
        if child and child.SetAlpha then StripTextures(child); child:SetAlpha(0) end
    end
    if o.SetAlpha then o:SetAlpha(0) end
    if o.Hide then o:Hide() end
    Register(o, true)
end

-- Alpha-out decorative scene/background art (the "dungeon background" etc.)
-- wherever it lives under a frame, addressed by its parentKey field. Recursive
-- but shallow. Textures are static, so SetAlpha(0) persists.
local BG_ART_KEYS = {
    "CustomBG", "InfoBackground", "BackgroundTexture", "DungeonBackground",
    "Background", "background", "Bg", "bg", "YesMountsTex", "NoMountsTex",
    "WaterMark", "Watermark", "BackgroundOverlay", "Backplate", "CategoriesBG",
    "BackgroundTile",
    -- custom 9-slice border pieces (e.g. MountJournal.MountCount)
    "BorderTopLeft", "BorderTopMiddle", "BorderTopRight",
    "BorderLeftMiddle", "BorderRightMiddle",
    "BorderBottomLeft", "BorderBottomMiddle", "BorderBottomRight",
}
local function StripBgArt(frame, depth)
    depth = depth or 0
    if not frame or depth > 6 or frame:IsForbidden() then return end
    for _, key in ipairs(BG_ART_KEYS) do
        local t = frame[key]
        if t and t.IsObjectType and t:IsObjectType("Texture") then t:SetAlpha(0) end
    end
    for _, child in ipairs({ frame:GetChildren() }) do
        StripBgArt(child, depth + 1)
    end
end

-------------------------------------------------------------------------------
--  Frame-specific skins
-------------------------------------------------------------------------------

-- The shell: PVEFrame (strips blueBg, corners, gold lines, filigree, portrait),
-- the shadow overlay, the left inset (flattened into the backdrop), and tabs.
local SkinCommonChrome, SkinInput, StripArtIn   -- forward declarations; defined with the extra-frame helpers below
local function Skin_PVEFrame()
    if not PVEFrame then return end
    SkinPanel(PVEFrame)
    SkinCommonChrome(PVEFrame, "PVEFrame")
    -- Remove the portrait (the eye icon, top-left). It lives in a child
    -- container, so the frame-level StripTextures doesn't reach it.
    local pc = PVEFrame.PortraitContainer
    if pc then StripTextures(pc); Register(pc, true) end
    if PVEFrame.portrait and PVEFrame.portrait.SetAlpha then PVEFrame.portrait:SetAlpha(0) end
    if PVEFramePortrait and PVEFramePortrait.SetAlpha then PVEFramePortrait:SetAlpha(0) end
    if PVEFrame.shadows then StripTextures(PVEFrame.shadows); Register(PVEFrame.shadows, true) end
    -- Left column inset: strip its art and let PVEFrame's backdrop show through
    -- (no separate bg/border -> unified ElvUI-style column).
    local leftInset = PVEFrame.Inset or _G["PVEFrameLeftInset"]
    if leftInset then SkinPanel(leftInset, { noBg = true, noBorder = true }) end
    for i = 1, 3 do
        local tab = _G["PVEFrameTab" .. i]
        if tab then SkinTab(tab) end
    end
end

-- Dungeon Finder + the three left category buttons.
local function Skin_GroupFinder()
    for i = 1, 4 do
        local gb = _G["GroupFinderFrameGroupButton" .. i]
        if gb then SkinCategoryButton(gb) end
    end
    if LFDParentFrame then SkinPanel(LFDParentFrame) end
    if LFDQueueFrameRandomScrollFrame then SkinPanel(LFDQueueFrameRandomScrollFrame, { noBg = true, noBorder = true }) end
    if LFDQueueFrameFindGroupButton then SkinButton(LFDQueueFrameFindGroupButton) end
    local lfdSB = _G["LFDQueueFrameRandomScrollFrameScrollBar"] or (LFDQueueFrameRandomScrollFrame and LFDQueueFrameRandomScrollFrame.ScrollBar)
    if lfdSB then SkinScrollBar(lfdSB) end
    -- Remove the dungeon "backsplash" scene behind the reward info.
    for _, name in ipairs({ "LFDQueueFrameBackground", "LFDQueueFrameRandomBackground",
                            "LFDQueueFrameSpecificBackground", "RaidFinderQueueFrameBackground",
                            "ScenarioQueueFrameBackground", "LFDParentFrameInset" }) do
        local t = _G[name]; if t and t.SetAlpha then t:SetAlpha(0) end
    end
    for _, fname in ipairs({ "LFDQueueFrameRandom", "RaidFinderQueueFrame", "ScenarioQueueFrame" }) do
        local f = _G[fname]; if f and f.Background and f.Background.SetAlpha then f.Background:SetAlpha(0) end
    end
    -- Sweep the LFD/RaidFinder info panels for any remaining coal/scene art.
    for _, fname in ipairs({ "LFDParentFrame", "LFDQueueFrame", "RaidFinderQueueFrame", "ScenarioQueueFrame" }) do
        local f = _G[fname]; if f then StripBgArt(f); StripArtIn(f) end
    end
    if LFDQueueFrameTypeDropdown then SkinInput(LFDQueueFrameTypeDropdown, true) end
end

-- Replace an applicant member's role icon(s) with their spec icon.
local function ApplicantSpecIcon(member)
    if not member then return end
    -- "Spec Queue Icon" feature toggle: when off, leave Blizzard's role icons.
    if EUIReskinsDB and EUIReskinsDB.modules and EUIReskinsDB.modules.specQueueIcon == false then return end
    local applicant = member.GetParent and member:GetParent()
    local appID = applicant and applicant.applicantID
    local idx = member.memberIdx
    if not (appID and idx and C_LFGList and C_LFGList.GetApplicantMemberInfo) then return end
    local _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, specID = C_LFGList.GetApplicantMemberInfo(appID, idx)
    if not specID or specID == 0 or not GetSpecializationInfoByID then return end
    local _, _, _, icon = GetSpecializationInfoByID(specID)
    if not icon then return end
    for _, rk in ipairs({ "RoleIcon1", "RoleIcon2", "RoleIcon3" }) do
        local ri = member[rk]
        if ri and ri.IsShown and ri:IsShown() then
            local nt = ri.GetNormalTexture and ri:GetNormalTexture()
            if nt and nt.SetTexture then nt:SetTexture(icon); nt:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
            local ht = ri.GetHighlightTexture and ri:GetHighlightTexture()
            if ht and ht.SetTexture then ht:SetTexture(icon); ht:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
        end
    end
end

-- Premade Groups (LFGList). Search rows are dynamic -> post-hook the updater.
local function Skin_LFGList()
    if not LFGListFrame then return end
    local SP = LFGListFrame.SearchPanel
    if SP then
        SkinPanel(SP, { noBg = true, noBorder = true })
        if SP.ResultsInset then StripChildInset(SP.ResultsInset) end
        if SP.SearchBox      then SkinEditBox(SP.SearchBox) end
        if SP.FilterButton   then SkinButton(SP.FilterButton) end
        if SP.RefreshButton  then SkinButton(SP.RefreshButton, { "Icon" }) end
        if SP.BackButton     then SkinButton(SP.BackButton) end
        if SP.BackToGroupButton then SkinButton(SP.BackToGroupButton) end
        if SP.SignUpButton   then SkinButton(SP.SignUpButton) end
        if SP.ScrollBar      then SkinScrollBar(SP.ScrollBar) end
    end

    local CS = LFGListFrame.CategorySelection
    if CS then
        SkinPanel(CS, { noBg = true, noBorder = true })
        if CS.Inset then StripChildInset(CS.Inset) end   -- the box the arrow pointed at
        if CS.CategoryButtons then
            for _, b in ipairs(CS.CategoryButtons) do SkinLFGCategory(b) end
        end
        if CS.FindGroupButton  then SkinButton(CS.FindGroupButton) end
        if CS.StartGroupButton then SkinButton(CS.StartGroupButton) end
        -- Re-skin + refresh the selection accent border whenever Blizzard rebuilds
        -- the category list (which is also where it sets the selected state).
        if LFGListCategorySelection_UpdateCategoryButtons and not GetFFD(CS).catHook then
            GetFFD(CS).catHook = true
            hooksecurefunc("LFGListCategorySelection_UpdateCategoryButtons", function(cs)
                if not (cs and cs.CategoryButtons) then return end
                for _, b in ipairs(cs.CategoryButtons) do SkinLFGCategory(b) end
            end)
        end
    end

    local EC = LFGListFrame.EntryCreation
    if EC then
        SkinPanel(EC, { noBg = true, noBorder = true })
        if EC.Inset then StripChildInset(EC.Inset) end
        if EC.CancelButton then SkinButton(EC.CancelButton) end
        if EC.ListGroupButton then SkinButton(EC.ListGroupButton) end
        -- Activity / group / playstyle dropdowns -> classic flat rectangle + v caret.
        for _, dk in ipairs({ "GroupDropdown", "ActivityDropdown", "PlayStyleDropdown" }) do
            if EC[dk] then SkinInput(EC[dk], true) end
        end
        if EC.Name then SkinEditBox(EC.Name) end
    end

    local AV = LFGListFrame.ApplicationViewer
    if AV then
        SkinPanel(AV, { noBg = true, noBorder = true })
        if AV.Inset then StripChildInset(AV.Inset) end
        if AV.RefreshButton then SkinButton(AV.RefreshButton, { "Icon" }) end
        if AV.EditButton then SkinButton(AV.EditButton) end
        if AV.BrowseGroupsButton then SkinButton(AV.BrowseGroupsButton) end
        if AV.RemoveEntryButton then SkinButton(AV.RemoveEntryButton) end
        -- Applicant role icon -> the applicant's spec icon.
        if LFGListApplicationViewer_UpdateRoleIcons and not GetFFD(AV).specHook then
            GetFFD(AV).specHook = true
            hooksecurefunc("LFGListApplicationViewer_UpdateRoleIcons", function(member)
                pcall(ApplicantSpecIcon, member)
            end)
        end
    end

    -- Remove the dungeon/scene background art (groupfinder-background atlases).
    StripBgArt(LFGListFrame)

    if LFGListSearchEntry_Update and not GetFFD(LFGListFrame).rowHook then
        GetFFD(LFGListFrame).rowHook = true
        hooksecurefunc("LFGListSearchEntry_Update", function(entry)
            if not entry or entry:IsForbidden() then return end
            local d = GetFFD(entry)
            if not d.bg then
                -- Our own flat backdrop. We DON'T blanket-strip here, because the
                -- entry carries Blizzard's state textures we want to read; instead
                -- we alpha those out individually below and re-express the state.
                local bg = entry:CreateTexture(nil, "BACKGROUND")
                bg:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, 0.5)
                bg:SetPoint("TOPLEFT", 1, -1)
                bg:SetPoint("BOTTOMRIGHT", -1, 1)
                d.bg = bg
                -- Soft green gradient overlay for groups with an active application.
                local ap = entry:CreateTexture(nil, "BACKGROUND", nil, 1)
                ap:SetColorTexture(1, 1, 1, 1)
                ap:SetPoint("TOPLEFT", 1, -1)
                ap:SetPoint("BOTTOMRIGHT", -1, 1)
                if ap.SetGradient and CreateColor then
                    ap:SetGradient("HORIZONTAL",
                        CreateColor(COL_APPLIED[1], COL_APPLIED[2], COL_APPLIED[3], 0.38),
                        CreateColor(COL_APPLIED[1], COL_APPLIED[2], COL_APPLIED[3], 0.05))
                else
                    ap:SetColorTexture(COL_APPLIED[1], COL_APPLIED[2], COL_APPLIED[3], 0.22)
                end
                ap:Hide()
                d.appliedTex = ap
                d.selBorder = CreateAccentBorder(entry, COL_SEL_GROUP, 1)  -- yellow (selected)
                d.selBorder:Hide()
            end
            -- Hide Blizzard's own bars; we re-express their meaning with our theme.
            if entry.ResultBG then entry.ResultBG:SetAlpha(0) end
            if entry.BackgroundTexture then entry.BackgroundTexture:SetAlpha(0) end
            if entry.Highlight then entry.Highlight:SetAlpha(0) end

            -- entry.isApplication / isSelected / isNowFilteredOut are set by the
            -- function we're post-hooking, so we can read them directly.
            d.bg:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, 0.5)   -- reset each pass
            if entry.isApplication then
                d.appliedTex:Show(); d.selBorder:Hide()                  -- active application -> soft green
            elseif entry.isSelected then
                d.appliedTex:Hide(); d.selBorder:Show()                  -- selected -> yellow border
            elseif entry.isNowFilteredOut then
                d.appliedTex:Hide(); d.selBorder:Hide()
                d.bg:SetColorTexture(0.30, 0.08, 0.08, 0.35)             -- filtered out -> muted red
            else
                d.appliedTex:Hide(); d.selBorder:Hide()
            end

            if entry.Name then SkinFontString(entry.Name) end
            if entry.ActivityName then SkinFontString(entry.ActivityName) end
        end)
    end
end

-- Raid Finder role buttons (RaidFinderQueueFrameRoleButton<Role>): verified
-- against Blizzard's RaidFinder.xml / LFGFrame.xml. The role icon is the
-- button's NormalTexture; the grey band behind it is the 80x80 .background
-- texture. We hide that (and the hidden shortageBorder) and keep the icon +
-- the small enable checkButton.
local RF_ROLE_BUTTONS = {
    "RaidFinderQueueFrameRoleButtonTank",
    "RaidFinderQueueFrameRoleButtonHealer",
    "RaidFinderQueueFrameRoleButtonDPS",
    "RaidFinderQueueFrameRoleButtonLeader",
}
local function Skin_RaidFinder()
     if LFDParentFrame then SkinPanel(LFDParentFrame) end
    if RaidFinderQueueFrame then SkinPanel(RaidFinderQueueFrame, { noBorder = true }) end
    -- Backing art (verified globals): the role-row gradient panel + questpaper bg.
    
    -- Per-role grey disc behind each icon -> gone; keep the role icon itself.
    for _, name in ipairs(RF_ROLE_BUTTONS) do
        local btn = _G[name]
        if btn then
            if btn.background     and btn.background.SetAlpha     then btn.background:SetAlpha(0) end
            if btn.shortageBorder and btn.shortageBorder.SetAlpha then btn.shortageBorder:SetAlpha(0) end
        end
    end
    -- Match Dungeon Finder exactly: same WowStyle1 dropdown, same MagicButton,
    -- same transparent reward scroll frame.
    if RaidFinderQueueFrameSelectionDropdown then SkinInput(RaidFinderQueueFrameSelectionDropdown, true) end
    if RaidFinderFrameFindRaidButton then SkinButton(RaidFinderFrameFindRaidButton) end
    if RaidFinderQueueFrameScrollFrame then SkinPanel(RaidFinderQueueFrameScrollFrame, { noBg = true, noBorder = true }) end
     for _, name in ipairs({ "RaidFinderQueueFrameBackground", "RaidFinderFrameRoleBackground", "RaidFinderFrameBottomInset", "RaidFinderFrameRoleInset" }) do
        local t = _G[name]; if t and t.SetAlpha then t:Hide() end
    end
end

local function Skin_Challenges()
    if ChallengesFrame then SkinPanel(ChallengesFrame, { noBorder = true }) end
end

-- Full pass + re-strip for the Group Finder.
local function RefreshGroupFinder()
    Skin_PVEFrame()
    Skin_GroupFinder()
    Skin_LFGList()
    Skin_RaidFinder()
    Skin_Challenges()
    Restrip()
end

local InstallHooks   -- forward declaration; defined below, used by MODULES

-------------------------------------------------------------------------------
--  Shared helpers for the additional frames
-------------------------------------------------------------------------------

-- Remove a PortraitFrameTemplate's portrait (the corner icon).
local function RemovePortrait(frame)
    local pc = frame.PortraitContainer
    if pc then
        StripTextures(pc); Register(pc, true)
        if pc.portrait and pc.portrait.SetAlpha then pc.portrait:SetAlpha(0) end
    end
    if frame.portrait and frame.portrait.SetAlpha then frame.portrait:SetAlpha(0) end
end

-- Recursively flatten any MinimalScrollBar found under a frame (safe to flatten).
local function SkinScrollBarsIn(frame, depth)
    depth = depth or 0
    if not frame or depth > 7 or frame:IsForbidden() then return end
    for _, child in ipairs({ frame:GetChildren() }) do
        if child.Track and (child.Back or child.Forward) then SkinScrollBar(child) end
        SkinScrollBarsIn(child, depth + 1)
    end
end

-- Flatten the tab buttons of a TabSystemTemplate.
local function FlattenTabSystem(ts)
    if not ts then return end
    for _, child in ipairs({ ts:GetChildren() }) do
        if child.GetObjectType and child:GetObjectType() == "Button" then SkinTab(child) end
    end
end

-- Strip the art frames addressed by key on a frame (visual-only).
local function StripKeyedFrames(frame, keys)
    for _, k in ipairs(keys) do
        local f = frame and frame[k]
        if f and f.GetObjectType then StripTextures(f); Register(f, true) end
    end
end

-- Install a one-time re-skin hook on a frame's Show.
local function HookShow(frame, fn)
    local d = GetFFD(frame)
    if d.showHook then return end
    d.showHook = true
    hooksecurefunc(frame, "Show", fn)
end

-- True if a texture's art looks like decorative chrome (not an icon).
local ART_KEYWORDS = {
    "background", "corner", "parchment", "header", "watermark", "shadow",
    "divider", "nineslice", "wood", "metal", "modelbackground",
    "-bg", "bg-", "border", "frametexture", "sheen", "plaque", "tile",
    "marble", "stone",
}
local function texIsIcon(hay)
    return hay and (hay:find("interface\\icons", 1, true) or hay:find("interface/icons", 1, true))
end
local function texHay(tex)
    local atlas = tex.GetAtlas and tex:GetAtlas()
    if atlas then return atlas:lower() end
    local file = tex.GetTexture and tex:GetTexture()
    if type(file) == "string" then return file:lower() end
    return nil
end

-- Recursively alpha-out decorative art textures under a frame, keeping icons,
-- models, and our own backdrops. Safe to call repeatedly.
StripArtIn = function(frame, depth)
    depth = depth or 0
    if not frame or depth > 9 or not frame.GetRegions or frame:IsForbidden() then return end
    local mybg = FFD[frame] and FFD[frame].bg
    for _, r in ipairs({ frame:GetRegions() }) do
        if r ~= mybg and r.IsObjectType and r:IsObjectType("Texture") and (r:GetAlpha() or 0) > 0 then
            local hay = texHay(r)
            if hay and not texIsIcon(hay) then
                for _, kw in ipairs(ART_KEYWORDS) do
                    if hay:find(kw, 1, true) then r:SetAlpha(0); break end
                end
            end
        end
    end
    for _, child in ipairs({ frame:GetChildren() }) do StripArtIn(child, depth + 1) end
end

-- Recursively flatten "Blizzard-style" buttons into simple dark blocks. Only
-- true 3-slice buttons (Left+Middle+Right art) -- never icon buttons, whose
-- icon would otherwise be stripped (broke the appearance slot filters).
local function isStyledButton(btn)
    return (btn.Left and btn.Middle and btn.Right) and true or false
end
local function FlattenButtonsIn(frame, depth)
    depth = depth or 0
    if not frame or depth > 9 or not frame.GetChildren or frame:IsForbidden() then return end
    for _, child in ipairs({ frame:GetChildren() }) do
        if child.GetObjectType and child:GetObjectType() == "Button"
           and not GetFFD(child).skinned and isStyledButton(child) then
            SkinButton(child)
        end
        FlattenButtonsIn(child, depth + 1)
    end
end

-- Re-strip registered tabs after Blizzard repaints them on selection change.
local _tabRepaintHooked = false
local function HookTabRepaint()
    if _tabRepaintHooked then return end
    _tabRepaintHooked = true
    local function deferRestrip() if C_Timer then C_Timer.After(0, Restrip) else Restrip() end end
    if PanelTemplates_SetTab then hooksecurefunc("PanelTemplates_SetTab", deferRestrip) end
    if PanelTemplates_UpdateTabs then hooksecurefunc("PanelTemplates_UpdateTabs", deferRestrip) end
end

-- Spellbook items (SpellBookItemMixin). The "parchment" is item.Backplate; the
-- icon-hover glow is item.Button.IconHighlight; the gilded frame is
-- item.Button.Border. Blizzard's OnIconEnter/OnIconLeave re-set the backplate
-- and highlight alpha from four per-item knobs every time you mouse over -- so a
-- one-shot SetAlpha(0) loses. We zero the knobs (Blizzard's own code then keeps
-- them hidden) AND alpha-out the current textures + the static border/sheen.
local function NeuterSpellItem(item)
    if not item or item:IsForbidden() then return end
    -- Verified against Blizzard_SpellBookItem.lua: these are read in OnIconEnter,
    -- OnIconLeave, OnLoad, OnIconMouseDown/Up to drive Backplate/IconHighlight.
    item.defaultBackplateAlpha  = 0
    item.hoverBackplateAlpha     = 0
    item.iconHighlightHoverAlpha = 0
    item.iconHighlightPressAlpha = 0
    if item.Backplate and item.Backplate.SetAlpha then item.Backplate:SetAlpha(0) end
    local b = item.Button
    if b then
        if b.Border       and b.Border.SetAlpha     then b.Border:SetAlpha(0) end       -- gilded frame
        if b.BorderSheen   and b.BorderSheen.SetAlpha then b.BorderSheen:SetAlpha(0) end -- gold sheen
        if b.IconHighlight then
            if b.IconHighlight.SetAlpha then b.IconHighlight:SetAlpha(0) end
            if b.IconHighlight.Hide     then b.IconHighlight:Hide() end
        end
    end
    if item.Name and item.Name.SetTextColor then item.Name:SetTextColor(1, 1, 1) end
end

-- Recursive sweep: neuter every spell item already built under a frame
-- (an item is the frame that owns both .Backplate and .Button).
local function FixSpellItems(frame, depth)
    depth = depth or 0
    if not frame or depth > 10 or not frame.GetChildren or frame:IsForbidden() then return end
    if frame.Backplate and frame.Button then NeuterSpellItem(frame) end
    for _, child in ipairs({ frame:GetChildren() }) do FixSpellItems(child, depth + 1) end
end

local _mountRowHook = false
local _spellItemHook = false

-- Flatten file-textured page-nav buttons (which the atlas/file detector misses)
-- into simple blocks with < / > glyphs. Recursive: finds PrevPageButton/NextPageButton.
local function FlattenPageButton(btn, ch, size)
    if not btn or btn:IsForbidden() then return end
    local d = GetFFD(btn)
    if d.block then return end
    d.block = true
    for _, g in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetDisabledTexture", "GetHighlightTexture" }) do
        local fn = btn[g]; local t = fn and fn(btn)
        if t and t.SetAlpha then t:SetAlpha(0) end
    end
    local bg = btn:CreateTexture(nil, "BACKGROUND")
    bg:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, Theme.bgA)
    bg:SetAllPoints(btn); d.bg = bg
    CreateBorder(btn)
    local fs = btn:CreateFontString(nil, "OVERLAY")
    fs:SetFont(Theme.fontPath, size or 16, "OUTLINE"); fs:SetPoint("CENTER"); fs:SetText(ch); fs:SetTextColor(1, 1, 1)
end
local function FlattenPaging(frame, depth)
    depth = depth or 0
    if not frame or depth > 9 or not frame.GetChildren or frame:IsForbidden() then return end
    if frame.PrevPageButton then FlattenPageButton(frame.PrevPageButton, "<") end
    if frame.NextPageButton then FlattenPageButton(frame.NextPageButton, ">") end
    for _, child in ipairs({ frame:GetChildren() }) do FlattenPaging(child, depth + 1) end
end

-- Close button -> bare white X, no border or fill.
local function SkinCloseButton(btn)
    if not btn or btn:IsForbidden() then return end
    local d = GetFFD(btn)
    if d.closed then return end
    d.closed = true
    d.skinned = true                       -- keep FlattenButtonsIn off it
    for _, g in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetDisabledTexture", "GetHighlightTexture" }) do
        local fn = btn[g]; local t = fn and fn(btn); if t and t.SetAlpha then t:SetAlpha(0) end
    end
    if btn.Border then btn.Border:SetAlpha(0) end
    if d.bg then d.bg:SetAlpha(0) end      -- in case it was blocked earlier
    local fs = btn:CreateFontString(nil, "OVERLAY")
    fs:SetFont(Theme.fontPath, 16, "OUTLINE")
    fs:SetPoint("CENTER", 0, 0)
    fs:SetText("X")
    fs:SetTextColor(0.9, 0.9, 0.9)
end

-- Turn an action button into a flat block, keeping a kept-key icon if given.
local function BlockifyButton(btn, keepKeys)
    if not btn or btn:IsForbidden() then return end
    local d = GetFFD(btn)
    if d.block then return end
    d.block = true
    local keep = {}
    if keepKeys then for _, k in ipairs(keepKeys) do local r = btn[k]; if r then keep[r] = true end end end
    for _, k in ipairs({ "Left", "Middle", "Right", "LeftSeparator", "RightSeparator" }) do
        local r = btn[k]; if r and not keep[r] and r.SetAlpha then r:SetAlpha(0) end
    end
    for _, g in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetDisabledTexture", "GetHighlightTexture" }) do
        local fn = btn[g]; local t = fn and fn(btn)
        if t and not keep[t] and t.SetAlpha then t:SetAlpha(0) end
    end
    local fill = btn:CreateTexture(nil, "BACKGROUND", nil, -1)
    fill:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, Theme.bgA)
    fill:SetAllPoints(btn); d.bg = fill
    CreateBorder(btn)
    local fs = btn.GetFontString and btn:GetFontString()
    if fs then SkinFontString(fs) end
end

-- Flatten filter buttons/dropdowns found under a frame into blocks; add a
-- v glyph to dropdowns (they keep their text/label).
-- Filter/search/dropdown inputs -> a visible flat rectangle (lighter than the
-- panel so it reads as a box) + border, keeping the label; dropdowns get a v.
SkinInput = function(el, withCaret)
    if not el or el:IsForbidden() then return end
    local d = GetFFD(el)
    if d.input or d.bg then return end   -- already skinned (here or by SkinEditBox)
    d.input = true
    for _, k in ipairs({ "Left", "Middle", "Right", "Background", "Bg", "Texture",
                         "Arrow", "ArrowRight", "Border", "NineSlice" }) do
        local r = el[k]
        if r and r.SetAlpha then r:SetAlpha(0) end
    end
    for _, g in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetHighlightTexture", "GetDisabledTexture" }) do
        local fn = el[g]; local t = fn and fn(el); if t and t.SetAlpha then t:SetAlpha(0) end
    end
    -- Search boxes (no caret): clamp to a tidy height only if the box is oversized,
    -- so a modern/taller template isn't squished into a broken-looking sliver.
    if not withCaret and el.SetHeight and el.GetHeight then
        local h = el:GetHeight() or 0
        if h > 22 then pcall(el.SetHeight, el, 20) end
    end
    local fill = el:CreateTexture(nil, "BACKGROUND", nil, 2)
    fill:SetColorTexture(Theme.bgR + 0.08, Theme.bgG + 0.08, Theme.bgB + 0.08, 1)
    fill:SetAllPoints(el)
    d.bg = fill
    CreateBorder(el)
    if withCaret and not d.caret then
        d.caret = true
        local fs = el:CreateFontString(nil, "OVERLAY")
        fs:SetFont(Theme.fontPath, 12, "OUTLINE")
        fs:SetPoint("RIGHT", -6, 0)
        fs:SetText("v"); fs:SetTextColor(0.9, 0.9, 0.9)
    end
end

-- These elements are created with parentKey but usually NO name, so GetName()
-- is nil -- match them by the parent's field name instead.
local INPUT_KEYS = {
    FilterDropdown = true, FilterButton = true, SearchBox = true, searchBox = true,
    TypeDropdown = true, Dropdown = true, ClassDropdown = true, WeaponDropdown = true,
}
local function FlattenControlsIn(frame, depth)
    depth = depth or 0
    if not frame or depth > 9 or not frame.GetChildren or frame:IsForbidden() then return end
    for key in pairs(INPUT_KEYS) do
        local el = frame[key]
        if el and el.IsObjectType and el.GetObjectType then
            local lk = key:lower()
            SkinInput(el, (lk:find("dropdown") or lk:find("filter")) and true or false)
        end
    end
    for _, child in ipairs({ frame:GetChildren() }) do FlattenControlsIn(child, depth + 1) end
end

-- Common chrome pass for a framed panel: white-X close, flat filters/dropdowns,
-- flat page nav. Call BEFORE FlattenButtonsIn so the close button is left alone.
SkinCommonChrome = function(frame, prefix)
    if frame.CloseButton then SkinCloseButton(frame.CloseButton) end
    if prefix then
        local cb = _G[prefix .. "CloseButton"]; if cb then SkinCloseButton(cb) end
    end
    FlattenControlsIn(frame)
    FlattenPaging(frame)
end

-- Flatten achievement rows + progress bars into readable blocks: on any row or
-- bar, strip every texture except the icon, points shield, and progress fill,
-- force its text white, and lay a flat block + border.
local function FixAchievements(frame, depth)
    depth = depth or 0
    if not frame or depth > 11 or not frame.GetRegions or frame:IsForbidden() then return end
    local ot = frame.GetObjectType and frame:GetObjectType()
    local fillTex = (ot == "StatusBar" and frame.GetStatusBarTexture) and frame:GetStatusBarTexture() or nil
    local isRowOrBar = (ot == "StatusBar") or (frame.Icon ~= nil) or (frame.Shield ~= nil)
    if isRowOrBar then
        for _, r in ipairs({ frame:GetRegions() }) do
            if r.IsObjectType and r:IsObjectType("Texture") and r ~= fillTex then
                local hay = texHay(r)
                local keepIt = hay and (texIsIcon(hay) or hay:find("shield"))
                if not keepIt then r:SetAlpha(0) end
            elseif r.IsObjectType and r:IsObjectType("FontString") and r.SetTextColor then
                r:SetTextColor(1, 1, 1)               -- readable on the flat block
            end
        end
        local d = GetFFD(frame)
        if not d.bg then
            local bg = frame:CreateTexture(nil, "BACKGROUND", nil, -3)
            bg:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, Theme.bgA)
            bg:SetAllPoints(frame); d.bg = bg
            CreateBorder(frame)
        end
    end
    for _, child in ipairs({ frame:GetChildren() }) do FixAchievements(child, depth + 1) end
end

-------------------------------------------------------------------------------
--  Calendar
-------------------------------------------------------------------------------
local function CalendarArrow(btn, ch)
    if not btn then return end
    SkinButton(btn)
    local d = GetFFD(btn)
    if not d.arrow then
        local fs = btn:CreateFontString(nil, "OVERLAY")
        fs:SetFont(Theme.fontPath, 20, "OUTLINE")
        fs:SetPoint("CENTER", 0, 0)
        fs:SetText(ch)
        fs:SetTextColor(1, 1, 1)
        d.arrow = fs
    end
end

local function Skin_Calendar()
    if not CalendarFrame then return end
    SkinPanel(CalendarFrame)
    SkinCommonChrome(CalendarFrame, "Calendar")
    if CalendarCloseButton then SkinCloseButton(CalendarCloseButton) end
    CalendarArrow(CalendarPrevMonthButton, "<")
    CalendarArrow(CalendarNextMonthButton, ">")
    -- Day cells: drop the parchment NormalTexture, lay a flat dark block.
    for i = 1, 42 do
        local day = _G["CalendarDayButton" .. i]
        if day then
            local d = GetFFD(day)
            if not d.bg then
                if day.SetNormalTexture then day:SetNormalTexture("") end
                local nt = day.GetNormalTexture and day:GetNormalTexture()
                if nt then nt:SetAlpha(0) end
                local bg = day:CreateTexture(nil, "BACKGROUND", nil, -8)
                bg:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, Theme.bgA)
                bg:SetAllPoints(day)
                d.bg = bg
                CreateBorder(day)
            end
        end
    end
    FlattenButtonsIn(CalendarFrame)
    SkinScrollBarsIn(CalendarFrame)
    StripArtIn(CalendarFrame)
    if CalendarFrame_Update and not GetFFD(CalendarFrame).updHook then
        GetFFD(CalendarFrame).updHook = true
        hooksecurefunc("CalendarFrame_Update", function() Skin_Calendar(); Restrip() end)
    end
    HookShow(CalendarFrame, function() Skin_Calendar(); Restrip() end)
end

-------------------------------------------------------------------------------
--  Achievements
-------------------------------------------------------------------------------
local function Skin_Achievements()
    if not AchievementFrame then return end
    if AchievementFrame.SetBackdrop then pcall(AchievementFrame.SetBackdrop, AchievementFrame, nil) end
    -- noBorder: the bordered rect was tracing AchievementFrame's oversized top
    -- (the floating points header) and showing as that ugly bar across the top.
    SkinPanel(AchievementFrame, { noBorder = true })
    SkinCommonChrome(AchievementFrame, "AchievementFrame")
    -- Header box: AchievementFrame.Header has .Title + .Points (verified against
    -- Blizzard_AchievementUI.xml). We box them with a bg + 1px border, then strip
    -- the banner art every pass WHILE protecting our box parts -- the earlier
    -- version let Restrip()/the re-strip wipe the border (and then the bg).
    local host = AchievementFrame.Header or _G.AchievementFrameHeader
    if host then
        local hd = GetFFD(host)
        -- Lift the whole header up off the frame's top edge so the box can't clip
        -- into the achievements list below. Guarded so it nudges exactly once
        -- (re-running would compound the offset).
        if not hd.movedUp and host.GetPoint and host.SetPoint then
            local p, rel, rp, x, y = host:GetPoint()
            if p then
                hd.movedUp = true
                host:ClearAllPoints()
                host:SetPoint(p, rel, rp, x or 0, (y or 0) - 8)
            end
        end
        local title  = host.Title  or _G.AchievementFrameHeaderTitle
        local points = host.Points or _G.AchievementFrameHeaderPoints
        if not (title and points) and host.GetRegions then
            for _, r in ipairs({ host:GetRegions() }) do
                if r.IsObjectType and r:IsObjectType("FontString") then
                    local txt = r.GetText and r:GetText()
                    if txt and tostring(txt):match("%d") then points = points or r
                    else title = title or r end
                end
            end
        end
        if not hd.box and (title or points) then
            local anchorTop, anchorBot = title or points, points or title
            local padX, padY = 30, -5
            local bg = host:CreateTexture(nil, "BACKGROUND", nil, -8)
            bg:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, 0.75)
            local tw = (title  and title.GetStringWidth  and title:GetStringWidth())  or 0
            local pw = (points and points.GetStringWidth and points:GetStringWidth()) or 0
            -- Wider banner ("longer"): generous minimum + roomy horizontal padding.
            -- Loop through every graphical region attached to the host frame
            bg:SetWidth(math.max(tw, pw, 220) + padX * 2)
            local h
            if title and points and title.GetTop and points.GetBottom then
                local tt, pb = title:GetTop(), points:GetBottom()
                if tt and pb and tt > pb then h = (tt - pb) + padY * 2 end
            end
            if h then
                bg:SetHeight(h)
                bg:SetPoint("TOP", anchorTop, "TOP", 0, padY + 11.75)
            else
                bg:SetPoint("TOP", anchorTop, "TOP", 0, padY - 20)
                bg:SetPoint("BOTTOM", anchorBot, "BOTTOM", 0, -padY - 20)
            end
            local function line()
                local t = host:CreateTexture(nil, "BORDER")
                t:SetColorTexture(Theme.brdR, Theme.brdG, Theme.brdB, Theme.brdA)
                return t
            end
            local top, bot, left, right = line(), line(), line(), line()
            top:SetPoint("TOPLEFT", bg);    top:SetPoint("TOPRIGHT", bg);    top:SetHeight(1)
            bot:SetPoint("BOTTOMLEFT", bg);  bot:SetPoint("BOTTOMRIGHT", bg);  bot:SetHeight(1)
            left:SetPoint("TOPLEFT", bg);    left:SetPoint("BOTTOMLEFT", bg);  left:SetWidth(1)
            right:SetPoint("TOPRIGHT", bg);  right:SetPoint("BOTTOMRIGHT", bg); right:SetWidth(1)
            hd.box, hd.bg = bg, bg
            hd.keep = { [bg] = true, [top] = true, [bot] = true, [left] = true, [right] = true }
        end
        -- Strip the banner parchment every pass, but never our box parts.
        StripTextures(host, hd.keep or {})
        Register(host, hd.keep or true)
    end
    for _, name in ipairs({
        "AchievementFrameMetalBorderTop", "AchievementFrameMetalBorderBottom",
        "AchievementFrameMetalBorderLeft", "AchievementFrameMetalBorderRight",
        "AchievementFrameMetalBorderTopLeft", "AchievementFrameMetalBorderTopRight",
        "AchievementFrameMetalBorderBottomLeft", "AchievementFrameMetalBorderBottomRight",
        "AchievementFrameWoodBorderTopLeft", "AchievementFrameWoodBorderTopRight",
        "AchievementFrameWoodBorderBottomLeft", "AchievementFrameWoodBorderBottomRight",
        "AchievementFrameWaterMark" }) do
        local t = _G[name]; if t and t.SetAlpha then t:SetAlpha(0) end
    end
    -- Strip the container parchments (DIRECT regions only) so the area behind
    -- the rows is dark, while leaving the achievement rows themselves native.
    for _, name in ipairs({ "AchievementFrameSummary", "AchievementFrameAchievements",
                            "AchievementFrameAchievementsContainer", "AchievementFrameCategories",
                            "AchievementFrameCategoriesContainer", "AchievementFrameStats",
                            "AchievementFrameComparison" }) do
        local f = _G[name]; if f then StripTextures(f); Register(f, true) end
    end
    -- AchievementFrame's top edge IS the filter/search bar, so a positive Y
    -- pushes them ABOVE the panel (clipping into the world). A small negative Y
    -- seats them just inside. Search top-right (small); filter way left, between
    -- the category column and the achievement list.
    local search = AchievementFrame.SearchBox
    local filter = AchievementFrame.FilterDropdown
    if search then
        search:ClearAllPoints()
        search:SetPoint("TOPRIGHT", AchievementFrame, "TOPRIGHT", -34, -4)
        if search.SetHeight then pcall(search.SetHeight, search, 18) end
        if search.SetWidth then pcall(search.SetWidth, search, 130) end
    end
    if filter then
        filter:ClearAllPoints()
        filter:SetPoint("TOPLEFT", AchievementFrame, "TOPLEFT", 160, -4)
    end
    for i = 1, 3 do local t = _G["AchievementFrameTab" .. i]; if t then SkinTab(t) end end
    SkinScrollBarsIn(AchievementFrame)
    HookTabRepaint()
    HookShow(AchievementFrame, function() Skin_Achievements(); Restrip() end)
end

-------------------------------------------------------------------------------
--  Collections (Mounts / Pets / Toys / Heirlooms / Appearances / Warband)
-------------------------------------------------------------------------------
local PREVIEW_JOURNALS = { WarbandSceneJournal = true }  -- texture previews: keep content

local function Skin_Collections()
    if not CollectionsJournal then return end
    SkinPanel(CollectionsJournal)
    RemovePortrait(CollectionsJournal)
    SkinCommonChrome(CollectionsJournal)
    for _, key in ipairs({ "MountsTab", "PetsTab", "ToysTab", "HeirloomsTab",
                           "WardrobeTab", "WarbandScenesTab" }) do
        local t = CollectionsJournal[key]; if t then SkinTab(t) end
    end
    for _, name in ipairs({ "MountJournal", "PetJournal", "ToyBox", "HeirloomsJournal",
                            "WardrobeCollectionFrame", "WarbandSceneJournal" }) do
        local f = _G[name]
        if f then
            StripKeyedFrames(f, { "RightInset", "LeftInset", "Inset" })
            -- The diagonal tiled background + ornate corners live on the
            -- journal's iconsFrame (CollectionsBackgroundTemplate). Strip its
            -- chrome only (direct regions), never the content grid inside.
            local icons = f.iconsFrame or f.IconsFrame
            if icons then
                StripTextures(icons)
                StripBgArt(icons)
                for _, ch in ipairs({ icons:GetChildren() }) do
                    if ch.GetObjectType and ch:GetObjectType() == "Frame"
                       and ch:GetNumChildren() == 0 then StripTextures(ch) end
                end
                Register(icons, true)
            end
            FlattenPaging(f)
            SkinScrollBarsIn(f)
            -- Destructive art passes only on icon/list journals, not the
            -- texture-preview ones (campsites), whose previews are content.
            if not PREVIEW_JOURNALS[name] then
                FlattenButtonsIn(f)
                StripBgArt(f)
                StripArtIn(f)
            end
        end
    end

    -- Mount list rows: gradient -> flat dark box, white name (rows recycle).
    if MountJournal_InitMountButton and not _mountRowHook then
        _mountRowHook = true
        hooksecurefunc("MountJournal_InitMountButton", function(button)
            if not button or button:IsForbidden() then return end
            if button.background then button.background:SetAlpha(0) end
            local d = GetFFD(button)
            if not d.bg then
                local bg = button:CreateTexture(nil, "BACKGROUND")
                bg:SetColorTexture(Theme.bgR + 0.015, Theme.bgG + 0.015, Theme.bgB + 0.015, Theme.bgA)
                bg:SetPoint("TOPLEFT", 1, -1); bg:SetPoint("BOTTOMRIGHT", -1, 1)
                d.bg = bg
                CreateBorder(button)
            end
            if button.name then button.name:SetTextColor(1, 1, 1) end
        end)
    end

    -- Remove the dark vignette/border framing the mount model.
    if MountJournal and MountJournal.MountDisplay then
        local md = MountJournal.MountDisplay
        if md.ShadowOverlay then md.ShadowOverlay:SetAlpha(0) end
        if md.ModelScene and md.ModelScene.ShadowOverlay then md.ModelScene.ShadowOverlay:SetAlpha(0) end
        StripKeyedFrames(md, { "Border", "BorderFrame", "NineSlice" })
    end

    FlattenButtonsIn(CollectionsJournal)
    SkinScrollBarsIn(CollectionsJournal)
    FlattenPaging(CollectionsJournal)
    StripBgArt(CollectionsJournal)
    HookTabRepaint()
    HookShow(CollectionsJournal, function() Skin_Collections(); Restrip() end)
end

-------------------------------------------------------------------------------
--  Talents & Spellbook (PlayerSpellsFrame)
-------------------------------------------------------------------------------
local function Skin_PlayerSpells()
    if not PlayerSpellsFrame then return end
    SkinPanel(PlayerSpellsFrame)
    RemovePortrait(PlayerSpellsFrame)
    SkinCommonChrome(PlayerSpellsFrame)   -- white-X close, < > page text, flat filters
    FlattenTabSystem(PlayerSpellsFrame.TabSystem)
    for _, key in ipairs({ "SpellBookFrame", "TalentsFrame", "InspectFrame" }) do
        local f = PlayerSpellsFrame[key]
        if f then
            FlattenButtonsIn(f)
            SkinScrollBarsIn(f)
            StripBgArt(f)      -- spec-background, page backplates
            StripArtIn(f)      -- book corner flipbook, spell backplate atlas
        end
    end
    -- Spec page: it has a solid BlackBG + Background that make it pure black.
    -- Strip just those (NOT the spec preview art) so the normal dark shows.
    local sf = PlayerSpellsFrame.SpecFrame
    if sf then
        if sf.BlackBG and sf.BlackBG.SetAlpha then sf.BlackBG:SetAlpha(0) end
        if sf.Background and sf.Background.SetAlpha then sf.Background:SetAlpha(0) end
        FlattenButtonsIn(sf)
        SkinScrollBarsIn(sf)
    end
    -- Spellbook: neuter the parchment + gilded frame on every item.
    if PlayerSpellsFrame.SpellBookFrame then FixSpellItems(PlayerSpellsFrame.SpellBookFrame) end
    if SpellBookItemMixin and not _spellItemHook then
        _spellItemHook = true
        -- UpdateVisuals runs whenever an item is (re)populated -> zero the knobs.
        if SpellBookItemMixin.UpdateVisuals then
            hooksecurefunc(SpellBookItemMixin, "UpdateVisuals", function(self) NeuterSpellItem(self) end)
        end
        -- OnIconEnter raises Backplate/IconHighlight directly; re-hide them after.
        -- Visual-only (SetAlpha/Hide), so it can't taint the secure cast button.
        if SpellBookItemMixin.OnIconEnter then
            hooksecurefunc(SpellBookItemMixin, "OnIconEnter", function(self)
                if self:IsForbidden() then return end
                if self.Backplate and self.Backplate.SetAlpha then self.Backplate:SetAlpha(0) end
                local b = self.Button
                if b and b.IconHighlight then
                    if b.IconHighlight.SetAlpha then b.IconHighlight:SetAlpha(0) end
                    if b.IconHighlight.Hide     then b.IconHighlight:Hide() end
                end
            end)
        end
    end
    FlattenButtonsIn(PlayerSpellsFrame)
    SkinScrollBarsIn(PlayerSpellsFrame)
    StripBgArt(PlayerSpellsFrame)
    StripArtIn(PlayerSpellsFrame)
    HookShow(PlayerSpellsFrame, function() Skin_PlayerSpells(); Restrip() end)
end

-------------------------------------------------------------------------------
--  Professions overview (Blizzard_ProfessionsBook -> ProfessionsBookFrame).
--  Verified against wow-ui-source: professions live in PrimaryProfession1/2 and
--  SecondaryProfession1-3, each with .professionName / .missingHeader and
--  SpellButton1/2.spellString. ProfessionsBookFrame_Update() repaints them.
-------------------------------------------------------------------------------
local PROF_FRAMES = { "PrimaryProfession1", "PrimaryProfession2",
                      "SecondaryProfession1", "SecondaryProfession2", "SecondaryProfession3" }

-- 1px black border framing a texture region (e.g. the squared profession icon).
local function BorderRegion(parent, region)
    if not (parent and region) then return end
    local d = GetFFD(region)
    if d.bordered then return end
    d.bordered = true
    local function line() local t = parent:CreateTexture(nil, "OVERLAY"); t:SetColorTexture(0, 0, 0, 1); return t end
    local t, b, l, r = line(), line(), line(), line()
    t:SetPoint("TOPLEFT", region, "TOPLEFT", -1, 1);     t:SetPoint("TOPRIGHT", region, "TOPRIGHT", 1, 1);     t:SetHeight(1)
    b:SetPoint("BOTTOMLEFT", region, "BOTTOMLEFT", -1, -1); b:SetPoint("BOTTOMRIGHT", region, "BOTTOMRIGHT", 1, -1); b:SetHeight(1)
    l:SetPoint("TOPLEFT", region, "TOPLEFT", -1, 1);     l:SetPoint("BOTTOMLEFT", region, "BOTTOMLEFT", -1, -1); l:SetWidth(1)
    r:SetPoint("TOPRIGHT", region, "TOPRIGHT", 1, 1);    r:SetPoint("BOTTOMRIGHT", region, "BOTTOMRIGHT", 1, -1); r:SetWidth(1)
end

-- Spell button (Alchemy / Fishing Journal / Survey ...): drop the gold flyout
-- border, square the icon, add a flat 1px border.
local function SkinProfSpellButton(b)
    if not b then return end
    local bn = b.GetName and b:GetName()
    if bn then                                    -- the gold border is "<button>NameFrame"
        local nf = _G[bn .. "NameFrame"]
        if nf and nf.SetAlpha then nf:SetAlpha(0) end
    end
    for _, k in ipairs({ "Border", "FlyoutBorder", "FlyoutBorderShadow", "Background", "Flash" }) do
        local t = b[k]; if t and t.SetAlpha then t:SetAlpha(0) end
    end
    local nt = b.GetNormalTexture and b:GetNormalTexture()
    if nt and nt.SetAlpha then nt:SetAlpha(0) end
    local icon = b.IconTexture or (bn and _G[bn .. "IconTexture"])
    if icon and icon.SetTexCoord then
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        BorderRegion(b, icon)
    end
    if b.spellString then b.spellString:SetTextColor(1, 1, 1) end
    if b.subSpellString then b.subSpellString:SetTextColor(0.8, 0.8, 0.8) end
end

-- Progress bar: keep the green fill, hide the gold caps + trough, frame it flat.
local function SkinProfStatusBar(sb)
    if not sb then return end
    local n = sb.GetName and sb:GetName()
    if n then
        for _, suf in ipairs({ "Left", "Right", "BGLeft", "BGMiddle", "BGRight" }) do
            local t = _G[n .. suf]; if t and t.SetAlpha then t:SetAlpha(0) end
        end
    end
    if sb.capRight and sb.capRight.SetAlpha then sb.capRight:SetAlpha(0) end
    if sb.SetStatusBarTexture then              -- smooth flat fill instead of the gold gradient
        sb:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
        if sb.SetStatusBarColor then sb:SetStatusBarColor(0.22, 0.55, 0.30) end
    end
    local d = GetFFD(sb)
    if not d.bg then
        local bg = sb:CreateTexture(nil, "BACKGROUND", nil, -1)
        bg:SetColorTexture(0.12, 0.12, 0.12, 0.85); bg:SetPoint("TOPLEFT", -1, 1); bg:SetPoint("BOTTOMRIGHT", 1, -1)
        d.bg = bg
        CreateBorder(sb)
    end
    if sb.rankText then sb.rankText:SetTextColor(1, 1, 1) end
end

local PROF_FONT = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
local function StyleProfHeader(fs)
    if not fs or not fs.SetFont then return end
    fs:SetFont(PROF_FONT, 15, "")
    fs:SetTextColor(1, 1, 1)
end
local function StyleProfRank(fs)                  -- "Dragon Isles Fishing", "Legion Master" -> small, white
    if not fs or not fs.SetFont then return end
    fs:SetFont(PROF_FONT, 10, "")
    fs:SetTextColor(1, 1, 1)
end

local function RecolorProfessionsText()
    for _, n in ipairs(PROF_FRAMES) do
        local fr = _G[n]
        if fr then
            -- Same basic white font for every header (Alchemy/Engineering/Cooking/...).
            StyleProfHeader(fr.professionName)
            StyleProfHeader(fr.missingHeader)
            StyleProfRank(fr.rank)
            if fr.missingText then fr.missingText:SetTextColor(1, 1, 1) end

            -- Large icon: drop the gold ring, remove the circular mask, render it in
            -- full colour (it ships additive/desaturated), then square + border it.
            local ib = _G[n .. "IconBorder"]
            if ib and ib.SetAlpha then ib:SetAlpha(0) end
            if fr.icon then
                if fr.CircleMask and fr.icon.RemoveMaskTexture then
                    pcall(fr.icon.RemoveMaskTexture, fr.icon, fr.CircleMask)
                end
                if fr.icon.SetBlendMode then fr.icon:SetBlendMode("BLEND") end
                if fr.icon.SetDesaturated then fr.icon:SetDesaturated(false) end
                if fr.icon.SetTexCoord then
                    fr.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                    BorderRegion(fr, fr.icon)
                end
            end

            SkinProfStatusBar(fr.statusBar)
            for _, bn in ipairs({ "SpellButton1", "SpellButton2" }) do
                SkinProfSpellButton(fr[bn])
            end
        end
    end
end

local _profTextHook
local function Skin_Professions()
    local f = _G.ProfessionsBookFrame
    if not f then return end
    SkinPanel(f)
    RemovePortrait(f)
    SkinCommonChrome(f)
    HideNineSlice(f.NineSlice)
    if _G.ProfessionsBookFrameBg and _G.ProfessionsBookFrameBg.SetAlpha then
        _G.ProfessionsBookFrameBg:SetAlpha(0)
    end
    for _, n in ipairs({ "ProfessionsBookPage1", "ProfessionsBookPage2" }) do
        local p = _G[n]
        if p and p.GetObjectType then
            if p:GetObjectType() == "Texture" then p:SetAlpha(0) else StripTextures(p) end
        end
    end
    StripKeyedFrames(f, { "Inset", "RightInset", "LeftInset" })
    StripBgArt(f)
    if _G.ProfessionsContentFrame then StripTextures(_G.ProfessionsContentFrame); StripBgArt(_G.ProfessionsContentFrame) end

    -- White headers/labels + flattened icons, bars, and spell-button borders.
    RecolorProfessionsText()
    if not _profTextHook and type(_G.ProfessionsBookFrame_Update) == "function" then
        _profTextHook = true
        hooksecurefunc("ProfessionsBookFrame_Update", RecolorProfessionsText)
    end

    FlattenButtonsIn(f)
    SkinScrollBarsIn(f)
    FlattenPaging(f)
    HookShow(f, function() Skin_Professions(); Restrip() end)
end

-------------------------------------------------------------------------------
--  Guild & Communities (Blizzard_Communities -> CommunitiesFrame).
--  Paths verified against wow-ui-source: .PortraitOverlay, .MaximizeMinimizeFrame
--  (MaximizeButton/MinimizeButton), .Chat.InsetFrame, .MemberList.InsetFrame --
--  each InsetFrameTemplate with a rounded NineSlice box.
-------------------------------------------------------------------------------
-- Replace a maximize/minimize button's art with a flat caret glyph.
local function CaretButton(btn, char)
    if not btn then return end
    StripTextures(btn)
    for _, m in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetHighlightTexture", "GetDisabledTexture" }) do
        local t = btn[m] and btn[m](btn)
        if t and t.SetAlpha then t:SetAlpha(0) end
    end
    local d = GetFFD(btn)
    if not d.caret then
        local fs = btn:CreateFontString(nil, "OVERLAY")
        fs:SetFont(STANDARD_TEXT_FONT, 18, "OUTLINE")
        fs:SetPoint("CENTER", 0, 0)
        d.caret = fs
    end
    d.caret:SetText(char)
    d.caret:SetTextColor(0.85, 0.85, 0.85)
end

local function StripEditBoxesIn(frame, depth)
    depth = depth or 0
    if not frame or depth > 4 or not frame.GetChildren or frame:IsForbidden() then return end
    for _, ch in ipairs({ frame:GetChildren() }) do
        if ch.GetObjectType and ch:GetObjectType() == "EditBox" then SkinEditBox(ch) end
        StripEditBoxesIn(ch, depth + 1)
    end
end

-- Community list entry -> simple flat block (drop the bluemenu art + gold ring,
-- recolour the selection/highlight to flat accent fills). Re-applied on each list
-- update because Blizzard repaints the background per entry type.
local function SkinCommunityEntry(entry)
    if not entry then return end
    if entry.Background and entry.Background.SetTexture then
        entry.Background:SetTexture("Interface\\Buttons\\WHITE8X8")
        entry.Background:SetVertexColor(0.10, 0.10, 0.10, 0.55)
        entry.Background:SetTexCoord(0, 1, 0, 1)
    end
    if entry.Selection and entry.Selection.SetTexture then
        entry.Selection:SetTexture("Interface\\Buttons\\WHITE8X8")
        entry.Selection:SetVertexColor(Theme.accR, Theme.accG, Theme.accB, 0.35)
        entry.Selection:SetTexCoord(0, 1, 0, 1)
    end
    if entry.IconRing and entry.IconRing.SetAlpha then entry.IconRing:SetAlpha(0) end
    local hl = entry.GetHighlightTexture and entry:GetHighlightTexture()
    if hl and hl.SetTexture then
        hl:SetTexture("Interface\\Buttons\\WHITE8X8"); hl:SetVertexColor(1, 1, 1, 0.10); hl:SetTexCoord(0, 1, 0, 1)
    end
end

local function SkinCommunityList(list)
    if not list then return end
    local sb = list.ScrollBox
    if not sb then return end
    if sb.ForEachFrame then pcall(sb.ForEachFrame, sb, SkinCommunityEntry) end
    if sb.Update and not GetFFD(sb).reHooked then
        GetFFD(sb).reHooked = true
        hooksecurefunc(sb, "Update", function() if sb.ForEachFrame then pcall(sb.ForEachFrame, sb, SkinCommunityEntry) end end)
    end
end

-- Flatten the StreamDropdown to exactly match the LFG/group-finder dropdowns:
-- reuse SkinInput (lighter rectangle + 1px border + "v" caret).
local function FlatDropdown(dd)
    if not dd then return end
    if dd.NotificationOverlay then HideOverlay(dd.NotificationOverlay) end
    SkinInput(dd, true)
end

-- Communities side tabs (Chat/Roster/Benefits/Info) -> clean square icons:
-- the gold frame is an ANONYMOUS SpellBook-SkillLineTab texture, so alpha every
-- texture region except the icon + its lock overlay. No border added.
local function SquareTabIcon(tab)
    if not tab then return end
    local icon = tab.Icon
    local overlay = tab.IconOverlay
    if icon and icon.SetTexCoord then
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        if icon.SetDrawLayer then icon:SetDrawLayer("ARTWORK") end
    end
    if tab.GetRegions then
        for _, r in ipairs({ tab:GetRegions() }) do
            if r ~= icon and r ~= overlay and r.GetObjectType
               and r:GetObjectType() == "Texture" and r.SetAlpha then
                r:SetAlpha(0)
            end
        end
    end
    for _, g in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetCheckedTexture", "GetHighlightTexture" }) do
        local fn = tab[g]; local t = fn and fn(tab); if t and t.SetAlpha then t:SetAlpha(0) end
    end
end

-- The "bulletin" = CommunitiesCalendarButton: a single NormalTexture (calendar art
-- with a built-in border). Crop the border off so it reads as a clean square icon.
local function SquareIconButton(btn)
    if not btn then return end
    for _, g in ipairs({ "GetNormalTexture", "GetPushedTexture" }) do
        local fn = btn[g]; local t = fn and fn(btn)
        if t and t.SetTexCoord then t:SetTexCoord(0.12, 0.88, 0.12, 0.88) end
    end
end

local TAB_KEYS = { "ChatTab", "RosterTab", "GuildBenefitsTab", "GuildInfoTab" }

local function Skin_Guild()
    local f = _G.CommunitiesFrame
    if not f then return end
    SkinPanel(f)
    RemovePortrait(f)
    SkinCommonChrome(f)
    HideNineSlice(f.NineSlice)                       -- frame border / top-left circle
    HideOverlay(f.PortraitOverlay)                   -- remove the gold circular emblem (top-left)
    FlatDropdown(f.StreamDropdown)                   -- the "Guild" dropdown bar
    for _, k in ipairs(TAB_KEYS) do SquareTabIcon(f[k]) end   -- 4 side tabs -> square icons
    if f.CommunitiesCalendarButton then              -- remove the bulletin button entirely
        f.CommunitiesCalendarButton:SetAlpha(0)
        if f.CommunitiesCalendarButton.Hide then f.CommunitiesCalendarButton:Hide() end
    end

    -- Left community list: kill the Top/Bottom filigrees + bluemenu bg + overlay,
    -- and turn the entries into flat blocks.
    local list = f.CommunitiesList or _G.CommunitiesFrameCommunitiesList
    if list then
        for _, k in ipairs({ "TopFiligree", "BottomFiligree", "Bg" }) do
            local t = list[k]; if t and t.SetAlpha then t:SetAlpha(0) end
        end
        HideOverlay(list.FilligreeOverlay)
        if list.InsetFrame then                      -- the list's own inset border
            StripChildInset(list.InsetFrame)
            HideNineSlice(list.InsetFrame.NineSlice)
        end
        StripBgArt(list)
        SkinCommunityList(list)
    end

    -- Chat pane: the inset is keyed ChatInsetFrame (some builds InsetFrame); strip
    -- the box + its NineSlice edges. Also flatten the chat input edit box (its
    -- border is the box at the bottom of the chat).
    local chat = f.Chat
    if chat then
        local ci = chat.ChatInsetFrame or chat.InsetFrame
        if ci then StripChildInset(ci); HideNineSlice(ci.NineSlice) end
        StripEditBoxesIn(chat)
    end
    if f.ChatEditBox then
        SkinEditBox(f.ChatEditBox, true)             -- strip the Mid + anonymous border textures
        if f.ChatEditBox.SetHeight then pcall(f.ChatEditBox.SetHeight, f.ChatEditBox, 18) end
    end

    -- Member list pane: InsetFrame + its NineSlice edges/corners.
    local ml = f.MemberList
    if ml and ml.InsetFrame then
        StripChildInset(ml.InsetFrame)
        HideNineSlice(ml.InsetFrame.NineSlice)
    end

    -- Maximize/Minimize -> ^ / v.
    local mm = f.MaximizeMinimizeFrame
    if mm then
        CaretButton(mm.MaximizeButton, "^")
        CaretButton(mm.MinimizeButton, "v")
    end

    StripKeyedFrames(f, { "Inset", "LeftInset", "RightInset" })
    StripBgArt(f)
    FlattenButtonsIn(f)
    SkinScrollBarsIn(f)
    FlattenPaging(f)
    HookShow(f, function() Skin_Guild(); Restrip() end)
end

-------------------------------------------------------------------------------
--  Mail (Blizzard_MailFrame -> MailFrame / OpenMailFrame). Both inherit
--  ButtonFrameTemplate. Verified against wow-ui-source MailFrame.xml:
--    * the top-left corner icon is the ButtonFrameTemplate portrait -> remove it
--    * inbox rows MailItem1..7 are parchment Frames whose "border" is two
--      anonymous MailItemBorder textures + a divider (no parentKey) -> GetRegions
--      sweep, then lay a flat block. Sender/Subject = $parentSender/$parentSubject
--      globals; the item icon lives on .Button (.Icon + $parentButtonSlot bevel).
--    * InboxFrame_Update re-textures rows on every refresh -> re-skin in a hook.
-------------------------------------------------------------------------------

-- Square a mail ItemButton's icon (letter/attachment slots): drop the slot
-- bevel + gold IconBorder, crop the icon, frame it with a flat 1px border.
local function SkinMailItemButton(b)
    if not b or b:IsForbidden() then return end
    local nt = b.GetNormalTexture and b:GetNormalTexture()
    if nt and nt.SetAlpha then nt:SetAlpha(0) end                 -- slot bevel -> gone
    local bn = b.GetName and b:GetName()
    local slot = bn and _G[bn .. "Slot"]
    if slot and slot.SetAlpha then slot:SetAlpha(0) end
    if b.IconBorder and b.IconBorder.SetAlpha then b.IconBorder:SetAlpha(0) end
    local icon = b.Icon or b.icon or (bn and _G[bn .. "IconTexture"])
    if icon and icon.SetTexCoord then
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        BorderRegion(b, icon)
    end
end

-- One inbox row: parchment border textures (anonymous) -> gone, flat dark block,
-- white sender/subject, squared item icon. Re-runs on InboxFrame_Update so the
-- block create is guarded but the recolor/square (which Blizzard re-applies) is not.
local function SkinMailRow(row)
    if not row or row:IsForbidden() then return end
    local d = GetFFD(row)
    if not d.bg then
        for _, r in ipairs({ row:GetRegions() }) do
            if r.IsObjectType and r:IsObjectType("Texture") and r.SetAlpha then r:SetAlpha(0) end
        end
        local bg = row:CreateTexture(nil, "BACKGROUND", nil, -7)
        bg:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, Theme.bgA)
        bg:SetPoint("TOPLEFT", 2, -1)
        bg:SetPoint("BOTTOMRIGHT", -2, 3)
        d.bg = bg
        CreateBorder(row)
    end
    local name = row.GetName and row:GetName()
    if name then
        for _, suffix in ipairs({ "Sender", "Subject" }) do
            local fs = _G[name .. suffix]
            if fs and fs.SetTextColor then SkinFontString(fs); fs:SetTextColor(1, 1, 1) end
        end
    end
    if row.Button then SkinMailItemButton(row.Button) end
end

-- The letter body (OpenMailBodyText) is a SimpleHTML -> colour is per-element
-- (P/H1..H3) plus a default; the subject/sender are plain FontStrings. Force
-- them all white. Re-applied on OpenMail_Update since SetText repaints the body.
local function WhitenMailText()
    local html = _G.OpenMailBodyText
    if html and html.SetTextColor then
        for _, el in ipairs({ "P", "H1", "H2", "H3" }) do
            pcall(html.SetTextColor, html, el, 1, 1, 1)
        end
    end
    if _G.OpenMailSubject and _G.OpenMailSubject.SetTextColor then _G.OpenMailSubject:SetTextColor(1, 1, 1) end
    local sender = _G.OpenMailSender
    if sender and sender.Name and sender.Name.SetTextColor then sender.Name:SetTextColor(1, 1, 1) end
end

local function Skin_OpenMail()
    local f = _G.OpenMailFrame
    if not f then return end
    SkinPanel(f)
    RemovePortrait(f)
    SkinCommonChrome(f, "OpenMailFrame")
    HideNineSlice(f.NineSlice)
    if _G.OpenMailFrameBg and _G.OpenMailFrameBg.SetAlpha then _G.OpenMailFrameBg:SetAlpha(0) end
    StripKeyedFrames(f, { "Inset" })
    StripBgArt(f)
    for _, n in ipairs({ "OpenStationeryBackgroundLeft", "OpenStationeryBackgroundRight", "OpenMailHorizontalBarLeft" }) do
        local t = _G[n]; if t and t.SetAlpha then t:SetAlpha(0) end
    end
    for _, n in ipairs({ "OpenMailReplyButton", "OpenMailDeleteButton",
                         "OpenMailCancelButton", "OpenMailReportSpamButton" }) do
        local b = _G[n]; if b then SkinButton(b) end
    end
    SkinMailItemButton(_G.OpenMailLetterButton)
    SkinMailItemButton(_G.OpenMailMoneyButton)
    for i = 1, 16 do SkinMailItemButton(_G["OpenMailAttachmentButton" .. i]) end
    WhitenMailText()
    HookShow(f, function() Skin_OpenMail(); Restrip() end)
end

local _mailHook = false
local function Skin_Mail()
    local f = _G.MailFrame
    if not f then return end
    SkinPanel(f)
    RemovePortrait(f)                       -- removes the top-left corner mail icon
    SkinCommonChrome(f, "MailFrame")        -- white-X close button
    HideNineSlice(f.NineSlice)
    if _G.MailFrameBg and _G.MailFrameBg.SetAlpha then _G.MailFrameBg:SetAlpha(0) end
    StripKeyedFrames(f, { "Inset" })

    -- Inbox: parchment background -> gone; rows -> flat ElvUI blocks.
    if _G.InboxFrameBg and _G.InboxFrameBg.SetAlpha then _G.InboxFrameBg:SetAlpha(0) end
    for i = 1, 7 do SkinMailRow(_G["MailItem" .. i]) end
    if _G.OpenAllMail then SkinButton(_G.OpenAllMail) end
    for _, n in ipairs({ "InboxPrevPageButton", "InboxNextPageButton" }) do
        local pb = _G[n]
        if pb then
            FlattenPageButton(pb, (n == "InboxPrevPageButton") and "<" or ">", 13)
            if pb.SetSize then pb:SetSize(22, 22) end   -- shrink the box (default 32x32)
        end
    end
    if _G.InboxCurrentPage and _G.InboxCurrentPage.SetTextColor then
        SkinFontString(_G.InboxCurrentPage); _G.InboxCurrentPage:SetTextColor(1, 1, 1)
    end

    -- Send Mail: flat inputs, parchment + dividers gone, flat action buttons.
    SkinEditBox(_G.SendMailNameEditBox, true)
    SkinEditBox(_G.SendMailSubjectEditBox, true)
    for _, n in ipairs({ "SendStationeryBackgroundLeft", "SendStationeryBackgroundRight",
                         "SendMailHorizontalBarLeft", "SendMailHorizontalBarLeft2" }) do
        local t = _G[n]; if t and t.SetAlpha then t:SetAlpha(0) end
    end
    -- The divider bars are a named Left part + an UNNAMED right continuation
    -- (and GetTexture() returns a fileID, not a path, so a name/file match misses
    -- them). SendMailFrame's only direct texture regions are these bars + a hidden
    -- error coin, so just alpha all of its direct textures.
    if _G.SendMailFrame and _G.SendMailFrame.GetRegions then
        for _, r in ipairs({ _G.SendMailFrame:GetRegions() }) do
            if r.GetObjectType and r:GetObjectType() == "Texture" and r.SetAlpha then r:SetAlpha(0) end
        end
    end
    if _G.SendMailMoneyInset then StripChildInset(_G.SendMailMoneyInset) end
    if _G.SendMailMoneyBg then StripTextures(_G.SendMailMoneyBg); Register(_G.SendMailMoneyBg, true) end
    if _G.SendMailMailButton then SkinButton(_G.SendMailMailButton) end
    if _G.SendMailCancelButton then SkinButton(_G.SendMailCancelButton) end

    -- Bottom Inbox / Send Mail tabs -> flat blocks with the selected outline.
    for i = 1, 2 do
        local tab = _G["MailFrameTab" .. i]
        if tab then SkinTab(tab) end
    end
    HookTabRepaint()

    -- Send Mail attachment slots: strip the grey UI-Slot-Background swatch, square
    -- the icon, dark slot + border.
    for i = 1, 16 do
        local a = _G["SendMailAttachment" .. i]
        if a and not GetFFD(a).sock then
            local d = GetFFD(a); d.sock = true
            local keep = {}
            local icon = a.icon or (a.GetName and _G[a:GetName() .. "IconTexture"])
            if icon then keep[icon] = true end
            StripTextures(a, keep)
            local nt = a.GetNormalTexture and a:GetNormalTexture()
            if nt and nt.SetAlpha then nt:SetAlpha(0) end
            local bg = a:CreateTexture(nil, "BACKGROUND", nil, -2)
            bg:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, Theme.bgA)
            bg:SetAllPoints(a); GetFFD(a).bg = bg
            CreateBorder(a)
            if icon and icon.SetTexCoord then icon:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
        end
    end
    -- Send Mail scroll bar.
    SkinScrollBarsIn(MailFrame)
    if _G.SendMailScrollFrame and _G.SendMailScrollFrame.ScrollBar then SkinScrollBar(_G.SendMailScrollFrame.ScrollBar) end
    if _G.SendMailScrollFrameScrollBar then SkinScrollBar(_G.SendMailScrollFrameScrollBar) end

    if not _mailHook then
        _mailHook = true
        if type(_G.InboxFrame_Update) == "function" then
            hooksecurefunc("InboxFrame_Update", function()
                for i = 1, 7 do SkinMailRow(_G["MailItem" .. i]) end
                Restrip()
            end)
        end
        if type(_G.OpenMail_Update) == "function" then
            hooksecurefunc("OpenMail_Update", function()
                SkinMailItemButton(_G.OpenMailLetterButton)
                for i = 1, 16 do SkinMailItemButton(_G["OpenMailAttachmentButton" .. i]) end
                WhitenMailText()
            end)
        end
    end

    HookShow(f, function() Skin_Mail(); Restrip() end)
    Skin_OpenMail()
end

-------------------------------------------------------------------------------
--  Adventure Guide / Encounter Journal (Blizzard_EncounterJournal ->
--  EncounterJournal). A big PortraitFrameTemplate frame. Verified against
--  Blizzard_EncounterJournal.xml/.lua. Strategy (mirrors Skin_Collections):
--    * chrome -> dark panel, portrait gone, white-X close, NineSlice/inset gone
--    * the many decorative UI-EJ-* / adventureguide-pane / activities-background
--      art textures -> alpha'd (keep boss creature art + UI-EJ-Icons + item icons)
--    * the boss "book" detail (parchment + DARK text) -> parchment stripped AND
--      the encounter text forced white so it stays readable, re-applied via the
--      display/overview/header hooks Blizzard fires on navigation.
--    * bottom nav tabs (Journeys/Monthly/Suggested/Dungeons/Raids/Loot/Tutorials),
--      dropdowns, and the search box -> flat ElvUI blocks.
-------------------------------------------------------------------------------
-- EJ decorative file/atlas art to alpha (substring match on texture/atlas).
-- NOTE: most EJ chrome shares the UI-EncounterJournalTextures sheet, so file
-- matching only catches the direct-file backgrounds; the sheet-based parchment
-- (loot frame, page shadows, title bar) is stripped explicitly in RefreshDetail.
local EJ_ART_MATCH = {
    "journalbg", "ui-ej-cataclysm", "abilitytextbg", "paperoverlay",
    "activities-background", "adventureguide-pane",
}
-- Keep these (content art): the instance lore PICTURE, boss model render, the EJ
-- glyph-icon sheet, item icons.
local function ejKeepTex(hay)
    if not hay then return false end
    if texIsIcon(hay) then return true end
    if hay:find("ui-ej-lorebg", 1, true) then return true end      -- the instance picture
    if hay:find("ui-ej-boss", 1, true) then return true end        -- boss creature render
    if hay:find("ui-ej-icons", 1, true) then return true end
    return false
end
local function StripEJArt(frame, depth)
    depth = depth or 0
    if not frame or depth > 11 or not frame.GetRegions or frame:IsForbidden() then return end
    local mybg = FFD[frame] and FFD[frame].bg
    for _, r in ipairs({ frame:GetRegions() }) do
        if r ~= mybg and r.IsObjectType and r:IsObjectType("Texture") and (r:GetAlpha() or 0) > 0 then
            local hay = texHay(r)
            if hay and not ejKeepTex(hay) then
                for _, m in ipairs(EJ_ART_MATCH) do
                    if hay:find(m, 1, true) then r:SetAlpha(0); break end
                end
            end
        end
    end
    for _, child in ipairs({ frame:GetChildren() }) do StripEJArt(child, depth + 1) end
end

-- Force every FontString (and SimpleHTML body) white under a frame, so the
-- encounter text reads on the dark panel after the parchment is removed.
local function WhitenEJText(frame, depth)
    depth = depth or 0
    if not frame or depth > 9 or frame:IsForbidden() then return end
    if frame.GetRegions then
        for _, r in ipairs({ frame:GetRegions() }) do
            if r.IsObjectType and r:IsObjectType("FontString") and r.SetTextColor then
                r:SetTextColor(1, 1, 1)
            end
        end
    end
    if frame.GetChildren then
        for _, c in ipairs({ frame:GetChildren() }) do
            if c.GetObjectType and c:GetObjectType() == "SimpleHTML" and c.SetTextColor then
                for _, el in ipairs({ "P", "H1", "H2", "H3" }) do pcall(c.SetTextColor, c, el, 1, 1, 1) end
            end
            WhitenEJText(c, depth + 1)
        end
    end
end

-- NavBar breadcrumb button (NavButtonTemplate / home): the buttons are
-- arrow-shaped and overlap, so per-button borders clip into each other. Instead
-- we strip the arrow art entirely (the shared bar drawn in RefreshNav is the
-- visual) and leave just white text + an accent hover. The dropdown caret
-- (MenuArrowButton.Art) is recoloured white so it stops reading as clutter.
local function SkinNavButton(btn)
    if not btn or btn:IsForbidden() then return end
    local d = GetFFD(btn)
    if not d.navskin then
        d.navskin = true
        for _, g in ipairs({ "GetNormalTexture", "GetHighlightTexture", "GetPushedTexture", "GetDisabledTexture" }) do
            local fn = btn[g]; local t = fn and fn(btn); if t and t.SetAlpha then t:SetAlpha(0) end
        end
        if btn.GetRegions then
            for _, r in ipairs({ btn:GetRegions() }) do
                if r.IsObjectType and r:IsObjectType("Texture") and r.SetAlpha then r:SetAlpha(0) end
            end
        end
        local hov = btn:CreateTexture(nil, "HIGHLIGHT")
        hov:SetColorTexture(Theme.accR, Theme.accG, Theme.accB, 0.18)
        hov:SetPoint("TOPLEFT", 2, -3); hov:SetPoint("BOTTOMRIGHT", -2, 3)
    end
    if btn.text and btn.text.SetTextColor then SkinFontString(btn.text); btn.text:SetTextColor(1, 1, 1) end
    -- dropdown caret: kill the yellow, leave a subtle white chevron.
    local ma = btn.MenuArrowButton
    if ma and ma.Art and ma.Art.SetVertexColor then ma.Art:SetVertexColor(0.9, 0.9, 0.9) end
end

-- Journeys/renown card (RenownCardButtonTemplate / JourneyCardButtonTemplate):
-- drop the ornate ui-journeys-*-button atlas, lay a flat dark block, white name.
local function SkinJourneyCard(btn)
    if not btn or btn:IsForbidden() then return end
    local d = GetFFD(btn)
    if not d.jcard then
        d.jcard = true
        for _, g in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetHighlightTexture", "GetDisabledTexture" }) do
            local fn = btn[g]; local t = fn and fn(btn); if t and t.SetAlpha then t:SetAlpha(0) end
        end
        for _, k in ipairs({ "NormalTexture", "PushedTexture" }) do
            local t = btn[k]; if t and t.SetAlpha then t:SetAlpha(0) end
        end
        local fill = btn:CreateTexture(nil, "BACKGROUND", nil, -2)
        fill:SetColorTexture(Theme.bgR + 0.015, Theme.bgG + 0.015, Theme.bgB + 0.015, Theme.bgA)
        fill:SetPoint("TOPLEFT", 1, -1); fill:SetPoint("BOTTOMRIGHT", -1, 1)
        d.bg = fill
        CreateBorder(btn)
    end
    local nm = btn.RenownCardFactionName or btn.JourneyCardName
    if nm and nm.SetTextColor then nm:SetTextColor(1, 1, 1) end
end
local function FlattenJourneyCards(frame, depth)
    depth = depth or 0
    if not frame or depth > 8 or frame:IsForbidden() or not frame.GetChildren then return end
    for _, c in ipairs({ frame:GetChildren() }) do
        if c.RenownCardFactionName or c.JourneyCardName then SkinJourneyCard(c) end
        FlattenJourneyCards(c, depth + 1)
    end
end

-- Boss-list row (EncounterBossButtonTemplate): drop the UI-EJ-BossButton
-- parchment art, lay a flat dark block, white the boss name. Keep .creature (the
-- boss render). Identified by having both a .creature texture and a label.
local function SkinBossButton(btn)
    if not btn or btn:IsForbidden() then return end
    local d = GetFFD(btn)
    if not d.bossbtn then
        d.bossbtn = true
        for _, g in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetHighlightTexture", "GetDisabledTexture" }) do
            local fn = btn[g]; local t = fn and fn(btn); if t and t.SetAlpha then t:SetAlpha(0) end
        end
        local fill = btn:CreateTexture(nil, "BACKGROUND", nil, -2)
        fill:SetColorTexture(Theme.bgR + 0.015, Theme.bgG + 0.015, Theme.bgB + 0.015, Theme.bgA)
        fill:SetPoint("TOPLEFT", 1, -1); fill:SetPoint("BOTTOMRIGHT", -1, 1)
        d.bg = fill
        -- No border here: the boss creature render overflows the row, so a border
        -- would draw a black line across the model (fstack: BossesScrollBox.Creature).
    end
    if btn.text and btn.text.SetTextColor then SkinFontString(btn.text); btn.text:SetTextColor(1, 1, 1) end
    if btn.name and btn.name.SetTextColor then btn.name:SetTextColor(1, 1, 1) end
end
local function FlattenBossButtons(frame, depth)
    depth = depth or 0
    if not frame or depth > 8 or frame:IsForbidden() or not frame.GetChildren then return end
    for _, c in ipairs({ frame:GetChildren() }) do
        if c.creature and (c.text or c.name) and c.GetObjectType and c:GetObjectType() == "Button" then
            SkinBossButton(c)
        end
        FlattenBossButtons(c, depth + 1)
    end
end

-- Square out an instance-select button (EncounterInstanceButtonTemplate): drop
-- the UI-EJ-DungeonButton bevel, fill with the splash image inset 1px, flat
-- border. Keeps the yellow name.
local function SkinInstanceButton(btn)
    if not btn or btn:IsForbidden() then return end
    local d = GetFFD(btn)
    if d.instbtn then return end
    d.instbtn = true
    for _, g in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetDisabledTexture" }) do
        local fn = btn[g]; local t = fn and fn(btn); if t and t.SetAlpha then t:SetAlpha(0) end
    end
    if btn.bgImage and btn.bgImage.SetPoint then
        btn.bgImage:ClearAllPoints()
        btn.bgImage:SetPoint("TOPLEFT", 1, -1)
        btn.bgImage:SetPoint("BOTTOMRIGHT", -1, 1)
    end
    CreateBorder(btn)
    local hov = btn:CreateTexture(nil, "HIGHLIGHT")
    hov:SetColorTexture(Theme.accR, Theme.accG, Theme.accB, 0.18)
    hov:SetAllPoints(btn)
end
local function FlattenInstanceButtons(frame, depth)
    depth = depth or 0
    if not frame or depth > 8 or frame:IsForbidden() or not frame.GetChildren then return end
    for _, c in ipairs({ frame:GetChildren() }) do
        if c.bgImage and c.name and c.GetObjectType and c:GetObjectType() == "Button" then SkinInstanceButton(c) end
        FlattenInstanceButtons(c, depth + 1)
    end
end

-- Side icon tab (overview/loot/boss/model, EncounterTabTemplate): drop the
-- UI-EJ-Tab frame art, keep the glyph (.unselected/.selected), flat dark block,
-- and nudge the tab a touch right so it doesn't clip the content border.
local function SkinSideTab(tab)
    if not tab or tab:IsForbidden() then return end
    local d = GetFFD(tab)
    if d.sidetab then return end
    d.sidetab = true
    for _, g in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetDisabledTexture" }) do
        local fn = tab[g]; local t = fn and fn(tab); if t and t.SetAlpha then t:SetAlpha(0) end
    end
    local fill = tab:CreateTexture(nil, "BACKGROUND", nil, -2)
    fill:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, Theme.bgA)
    fill:SetAllPoints(tab)
    d.bg = fill
    CreateBorder(tab)
    local hov = tab:CreateTexture(nil, "HIGHLIGHT")
    hov:SetColorTexture(Theme.accR, Theme.accG, Theme.accB, 0.20)
    hov:SetAllPoints(tab)
end

-- Idempotently push the side tabs right so they sit clear of the content border
-- (store the original x once, then always set original + offset; no compounding).
local SIDE_TAB_NUDGE = 18   -- how far right to push the side tabs (tunable)
local function NudgeSideTab(tab)
    if not tab or tab:IsForbidden() then return end
    local p, rel, rp, x, y = tab:GetPoint()
    if not p or rel ~= tab:GetParent() then return end
    local d = GetFFD(tab)
    if d.origX == nil then d.origX = x or 0 end
    tab:SetPoint(p, rel, rp, d.origX + SIDE_TAB_NUDGE, y or 0)
end

-- The lore picture has a torn frame baked into the texture. Keep the image full
-- size + centered (no texcoord crop) and clip the baked frame off with a
-- rectangular mask inset from the edges. Per-side insets are tunable.
local LORE_INSET = { top = 35, bottom = 55, left = 50, right = 50 }
local function MaskLorePicture(e)
    local lb = e.instance and e.instance.loreBG
    if not lb then return end
    lb:SetAlpha(1)
    -- NB: do NOT touch loreBG's TexCoord -- Blizzard sets it to show the correct
    -- sub-region of the lore texture; overriding it broke the position.
    local d = GetFFD(lb)
    if d.lmask then return end
    d.lmask = true
    local m = e.instance:CreateMaskTexture()
    m:SetTexture("Interface\\Buttons\\WHITE8X8", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    m:SetPoint("TOPLEFT", lb, "TOPLEFT", LORE_INSET.left, -LORE_INSET.top)
    m:SetPoint("BOTTOMRIGHT", lb, "BOTTOMRIGHT", -LORE_INSET.right, LORE_INSET.bottom)
    lb:AddMaskTexture(m)
end

-- Loot row (EncounterItemTemplate): drop the parchment row art, flat dark block,
-- squared item icon, readable (light) slot/armor/boss subtext. Item name keeps
-- its quality colour.
local function SkinLootRow(btn)
    if not btn or btn:IsForbidden() then return end
    if btn.bossTexture and btn.bossTexture.SetAlpha then btn.bossTexture:SetAlpha(0) end
    if btn.bosslessTexture and btn.bosslessTexture.SetAlpha then btn.bosslessTexture:SetAlpha(0) end
    local d = GetFFD(btn)
    if not d.lootrow then
        d.lootrow = true
        local fill = btn:CreateTexture(nil, "BACKGROUND", nil, -3)
        fill:SetColorTexture(Theme.bgR + 0.015, Theme.bgG + 0.015, Theme.bgB + 0.015, Theme.bgA)
        fill:SetPoint("TOPLEFT", 1, -1); fill:SetPoint("BOTTOMRIGHT", -1, 1)
        d.bg = fill
        CreateBorder(btn)
        if btn.icon and btn.icon.SetTexCoord then
            btn.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            BorderRegion(btn, btn.icon)
        end
    end
    for _, k in ipairs({ "slot", "armorType", "boss" }) do
        local fs = btn[k]; if fs and fs.SetTextColor then fs:SetTextColor(0.82, 0.82, 0.82) end
    end
end
local function FlattenLootRows(frame, depth)
    depth = depth or 0
    if not frame or depth > 8 or frame:IsForbidden() or not frame.GetChildren then return end
    for _, c in ipairs({ frame:GetChildren() }) do
        if c.bossTexture and c.slot and c.GetObjectType and c:GetObjectType() == "Button" then SkinLootRow(c) end
        FlattenLootRows(c, depth + 1)
    end
end

-- Boss ability section header (EncounterInfoTemplate.button): drop the paper
-- header art, white the title. Identified by .expandedIcon + .title.
local EJ_ABILITY_HEADER_TEX = {
    "cLeftUp", "cRightUp", "cLeftDown", "cRightDown", "cMidUp", "cMidDown",
    "eLeftUp", "eRightUp", "eLeftDown", "eRightDown", "eMidUp", "eMidDown",
    "highlightLeft", "highlightRight", "highlightMid",
}
local function SkinAbilityHeaders(frame, depth)
    depth = depth or 0
    if not frame or depth > 9 or frame:IsForbidden() or not frame.GetChildren then return end
    for _, c in ipairs({ frame:GetChildren() }) do
        -- tan description boxes live on the section FRAME (UI-PaperOverlay sheet,
        -- so keyword matching misses them) -> strip by parentKey.
        if c.descriptionBG and c.descriptionBG.SetAlpha then c.descriptionBG:SetAlpha(0) end
        if c.descriptionBGBottom and c.descriptionBGBottom.SetAlpha then c.descriptionBGBottom:SetAlpha(0) end
        local b = c.button
        if b and b.expandedIcon and b.title then
            for _, k in ipairs(EJ_ABILITY_HEADER_TEX) do
                local t = b[k]; if t and t.SetAlpha then t:SetAlpha(0) end
            end
            local d = GetFFD(b)
            if not d.abilrow then
                d.abilrow = true
                local fill = b:CreateTexture(nil, "BACKGROUND", nil, -2)
                fill:SetColorTexture(Theme.bgR + 0.02, Theme.bgG + 0.02, Theme.bgB + 0.02, Theme.bgA)
                fill:SetPoint("TOPLEFT", 0, -1); fill:SetPoint("BOTTOMRIGHT", 0, 1)
                d.bg = fill
                CreateBorder(b)
            end
            if b.title.SetTextColor then b.title:SetTextColor(1, 1, 1) end
            if b.expandedIcon.SetTextColor then b.expandedIcon:SetTextColor(1, 1, 1) end
        end
        SkinAbilityHeaders(c, depth + 1)
    end
end

local _ejHook = false
local _ejJourneyHook = false
local function Skin_EncounterJournal()
    local f = _G.EncounterJournal
    if not f then return end
    SkinPanel(f)
    RemovePortrait(f)
    SkinCommonChrome(f, "EncounterJournal")
    HideNineSlice(f.NineSlice)
    if _G.EncounterJournalBg and _G.EncounterJournalBg.SetAlpha then _G.EncounterJournalBg:SetAlpha(0) end
    StripKeyedFrames(f, { "inset", "Inset" })

    -- NavBar (breadcrumb): drop its tiled inset border art + the arrow overlay,
    -- then flatten each crumb (home + navList) into a simple block.
    local nav = f.navBar
    local function RefreshNav()
        if not nav then return end
        for _, k in ipairs({ "InsetBorderBottomLeft", "InsetBorderBottomRight", "InsetBorderBottom",
                             "InsetBorderLeft", "InsetBorderRight" }) do
            local t = nav[k]; if t and t.SetAlpha then t:SetAlpha(0) end
        end
        local nd = GetFFD(nav)
        local navKeep = {}
        if nd.bg then navKeep[nd.bg] = true end   -- never strip our own bar
        StripTextures(nav, navKeep); Register(nav, true)
        if nav.overlay then
            StripTextures(nav.overlay)
            local nt = nav.overlay.GetNormalTexture and nav.overlay:GetNormalTexture()
            if nt and nt.SetAlpha then nt:SetAlpha(0) end
            Register(nav.overlay, true)
        end
        -- One clean dark bar + border spanning the navbar (no per-crumb borders).
        if not nd.bg then
            local bar = nav:CreateTexture(nil, "BACKGROUND", nil, -6)
            bar:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, Theme.bgA)
            bar:SetAllPoints(nav)
            nd.bg = bar
            CreateBorder(nav)
        end
        if nav.navList then
            for i = 1, #nav.navList do
                local b = nav.navList[i]
                if b then SkinNavButton(b) end
            end
        end
    end
    RefreshNav()

    -- Dropdowns + search box -> flat blocks.
    if f.LootJournalViewDropdown then SkinInput(f.LootJournalViewDropdown, true) end
    if f.searchBox then SkinInput(f.searchBox, false) end
    if f.instanceSelect and f.instanceSelect.ExpansionDropdown then SkinInput(f.instanceSelect.ExpansionDropdown, true) end
    if f.encounter and f.encounter.info and f.encounter.info.difficulty then
        SkinInput(f.encounter.info.difficulty, true)
    end
    if f.instanceSelect and f.instanceSelect.Title and f.instanceSelect.Title.SetTextColor then
        f.instanceSelect.Title:SetTextColor(1, 1, 1)
    end
    if f.instanceSelect then FlattenInstanceButtons(f.instanceSelect) end  -- square the dungeon/raid tiles

    -- Bottom navigation tabs -> flat blocks.
    for _, k in ipairs({ "JourneysTab", "MonthlyActivitiesTab", "suggestTab",
                         "dungeonsTab", "raidsTab", "LootJournalTab", "TutorialsTab" }) do
        local t = f[k]; if t then SkinTab(t) end
    end

    -- Suggested Content: white text + minimalist prev/next arrows.
    local function RefreshSuggest()
        local sf = f.suggestFrame
        if not sf then return end
        WhitenEJText(sf)
        local s1 = sf.Suggestion1
        if s1 then
            if s1.prevButton then FlattenPageButton(s1.prevButton, "<", 12) end
            if s1.nextButton then FlattenPageButton(s1.nextButton, ">", 12) end
        end
    end
    RefreshSuggest()

    -- Journeys / renown cards (pic 5) -> flat dark blocks.
    if f.JourneysFrame then FlattenJourneyCards(f.JourneysFrame) end

    -- Boss "book" detail -> ElvUI dark: strip the parchment page backgrounds,
    -- flatten the boss-list rows, white the text. (Re-run on navigation below.)
    -- Most parchment shares the UI-EncounterJournalTextures sheet, so target it
    -- by parentKey rather than file. The instance loreBG PICTURE is kept.
    local function RefreshDetail()
        local e = f.encounter
        if not e then return end
        if _G.EncounterJournalEncounterFrameInfoBG then _G.EncounterJournalEncounterFrameInfoBG:SetAlpha(0) end
        local info = e.info
        if info then
            for _, k in ipairs({ "leftShadow", "rightShadow", "titleBG" }) do
                local t = info[k]; if t and t.SetAlpha then t:SetAlpha(0) end
            end
            local lc = info.LootContainer
            if lc then
                for _, k in ipairs({ "bossTexture", "bosslessTexture" }) do
                    local t = lc[k]; if t and t.SetAlpha then t:SetAlpha(0) end
                end
            end
        end
        if e.instance then
            if e.instance.titleBG and e.instance.titleBG.SetAlpha then e.instance.titleBG:SetAlpha(0) end
            MaskLorePicture(e)   -- full centered scene, baked torn frame clipped by a rect mask
        end
        if info then
            for _, k in ipairs({ "overviewTab", "lootTab", "bossTab", "modelTab" }) do
                SkinSideTab(info[k]); NudgeSideTab(info[k])
            end
            if info.LootContainer then FlattenLootRows(info.LootContainer) end
            -- Overview scroll: hide the "OVERVIEW" header texture.
            if info.overviewScroll and info.overviewScroll.child and info.overviewScroll.child.header
               and info.overviewScroll.child.header.SetAlpha then
                info.overviewScroll.child.header:SetAlpha(0)
            end
        end
        SkinAbilityHeaders(e)
        StripEJArt(e)
        FlattenBossButtons(e)
        WhitenEJText(e)
    end
    RefreshDetail()

    -- Decorative art everywhere -> gone; flatten generic buttons + scrollbars.
    StripEJArt(f)
    FlattenButtonsIn(f)
    SkinScrollBarsIn(f)
    StripBgArt(f)

    -- Blizzard repaints/repopulates these on navigation -> re-apply. These hooks
    -- (esp. SetUpOverview / ToggleHeaders) fire MANY times per boss switch, so we
    -- DEBOUNCE: collapse every fire in a frame into a single scoped pass. Skipping
    -- the whole-frame StripEJArt here (RefreshDetail re-strips the detail subtree,
    -- which is all that changes) is what kills the freeze.
    if not _ejHook then
        _ejHook = true
        local pending = false
        local function refresh()
            pending = false
            RefreshDetail()
            RefreshNav()
            if f.instanceSelect then FlattenInstanceButtons(f.instanceSelect) end
            Restrip()
        end
        local function deferRefresh()
            -- Kill the biggest parchment synchronously (cheap) so it doesn't flash
            -- for a frame before the debounced pass runs.
            if _G.EncounterJournalEncounterFrameInfoBG then _G.EncounterJournalEncounterFrameInfoBG:SetAlpha(0) end
            if pending then return end
            pending = true
            if C_Timer then C_Timer.After(0, refresh) else pending = false; refresh() end
        end
        for _, fn in ipairs({ "EncounterJournal_DisplayInstance", "EncounterJournal_DisplayEncounter",
                              "EncounterJournal_SetUpOverview", "EncounterJournal_ToggleHeaders",
                              "EncounterJournal_SetTab", "EJ_ContentTab_Select", "NavBar_AddButton" }) do
            if type(_G[fn]) == "function" then hooksecurefunc(fn, deferRefresh) end
        end
        if type(_G.EJSuggestFrame_RefreshDisplay) == "function" then
            hooksecurefunc("EJSuggestFrame_RefreshDisplay", function() if C_Timer then C_Timer.After(0, RefreshSuggest) else RefreshSuggest() end end)
        end
    end
    -- Journeys list rebuilds via the frame's own Refresh -> hook the instance.
    if not _ejJourneyHook and f.JourneysFrame and f.JourneysFrame.Refresh then
        _ejJourneyHook = true
        hooksecurefunc(f.JourneysFrame, "Refresh", function(self)
            if C_Timer then C_Timer.After(0, function() FlattenJourneyCards(self) end) else FlattenJourneyCards(self) end
        end)
    end

    HookTabRepaint()
    HookShow(f, function() Skin_EncounterJournal(); Restrip() end)
end

-------------------------------------------------------------------------------
--  Catalyst / Item Interaction (Blizzard_ItemInteractionUI -> ItemInteractionFrame).
--  PortraitFrameTemplate (same family as Mail). We reskin ONLY the frame chrome
--  (dark panel, portrait removed, white-X close, flat action button) and leave
--  the in/out item slots stock -- the empty input slot's NormalAtlas is the green
--  "+" (itemupgrade_greenplusicon, set by ItemInteractionItemConversionInputSlot-
--  Mixin:RefreshIcon), so touching the slot textures would hide it.
-------------------------------------------------------------------------------
local function Skin_ItemInteraction()
    local f = _G.ItemInteractionFrame
    if not f then return end
    SkinPanel(f)
    RemovePortrait(f)                       -- removes the corner portrait icon
    SkinCommonChrome(f, "ItemInteractionFrame")
    HideNineSlice(f.NineSlice)
    if f.Bg and f.Bg.SetAlpha then f.Bg:SetAlpha(0) end
    if _G.ItemInteractionFrameBg and _G.ItemInteractionFrameBg.SetAlpha then _G.ItemInteractionFrameBg:SetAlpha(0) end
    StripKeyedFrames(f, { "Inset" })
    if f.Background and f.Background.SetAlpha then f.Background:SetAlpha(0) end
    if f.Description and f.Description.SetTextColor then f.Description:SetTextColor(1, 1, 1) end

    -- Bottom action button: flatten it + drop the framing border tiles. Slots
    -- (ItemSlot / conversion in+out) are intentionally left stock.
    local bf = f.ButtonFrame
    if bf then
        for _, k in ipairs({ "BlackBorder", "ButtonBorder", "ButtonBottomBorder" }) do
            local t = bf[k]; if t and t.SetAlpha then t:SetAlpha(0) end
        end
        if bf.ActionButton then SkinButton(bf.ActionButton) end
        if bf.MoneyFrameEdge then StripTextures(bf.MoneyFrameEdge); Register(bf.MoneyFrameEdge, true) end
    end
    HookShow(f, function() Skin_ItemInteraction(); Restrip() end)
end

-------------------------------------------------------------------------------
--  Gem / Socket frame (Blizzard_ItemSocketingUI -> ItemSocketingFrame).
--  ButtonFrameTemplate buried under a lot of parchment/gold chrome (all direct
--  texture regions, so SkinPanel's StripTextures clears them). We square the gem
--  sockets and flatten the Apply button. Verified against Blizzard_ItemSocketingUI.xml.
-------------------------------------------------------------------------------
local function SkinSocket(btn)
    if not btn or btn:IsForbidden() then return end
    local d = GetFFD(btn)
    if d.sock then return end
    d.sock = true
    -- Sweep ALL textures (keep the gem Icon): catches the filigrees -- including
    -- the template's orphaned one that the Socket# override leaves behind -- plus
    -- the background and bracket art.
    local keep = {}
    if btn.Icon then keep[btn.Icon] = true end
    StripTextures(btn, keep)
    if btn.BracketFrame then StripTextures(btn.BracketFrame) end
    local nt = btn.GetNormalTexture and btn:GetNormalTexture()
    if nt and nt.SetAlpha then nt:SetAlpha(0) end
    if btn.Icon and btn.Icon.SetTexCoord then
        btn.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        BorderRegion(btn, btn.Icon)
    end
end
local function Skin_ItemSocketing()
    local f = _G.ItemSocketingFrame
    if not f then return end
    SkinPanel(f)
    RemovePortrait(f)
    SkinCommonChrome(f, "ItemSocketingFrame")
    HideNineSlice(f.NineSlice)
    if _G.ItemSocketingFrameBg and _G.ItemSocketingFrameBg.SetAlpha then _G.ItemSocketingFrameBg:SetAlpha(0) end
    StripKeyedFrames(f, { "Inset" })
    StripBgArt(f)
    StripArtIn(f)
    local sc = f.SocketingContainer
    if sc then
        for _, k in ipairs({ "Socket1", "Socket2", "Socket3" }) do SkinSocket(sc[k]) end
        if sc.ApplySocketsButton then SkinButton(sc.ApplySocketsButton) end
    end
    -- Scroll bar (ScrollFrameTemplate -> MinimalScrollBar).
    SkinScrollBarsIn(f)
    if f.ScrollFrame and f.ScrollFrame.ScrollBar then SkinScrollBar(f.ScrollFrame.ScrollBar) end
    if _G.ItemSocketingScrollFrameScrollBar then SkinScrollBar(_G.ItemSocketingScrollFrameScrollBar) end
    HookShow(f, function() Skin_ItemSocketing(); Restrip() end)
end

-------------------------------------------------------------------------------
--  Map & Quest Log (Blizzard_WorldMap -> WorldMapFrame + QuestMapFrame).
--  WorldMapFrame is a MapCanvas frame: strip ONLY the ornate BorderFrame chrome
--  and flatten the quest-log side panel -- never touch the map canvas itself.
-------------------------------------------------------------------------------
local function Skin_WorldMap()
    local f = _G.WorldMapFrame
    if not f then return end

    -- Ornate gold border -> flat 1px border. The canvas underneath is untouched.
    local bf = f.BorderFrame
    if bf then
        StripTextures(bf)
        StripBgArt(bf)
        if bf.NineSlice then StripTextures(bf.NineSlice) end
        Register(bf, true)
        local d = GetFFD(bf)
        if not d.border then CreateBorder(bf); d.border = true end
    end
    local cb = (bf and bf.CloseButton) or f.CloseButton
    if cb then SkinCloseButton(cb) end

    -- Quest log side panel: flat dark, parchment removed, content kept.
    local q = _G.QuestMapFrame
    if q then
        StripTextures(q)
        StripBgArt(q)
        if q.DetailsFrame then StripTextures(q.DetailsFrame); StripBgArt(q.DetailsFrame) end
        if _G.QuestScrollFrame then StripTextures(_G.QuestScrollFrame); StripBgArt(_G.QuestScrollFrame) end
        local d = GetFFD(q)
        if not d.bg then
            local bg = q:CreateTexture(nil, "BACKGROUND", nil, -7)
            bg:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, Theme.bgA)
            bg:SetAllPoints(q)
            d.bg = bg
        end
        FlattenButtonsIn(q)
        SkinScrollBarsIn(q)
    end

    HookShow(f, function() Skin_WorldMap(); Restrip() end)
end

-------------------------------------------------------------------------------
--  Micro menu + bags (ElvUI flatten). Verified against Blizzard's
--  Blizzard_UIPanels_Game/ContainerFrame.lua: containers live in
--  ContainerFrameContainer.ContainerFrames[1..NUM_CONTAINER_FRAMES] plus
--  ContainerFrameCombinedBags; every container is (re)built through the global
--  ContainerFrame_GenerateFrame, and item buttons are walked via
--  frame:EnumerateValidItems(). Micro-button globals (CharacterMicroButton, ...)
--  and the global UpdateMicroButtons refresher are long-stable. Micro-button
--  internals vary by build, so those are touched defensively (existence-checked,
--  never the icon) -- worst case a no-op, never a broken button.
-------------------------------------------------------------------------------
local MICRO_BUTTONS = {
    "CharacterMicroButton", "ProfessionMicroButton", "PlayerSpellsMicroButton",
    "AchievementMicroButton", "QuestLogMicroButton", "GuildMicroButton",
    "LFDMicroButton", "CollectionsMicroButton", "EJMicroButton",
    "StoreMicroButton", "MainMenuMicroButton", "HelpMicroButton",
    "HousingMicroButton",
}
-- Decorative plates behind the glyph (UI-HUD-MicroMenu-ButtonBG-*) + flash/shadow.
local MICRO_DECO  = { "Background", "PushedBackground", "FlashBorder", "Shadow", "PushedShadow", "Border", "Backdrop" }
local MICRO_TRIM  = 0.08   -- atlas edge crop to drop the HUD bevel ring (0 = none; raise for a tighter glyph)
local MICRO_INSET = 1      -- glyph inset inside the flat box (icon fills the box, so the backdrop barely shows)
local MICRO_GAP   = 2      -- inset of the box itself -> visual gap between neighbouring buttons
local MICRO_BG_A  = 0.45   -- backdrop opacity behind the glyph (kept light so icons read brightly)

local function TrimMicroTex(tex, box)
    if not tex or not tex.SetTexCoord then return end
    if tex.SetDrawLayer then tex:SetDrawLayer("ARTWORK") end   -- keep the glyph ABOVE our backdrop
    if MICRO_TRIM > 0 then tex:SetTexCoord(MICRO_TRIM, 1 - MICRO_TRIM, MICRO_TRIM, 1 - MICRO_TRIM) end
    tex:ClearAllPoints()
    if box then
        tex:SetPoint("TOPLEFT", box, "TOPLEFT", MICRO_INSET, -MICRO_INSET)
        tex:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -MICRO_INSET, MICRO_INSET)
    else
        tex:SetPoint("TOPLEFT", MICRO_INSET, -MICRO_INSET)
        tex:SetPoint("BOTTOMRIGHT", -MICRO_INSET, MICRO_INSET)
    end
end

-- The glyph IS the button's Normal/Pushed/Disabled atlas, so we never hide it --
-- we drop the raised plate, crop the bevel ring off the glyph, and frame it as a
-- flat square. pcall-wrapped so an odd button can never abort the whole module.
local function SkinMicroButton(btn)
    if not btn or btn:IsForbidden() then return end
    pcall(function()
        for _, k in ipairs(MICRO_DECO) do
            local r = btn[k]; if r and r.SetAlpha then r:SetAlpha(0) end
        end
        local d = GetFFD(btn)
        if not d.box then
            local box = CreateFrame("Frame", nil, btn)
            box:SetPoint("TOPLEFT", MICRO_GAP, -MICRO_GAP)
            box:SetPoint("BOTTOMRIGHT", -MICRO_GAP, MICRO_GAP)
            -- backdrop goes on the BUTTON at a low layer so the glyph sits ON TOP
            -- of it (a child-frame backdrop renders above the icon -> "very dark").
            local bg = btn:CreateTexture(nil, "BACKGROUND", nil, -8)
            bg:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, MICRO_BG_A)
            bg:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
            bg:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", 0, 0)
            CreateBorder(box)
            d.box, d.bg = box, bg
            local hl = btn.GetHighlightTexture and btn:GetHighlightTexture()
            if hl and hl.SetColorTexture then
                hl:SetColorTexture(Theme.accR, Theme.accG, Theme.accB, 0.20)
                if hl.SetTexCoord then hl:SetTexCoord(0, 1, 0, 1) end
                hl:ClearAllPoints()
                hl:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
                hl:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", 0, 0)
            end
        end
        -- glyph IS the Normal/Pushed/Disabled atlas: crop the bevel + inset into the box
        if btn.GetNormalTexture   then TrimMicroTex(btn:GetNormalTexture(), d.box) end
        if btn.GetPushedTexture   then TrimMicroTex(btn:GetPushedTexture(), d.box) end
        if btn.GetDisabledTexture then TrimMicroTex(btn:GetDisabledTexture(), d.box) end
        if btn.Portrait           then TrimMicroTex(btn.Portrait, d.box) end   -- Character button
    end)
end

local _microHook = false
local function Skin_MicroMenu()
    for _, name in ipairs(MICRO_BUTTONS) do SkinMicroButton(_G[name]) end
    if not _microHook and _G.UpdateMicroButtons then
        _microHook = true
        hooksecurefunc("UpdateMicroButtons", function()
            if InCombatLockdown() then return end   -- don't modify secure buttons mid-combat
            for _, name in ipairs(MICRO_BUTTONS) do SkinMicroButton(_G[name]) end
        end)
    end
end

-- One bag slot: drop the empty-slot bevel (NormalTexture), square + inset the
-- icon, and frame it with a flat backdrop + 1px border.
local function SkinBagSlot(btn)
    if not btn or btn:IsForbidden() then return end
    local d = GetFFD(btn)
    if not d.slotSkinned then
        d.slotSkinned = true
        local bg = btn:CreateTexture(nil, "BACKGROUND", nil, -1)
        bg:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, Theme.bgA)
        bg:SetPoint("TOPLEFT", 1, -1); bg:SetPoint("BOTTOMRIGHT", -1, 1)
        d.bg = bg
        CreateBorder(btn)
    end
    local nt = btn.GetNormalTexture and btn:GetNormalTexture()
    if nt and nt.SetAlpha then nt:SetAlpha(0) end           -- empty-slot art -> gone
    local icon = btn.icon
    if not icon and btn.GetName and btn:GetName() then icon = _G[btn:GetName().."IconTexture"] end
    if icon and icon.SetTexCoord then
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        icon:ClearAllPoints()
        icon:SetPoint("TOPLEFT", 1, -1); icon:SetPoint("BOTTOMRIGHT", -1, 1)
    end
end

local function SkinBagItems(frame)
    if not frame or not frame.EnumerateValidItems then return end
    pcall(function()
        for _, b in frame:EnumerateValidItems() do SkinBagSlot(b) end
    end)
end

local function SkinOneContainer(frame)
    if not frame or frame:IsForbidden() then return end
    local d = GetFFD(frame)
    if not d.contSkinned then
        d.contSkinned = true
        pcall(SkinPanel, frame)
        pcall(RemovePortrait, frame)
        if frame.UpdateItems then
            hooksecurefunc(frame, "UpdateItems", function(self) SkinBagItems(self) end)
        end
    end
    SkinBagItems(frame)
end

-- The bag *bar* buttons next to the micro menu (backpack + bag slots). These are
-- ItemButtons, so we square them the same way: drop the slot bevel, crop + inset
-- the bag icon into a flat box with a gap so they don't clip together.
local BAG_BAR_BUTTONS = {
    "MainMenuBarBackpackButton", "CharacterReagentBag0Slot",
    "CharacterBag0Slot", "CharacterBag1Slot", "CharacterBag2Slot", "CharacterBag3Slot",
}
local function SkinBagBarButton(btn)
    if not btn or btn:IsForbidden() then return end
    pcall(function()
        local d = GetFFD(btn)
        if not d.box then
            local box = CreateFrame("Frame", nil, btn)
            box:SetPoint("TOPLEFT", MICRO_GAP, -MICRO_GAP)
            box:SetPoint("BOTTOMRIGHT", -MICRO_GAP, MICRO_GAP)
            local bg = btn:CreateTexture(nil, "BACKGROUND", nil, -8)   -- on the BUTTON, below the icon
            bg:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, MICRO_BG_A)
            bg:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
            bg:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", 0, 0)
            CreateBorder(box)
            d.box, d.bg = box, bg
        end
        local function squareInto(tex)
            if not (tex and tex.SetTexCoord) then return end
            if tex.SetDrawLayer then tex:SetDrawLayer("ARTWORK") end
            tex:SetTexCoord(0.10, 0.90, 0.10, 0.90)
            tex:ClearAllPoints()
            tex:SetPoint("TOPLEFT", d.box, "TOPLEFT", MICRO_INSET, -MICRO_INSET)
            tex:SetPoint("BOTTOMRIGHT", d.box, "BOTTOMRIGHT", -MICRO_INSET, MICRO_INSET)
        end
        local name = btn.GetName and btn:GetName()
        local nt = btn.GetNormalTexture and btn:GetNormalTexture()
        if name == "MainMenuBarBackpackButton" then
            -- the backpack's icon IS its NormalTexture -> square it, never hide it
            squareInto(nt)
        else
            if nt and nt.SetAlpha then nt:SetAlpha(0) end           -- slot bevel -> gone
            local icon = btn.icon or (name and _G[name .. "IconTexture"])
            squareInto(icon)
        end
    end)
end
local function Skin_BagBar()
    for _, n in ipairs(BAG_BAR_BUTTONS) do SkinBagBarButton(_G[n]) end
end

local _bagHook = false
local function Skin_Bags()
    Skin_BagBar()
    local n = _G.NUM_CONTAINER_FRAMES or 13
    local cc = _G.ContainerFrameContainer
    if cc and cc.ContainerFrames then
        for i = 1, n do local f = cc.ContainerFrames[i]; if f then SkinOneContainer(f) end end
    end
    for i = 1, n do local f = _G["ContainerFrame"..i]; if f then SkinOneContainer(f) end end
    if _G.ContainerFrameCombinedBags then SkinOneContainer(_G.ContainerFrameCombinedBags) end
    if not _bagHook and _G.ContainerFrame_GenerateFrame then
        _bagHook = true
        hooksecurefunc("ContainerFrame_GenerateFrame", function(frame) SkinOneContainer(frame); Skin_BagBar() end)
    end
end

-- Skin each half independently: a hiccup in the micro menu must never stop the
-- bags from skinning (that was the "bags untouched" bug -- the two ran in series).
local function Skin_MicroBags()
    pcall(Skin_MicroMenu)
    pcall(Skin_Bags)
end

-------------------------------------------------------------------------------
--  Enable state (per module) + reload prompt
-------------------------------------------------------------------------------
local DEFAULT_MODULES = {
    groupFinder = true, calendar = true, achievements = true,
    collections = true, playerSpells = true, lfgFilter = true, microBags = true,
    professions = true, guild = true, mail = true, catalyst = true,
    encounterJournal = true, socket = true, worldMap = true,
    -- feature flags (not reskin modules; gate behaviour, no apply fn)
    specQueueIcon = true, tabAccentEUI = false, tabOutline = true,
    regionTags = true, applicantSort = true, oneClickSignup = true,
}
local function InitDB()
    EUIReskinsDB = EUIReskinsDB or {}
    local db = EUIReskinsDB
    if db.modules == nil then
        db.modules = {}
        if db.enabled ~= nil then db.modules.groupFinder = db.enabled end  -- migrate old flag
    end
    for k, v in pairs(DEFAULT_MODULES) do
        if db.modules[k] == nil then db.modules[k] = v end
    end
end
local function IsModuleEnabled(key)
    local db = EUIReskinsDB
    return not (db and db.modules and db.modules[key] == false)
end

local function PromptReload(msg)
    msg = msg or "This change requires a UI reload to take effect."
    if EllesmereUI and EllesmereUI.ShowConfirmPopup then
        EllesmereUI:ShowConfirmPopup({
            title = "EUI Reskins", message = msg,
            confirmText = "Reload UI", cancelText = "Later", onConfirm = ReloadUI,
        })
        return
    end
    if not StaticPopupDialogs["EUIGFS_RELOAD"] then
        StaticPopupDialogs["EUIGFS_RELOAD"] = {
            text = "EUI Reskins:\n%s",
            button1 = RELOADUI or "Reload UI", button2 = CANCEL or "Cancel",
            OnAccept = function() ReloadUI() end,
            timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
        }
    end
    StaticPopup_Show("EUIGFS_RELOAD", msg)
end

-- Settings panel, minimap button, and slash commands live in the
-- "Standalone options UI" section appended at the end of this file.

-------------------------------------------------------------------------------
--  Load orchestration: one entry per module, each gated by its own toggle and
--  triggered when its Blizzard addon loads (most are load-on-demand).
-------------------------------------------------------------------------------
local MODULES = {
    groupFinder  = { addons = { Blizzard_GroupFinder = true, Blizzard_ChallengesUI = true },
                     apply = function() RefreshGroupFinder(); InstallHooks() end },
    calendar     = { addons = { Blizzard_Calendar = true },      apply = function() Skin_Calendar();     Restrip() end },
    achievements = { addons = { Blizzard_AchievementUI = true }, apply = function() Skin_Achievements(); Restrip() end },
    collections  = { addons = { Blizzard_Collections = true },   apply = function() Skin_Collections();  Restrip() end },
    playerSpells = { addons = { Blizzard_PlayerSpells = true },  apply = function() Skin_PlayerSpells(); Restrip() end },
    microBags    = { addons = {},                                apply = function() Skin_MicroBags();    Restrip() end },
    professions  = { addons = { Blizzard_ProfessionsBook = true }, apply = function() Skin_Professions(); Restrip() end },
    guild        = { addons = { Blizzard_Communities = true },    apply = function() Skin_Guild();        Restrip() end },
    mail         = { addons = { Blizzard_MailFrame = true },       apply = function() Skin_Mail();         Restrip() end },
    catalyst     = { addons = { Blizzard_ItemInteractionUI = true }, apply = function() Skin_ItemInteraction(); Restrip() end },
    encounterJournal = { addons = { Blizzard_EncounterJournal = true }, apply = function() Skin_EncounterJournal(); Restrip() end },
    socket       = { addons = { Blizzard_ItemSocketingUI = true }, apply = function() Skin_ItemSocketing();  Restrip() end },
    -- worldMap reskin disabled for now (revisit with more usage):
    -- worldMap   = { addons = { Blizzard_WorldMap = true },       apply = function() Skin_WorldMap();     Restrip() end },
}

local function TryApply(key)
    if not IsModuleEnabled(key) then return end
    local m = MODULES[key]; if not m then return end
    if not Theme.bgR then ResolveTheme() end
    m.apply()
end

local _hooksInstalled = false
InstallHooks = function()
    if _hooksInstalled or not PVEFrame then return end
    _hooksInstalled = true
    hooksecurefunc(PVEFrame, "Show", RefreshGroupFinder)
    if PVEFrame_ShowFrame then hooksecurefunc("PVEFrame_ShowFrame", RefreshGroupFinder) end
    if PVEFrame_TabOnClick then hooksecurefunc("PVEFrame_TabOnClick", RefreshGroupFinder) end
    if GroupFinderFrame_SelectGroupButton then hooksecurefunc("GroupFinderFrame_SelectGroupButton", Restrip) end
    if GroupFinderFrameGroupButton_OnClick then hooksecurefunc("GroupFinderFrameGroupButton_OnClick", Restrip) end
    if LFGListCategorySelectionButton_OnClick then hooksecurefunc("LFGListCategorySelectionButton_OnClick", Restrip) end
    -- Reward "questpaper" backgrounds: Blizzard re-applies these via
    -- LFGRewardsFrame_UpdateFrame(parent, dungeonID, background) every time the
    -- LFD / Raid Finder / Scenario reward panel updates (on show, raid change,
    -- role toggle), which is why a one-shot SetAlpha(0) didn't stick. Hook the
    -- updater and alpha-out whatever background it just textured.
    if LFGRewardsFrame_UpdateFrame then
        hooksecurefunc("LFGRewardsFrame_UpdateFrame", function(_, _, background)
            if background and background.SetAlpha then background:SetAlpha(0) end
        end)
    end
    -- Raid Finder also has a red->orange gradient panel behind the role row
    -- (RaidFinderFrameRoleBackground). Re-hide it (and the questpaper) on every
    -- RF rewards/role update so it matches the plain Dungeon Finder role row.
    if RaidFinderQueueFrameRewards_UpdateFrame then
        hooksecurefunc("RaidFinderQueueFrameRewards_UpdateFrame", function()
            for _, n in ipairs({ "RaidFinderFrameRoleBackground", "RaidFinderQueueFrameBackground" }) do
                local t = _G[n]; if t and t.SetAlpha then t:SetAlpha(0) end
            end
        end)
    end
end

-------------------------------------------------------------------------------
--  Standalone options UI: a self-contained settings panel (one toggle switch
--  per module), a draggable minimap button, and slash commands. Replaces the
--  old EllesmereUI settings-panel injection. Reuses this file's Theme +
--  CreateBorder so it matches the reskin aesthetic. These frames are NOT
--  Register()'d for Restrip, so our own logo/divider textures survive.
-------------------------------------------------------------------------------
local MODULE_SECTIONS = {
    { title = "Major Reskins", items = {
        { key = "groupFinder",  text = "Group Finder",        desc = "PVEFrame: Dungeon Finder, Premade Groups, Raid Finder, and the M+ panel." },
        { key = "collections",  text = "Collections",         desc = "Mounts, pets, toys, heirlooms, appearances." },
        { key = "playerSpells", text = "Talents & Spellbook", desc = "The Player Spells frame: talents and the spellbook." },
        { key = "encounterJournal", text = "Adventure Guide", desc = "The Encounter Journal: instance select, boss detail, loot, and nav tabs." },
        { key = "professions",  text = "Professions",         desc = "The Professions overview window." },
        { key = "guild",        text = "Guild & Communities", desc = "The Guild & Communities frame." },
        { key = "microBags",    text = "Micro Menu & Bags",   desc = "Flattens the micro-menu buttons and the bag frames + item slots, ElvUI-style." },
    } },
    { title = "Minor Reskins", items = {
        { key = "calendar",     text = "Calendar",            desc = "The Calendar frame." },
        { key = "achievements", text = "Achievements",        desc = "The Achievement frame, header box, and search." },
        { key = "mail",         text = "Mail",                desc = "The Inbox, Send Mail, and Open Mail frames." },
        { key = "catalyst",     text = "Catalyst",            desc = "The Item Interaction frame (catalyst / item conversion)." },
        { key = "socket",       text = "Gem / Socket",        desc = "The Item Socketing (gem) frame." },
        -- worldMap reskin disabled for now (revisit with more usage):
        -- { key = "worldMap",     text = "Map & Quest Log",     desc = "The World Map border and the quest log side panel." },
    } },
    { title = "Additional Features", items = {
        { key = "lfgFilter",    text = "LFG Filter",          desc = "Premade Group Finder filter panel: Mythic+ dungeon + raid filters, quick category jumps, and List Key." },
        { key = "regionTags",   text = "Region Tags",         desc = "Prefix group-leader and applicant names with a coloured server-region tag (OCE / US / MEX / BR). Needs LFG Filter on." },
        { key = "applicantSort", text = "Sort Applicants",    desc = "Sort the Premade Groups applicant list by overall M+ rating, highest first. Mythic+ listings only. Needs LFG Filter on." },
        { key = "oneClickSignup", text = "One-Click Sign Up", desc = "Selecting a Mythic+ search result applies to it immediately with your current role. Needs LFG Filter on." },
        { key = "specQueueIcon", text = "Spec Queue Icon",    desc = "Show applicants' spec icons instead of role icons in the Premade Groups applicant list." },
        { key = "minimapBtn",   text = "Minimap Button",      desc = "Show the EUI Reskins minimap button. Turn off to remove it." },
        -- Tab underline + EUI accent temporarily disabled (commented out per request).
        -- { key = "tabOutline",   text = "Tab Outline",         desc = "Show a coloured outline on the selected tab." },
        -- { key = "tabAccentEUI", text = "Tab Accent: EUI Color", desc = "Match the selected-tab outline to EllesmereUI's accent colour. Only has an effect if EllesmereUI is installed." },
    } },
}

local function SetModuleEnabled(key, v)
    InitDB()
    EUIReskinsDB.modules[key] = v and true or false
end

local LOGO = "Interface\\AddOns\\EUIReskins\\media\\eui-logo.tga"

-- Accent toggle switch: a track with a knob that slides to the right when on.
local function CreateSwitch(parent, getFn, setFn)
    local W, H = 42, 18
    local sw = CreateFrame("Button", nil, parent)
    sw:SetSize(W, H)
    local track = sw:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints(sw)
    CreateAccentBorder(sw, { 0, 0, 0 }, 1)   -- anchored (PP snapping is funky on a tiny frame)
    local knob = sw:CreateTexture(nil, "ARTWORK")
    knob:SetSize(H - 6, H - 6)
    function sw:Refresh()
        if getFn() then
            track:SetColorTexture(Theme.accR, Theme.accG, Theme.accB, 0.55)
            knob:ClearAllPoints(); knob:SetPoint("RIGHT", sw, "RIGHT", -3, 0)
            knob:SetColorTexture(1, 1, 1, 1)
        else
            track:SetColorTexture(0.18, 0.18, 0.18, 1)
            knob:ClearAllPoints(); knob:SetPoint("LEFT", sw, "LEFT", 3, 0)
            knob:SetColorTexture(0.62, 0.62, 0.62, 1)
        end
    end
    sw:SetScript("OnClick", function() setFn(not getFn()); sw:Refresh() end)
    sw:Refresh()
    return sw
end

local minimapButton   -- forward-declared (assigned in CreateMinimapButton) so the options panel can toggle it
local optionsPanel
local function BuildOptionsPanel()
    if optionsPanel then return optionsPanel end
    if not Theme.bgR then ResolveTheme() end
    local ROW_H, PAD, TITLE_H, SEC_H = 36, 14, 42, 26
    local COL_W, LEFT_M = 232, 14
    local nSecs = #MODULE_SECTIONS
    local maxItems = 0
    for _, s in ipairs(MODULE_SECTIONS) do if #s.items > maxItems then maxItems = #s.items end end
    local f = CreateFrame("Frame", "EUIReskinsOptions", UIParent)
    f:SetSize(LEFT_M * 2 + nSecs * COL_W, TITLE_H + PAD + SEC_H + (maxItems * ROW_H) + 40)
    f:SetPoint("CENTER")
    f:SetFrameStrata("HIGH")
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetClampedToScreen(true)
    f:Hide()

    -- Backdrop + border (inline, so Restrip never touches this frame).
    local bg = f:CreateTexture(nil, "BACKGROUND", nil, -7)
    bg:SetColorTexture(Theme.bgR, Theme.bgG, Theme.bgB, 0.95)
    bg:SetAllPoints(f)
    CreateBorder(f)

    local icon = f:CreateTexture(nil, "ARTWORK")
    icon:SetSize(26, 26); icon:SetPoint("TOPLEFT", 12, -8); icon:SetTexture(LOGO)

    local title = f:CreateFontString(nil, "OVERLAY")
    title:SetFont(Theme.fontPath, 15, "OUTLINE")
    title:SetPoint("LEFT", icon, "RIGHT", 8, 0)
    title:SetText("EUI Reskins"); title:SetTextColor(Theme.accR, Theme.accG, Theme.accB)

    local close = CreateFrame("Button", nil, f)
    close:SetSize(24, 24); close:SetPoint("TOPRIGHT", -8, -8)
    local cfs = close:CreateFontString(nil, "OVERLAY")
    cfs:SetFont(Theme.fontPath, 16, "OUTLINE"); cfs:SetPoint("CENTER"); cfs:SetText("X")
    cfs:SetTextColor(0.9, 0.9, 0.9)
    close:SetScript("OnClick", function() f:Hide() end)
    close:SetScript("OnEnter", function() cfs:SetTextColor(Theme.accR, Theme.accG, Theme.accB) end)
    close:SetScript("OnLeave", function() cfs:SetTextColor(0.9, 0.9, 0.9) end)

    local div = f:CreateTexture(nil, "ARTWORK")
    div:SetColorTexture(Theme.brdR, Theme.brdG, Theme.brdB, Theme.brdA)
    div:SetPoint("TOPLEFT", 10, -TITLE_H); div:SetPoint("TOPRIGHT", -10, -TITLE_H); div:SetHeight(1)

    f._switches = {}
    local topY = -TITLE_H - PAD
    for ci, section in ipairs(MODULE_SECTIONS) do
        local colX = LEFT_M + (ci - 1) * COL_W
        local y = topY
        -- vertical divider on the left of every column after the first
        if ci > 1 then
            local vd = f:CreateTexture(nil, "ARTWORK")
            vd:SetColorTexture(Theme.brdR, Theme.brdG, Theme.brdB, Theme.brdA)
            vd:SetPoint("TOP", f, "TOPLEFT", colX - 1, topY + 2)
            vd:SetPoint("BOTTOM", f, "BOTTOMLEFT", colX - 1, 24)
            vd:SetWidth(1)
        end
        local hdr = f:CreateFontString(nil, "OVERLAY")
        hdr:SetFont(Theme.fontPath, 12, "OUTLINE")
        hdr:SetPoint("TOPLEFT", colX + 6, y - 2)
        hdr:SetText(section.title:upper())
        hdr:SetTextColor(Theme.accR, Theme.accG, Theme.accB)
        y = y - SEC_H
        for _, m in ipairs(section.items) do
            local label = f:CreateFontString(nil, "OVERLAY")
            label:SetFont(Theme.fontPath, 13, Theme.fontFlag)
            label:SetPoint("TOPLEFT", colX + 8, y - 4)
            label:SetWidth(COL_W - 66); label:SetJustifyH("LEFT")
            label:SetText(m.text); label:SetTextColor(0.92, 0.92, 0.92)

            local getFn, setFn
            if m.key == "minimapBtn" then
                getFn = function() return not (EUIReskinsDB and EUIReskinsDB.minimap and EUIReskinsDB.minimap.hide) end
                setFn = function(v)
                    InitDB(); EUIReskinsDB.minimap = EUIReskinsDB.minimap or {}
                    EUIReskinsDB.minimap.hide = not v
                    if minimapButton then minimapButton:SetShown(v) end   -- applies live
                end
            else
                getFn = function() return IsModuleEnabled(m.key) end
                setFn = function(v)
                    SetModuleEnabled(m.key, v)
                    if m.key == "tabAccentEUI" or m.key == "tabOutline" then
                        RecolorAllTabs()   -- applies live, no reload
                    else
                        PromptReload(("%s the %s now?"):format(v and "Enable" or "Disable", m.text))
                    end
                end
            end
            local sw = CreateSwitch(f, getFn, setFn)
            -- Switch at the right edge of this column, centred on the label row.
            sw:SetPoint("RIGHT", f, "TOPLEFT", colX + COL_W - 12, y - 11)
            sw:SetScript("OnEnter", function()
                GameTooltip:SetOwner(sw, "ANCHOR_RIGHT")
                GameTooltip:AddLine(m.text, 1, 1, 1)
                GameTooltip:AddLine(m.desc, 0.8, 0.8, 0.8, true)
                if m.key ~= "tabAccentEUI" and m.key ~= "tabOutline" and m.key ~= "minimapBtn" then
                    GameTooltip:AddLine("Requires /reload to apply.", Theme.accR, Theme.accG, Theme.accB)
                end
                GameTooltip:Show()
            end)
            sw:SetScript("OnLeave", function() GameTooltip:Hide() end)
            f._switches[#f._switches + 1] = sw
            y = y - ROW_H
        end
    end

    local note = f:CreateFontString(nil, "OVERLAY")
    note:SetFont(Theme.fontPath, 11, Theme.fontFlag)
    note:SetPoint("BOTTOM", 0, 12); note:SetText("Toggles apply after a UI reload.")
    note:SetTextColor(0.55, 0.55, 0.55)

    tinsert(UISpecialFrames, "EUIReskinsOptions")  -- closes on Escape
    optionsPanel = f
    return f
end

local function ToggleOptions()
    local f = BuildOptionsPanel()
    if f:IsShown() then f:Hide(); return end
    for _, sw in ipairs(f._switches) do sw:Refresh() end  -- re-sync to DB
    f:Show()
end

-- Minimap button (self-contained; no LibDBIcon). Drag to move around the ring.
-- (minimapButton is forward-declared above so the options panel can toggle it.)
local function UpdateMinimapPosition()
    if not minimapButton then return end
    local angle = math.rad((EUIReskinsDB.minimap and EUIReskinsDB.minimap.angle) or 200)
    local r = 80
    minimapButton:ClearAllPoints()
    minimapButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * r, math.sin(angle) * r)
end

local function CreateMinimapButton()
    if minimapButton or not Minimap then return end
    InitDB()
    EUIReskinsDB.minimap = EUIReskinsDB.minimap or { angle = 200, hide = false }

    local b = CreateFrame("Button", "EUIReskinsMinimapButton", Minimap)
    b:SetSize(31, 31); b:SetFrameStrata("MEDIUM"); b:SetFrameLevel(8)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:RegisterForDrag("LeftButton"); b:SetMovable(true)

    local icon = b:CreateTexture(nil, "BACKGROUND")
    icon:SetSize(18, 18); icon:SetPoint("TOPLEFT", 7, -6)
    icon:SetTexture(LOGO); icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    local mask = b:CreateMaskTexture()
    mask:SetAllPoints(icon)
    mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    icon:AddMaskTexture(mask)

    local ring = b:CreateTexture(nil, "OVERLAY")
    ring:SetSize(53, 53); ring:SetPoint("TOPLEFT")
    ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    b:SetScript("OnClick", function() ToggleOptions() end)
    b:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local scale = Minimap:GetEffectiveScale()
            local px, py = GetCursorPosition()
            px, py = px / scale, py / scale
            EUIReskinsDB.minimap.angle = math.deg(math.atan2(py - my, px - mx))
            UpdateMinimapPosition()
        end)
    end)
    b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("EUI Reskins", 1, 1, 1)
        GameTooltip:AddLine("|cffffffffLeft-click|r open settings", 0.8, 0.8, 0.8)
        GameTooltip:AddLine("|cffffffffDrag|r move this button", 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)

    minimapButton = b
    UpdateMinimapPosition()
    if EUIReskinsDB.minimap.hide then b:Hide() end
end

SLASH_EUIRESKINS1 = "/euireskins"
SLASH_EUIRESKINS2 = "/euir"
SLASH_EUIRESKINS3 = "/euiskin"
SlashCmdList["EUIRESKINS"] = function(msg)
    msg = (msg or ""):lower():gsub("%s+", "")
    if msg == "minimap" then
        InitDB(); EUIReskinsDB.minimap = EUIReskinsDB.minimap or {}
        EUIReskinsDB.minimap.hide = not EUIReskinsDB.minimap.hide
        if minimapButton then minimapButton:SetShown(not EUIReskinsDB.minimap.hide) end
        print("|cff0cd29fEUI Reskins|r minimap button " .. (EUIReskinsDB.minimap.hide and "hidden" or "shown") .. ".")
    else
        ToggleOptions()
    end
end

local uiBoot = CreateFrame("Frame")
uiBoot:RegisterEvent("PLAYER_LOGIN")
uiBoot:SetScript("OnEvent", function()
    InitDB()
    if not Theme.bgR then ResolveTheme() end
    CreateMinimapButton()
end)

local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:RegisterEvent("ADDON_LOADED")
boot:SetScript("OnEvent", function(_, event, name)
    if event == "ADDON_LOADED" and name == ADDON_NAME then
        InitDB(); return
    end
    if event == "PLAYER_LOGIN" then
        InitDB(); ResolveTheme()
        for key in pairs(MODULES) do TryApply(key) end  -- skin whatever is already loaded
    elseif event == "ADDON_LOADED" then
        for key, m in pairs(MODULES) do
            if m.addons[name] then TryApply(key) end
        end
    end
end)
