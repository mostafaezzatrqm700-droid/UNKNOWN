-- Chop a Tree and Grow an Egg — Market Sniper (open source)
-- Buys pets, eggs and fruits from the player market as soon as they match your filters.
-- Each kind has its own price, income and mutation filters.
-- It only sends the same requests as the game's own Market window. No teleports.
-- Optional auto sell puts everything it bought back on sale with your markup.
-- RightShift hides / shows the window, the – button collapses it to the title bar.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local EggGame = ReplicatedStorage:WaitForChild("EggGame")
local Market = EggGame:WaitForChild("Remotes"):WaitForChild("Market")
local Config = require(EggGame:WaitForChild("Config"))
local okShared, Shared = pcall(require, ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local CURRENCY = okShared and Shared.Market and Shared.Market.CashOff and "Points" or "Cash"
local MarketCfg = okShared and Shared.Market or {}

-- the market is searched by kind + category: pets by rarity, eggs by egg, fruits by fruit
local KINDS = {"Pet", "Egg", "Fruit"}
local CATS = {Pet = Config.Tiers or {"Celestial", "Cosmic"}, Egg = {}, Fruit = {}}
for _, egg in Config.Eggs or {} do table.insert(CATS.Egg, egg.Key) end
for _, fruit in Config.Fruits or {} do table.insert(CATS.Fruit, fruit.Name) end
local MUTATIONS = {}
for _, m in Config.Mutations or {} do
    local name = type(m) == "table" and m.Name or m
    if type(name) == "string" and name ~= "Normal" then table.insert(MUTATIONS, name) end
end

local function kindSettings(on, cats)
    return {
        on = on,           -- search this kind at all
        maxPrice = 50,     -- most you pay for one
        minIncome = 0,     -- pets only: least $/s (the same number the Market window shows)
        mutatedOnly = false,
        cats = cats,       -- rarities / eggs / fruits to watch
        muts = {},         -- if any ticked: must have at least one of them
    }
end
local settings = {
    on = false,
    kinds = {
        Pet = kindSettings(true, {Celestial = true, Cosmic = true}),
        Egg = kindSettings(false, {}),
        Fruit = kindSettings(false, {}),
    },
    autoSell = false,   -- put everything the sniper bought back on the market
    markupMode = "pct", -- "pct" = +% on top of what you paid, "add" = a flat amount on top
    markupPct = 20,
    markupAdd = 5,
    autoRelist = false, -- take your listings off and put them back at the same price
    relistEvery = 10,   -- minutes
}

-- Persistent settings for Delta; missing/partial files fall back to defaults.
local HttpService = game:GetService("HttpService")
local CONFIG_FILE = "MarketSniper_Original_Config.json"
local function mergeSettings(dst, src)
    if type(dst) ~= "table" or type(src) ~= "table" then return end
    for key, value in src do
        if type(dst[key]) == "table" and type(value) == "table" then
            mergeSettings(dst[key], value)
        elseif dst[key] ~= nil and type(dst[key]) == type(value) then
            dst[key] = value
        end
    end
end
if type(isfile) == "function" and type(readfile) == "function" then
    local ok, raw = pcall(function() if isfile(CONFIG_FILE) then return readfile(CONFIG_FILE) end end)
    if ok and type(raw) == "string" and raw ~= "" then
        local decodedOk, decoded = pcall(HttpService.JSONDecode, HttpService, raw)
        if decodedOk and type(decoded) == "table" then mergeSettings(settings, decoded) end
    end
end
local function saveConfig()
    if type(writefile) ~= "function" then return false end
    local ok, encoded = pcall(HttpService.JSONEncode, HttpService, settings)
    if not ok then return false end
    return pcall(writefile, CONFIG_FILE, encoded)
end

-- ── helpers ──────────────────────────────────────────────────────────────
-- every suffix the game prints, in order: K = 1e3, M = 1e6 ... Tg = 1e93
local SUFFIXES = {"K", "M", "B", "T", "Qa", "Qi", "Sx", "Sp", "Oc", "No", "Dc", "Ud", "Dd", "Td", "Qad", "Qid",
    "Sxd", "Spd", "Ocd", "Nod", "Vg", "UVg", "DVg", "TVg", "QaVg", "QiVg", "SxVg", "SpVg", "OcVg", "NoVg", "Tg"}
local SUFFIX = {}
for i, sfx in SUFFIXES do SUFFIX[sfx:lower()] = 10 ^ (3 * i) end
local function parseNumber(text)
    text = text:lower():gsub("[%s,$]", "")
    local num, suf = text:match("^([%d%.]+)(%a*)$")
    num = tonumber(num)
    if not num then return nil end
    if suf == "" then return num end
    return SUFFIX[suf] and num * SUFFIX[suf] or nil
end
local function money(n)
    local ok, s = pcall(Config.formatCash, n)
    return ok and s or tostring(n)
end
-- points without the $ sign, cash with it
local function amount(n)
    if CURRENCY == "Points" then
        local ok, s = pcall(Config.formatNumber, n)
        return ok and s or tostring(n)
    end
    return money(n)
end
local function balance()
    if CURRENCY == "Points" then return tonumber(LocalPlayer:GetAttribute("TimePoints")) or 0 end
    local w = LocalPlayer:FindFirstChild("Wallet")
    return w and w:FindFirstChild("Cash") and w.Cash.Value or 0
end
local function income(e)
    local ok, v = pcall(Config.petIncome, e.Tier, e.Mutation or "Normal", tonumber(e.Giant) or 0, e.Name)
    return ok and tonumber(v) or 0
end
local function ask(...)
    local ok, r = pcall(Market.InvokeServer, Market, ...)
    return ok and type(r) == "table" and r or nil
end

-- ── window ───────────────────────────────────────────────────────────────
local guiParent = (gethui and gethui()) or game:GetService("CoreGui")
local old = guiParent:FindFirstChild("MarketSniper")
if old then old:Destroy() end -- ran again: the old copy stops (its loops end with gui.Parent == nil)
local gui = Instance.new("ScreenGui")
gui.Name = "MarketSniper"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Global -- so the suffix list opens on top of the rows below it
gui.Parent = guiParent

local function make(class, parent, props)
    local o = Instance.new(class)
    for k, v in props do o[k] = v end
    o.Parent = parent
    return o
end
-- look: dark window, cards, one violet accent (the colour of the game's Points)
local BG, CARD, CARD_HI, LINE = Color3.fromRGB(12, 12, 16), Color3.fromRGB(20, 20, 27), Color3.fromRGB(28, 28, 37), Color3.fromRGB(38, 38, 50)
local TEXT, DIM = Color3.fromRGB(236, 236, 244), Color3.fromRGB(122, 122, 140)
local ACCENT, GOOD, WARN = Color3.fromRGB(139, 112, 255), Color3.fromRGB(95, 214, 138), Color3.fromRGB(240, 180, 80)
local FONT, FONT_MED, FONT_BOLD = Enum.Font.Gotham, Enum.Font.GothamMedium, Enum.Font.GothamBold
local ROW = UserInputService.TouchEnabled and 30 or 22 -- taller rows on phones: easier to hit with a finger
local TweenService = game:GetService("TweenService")
local QUICK = TweenInfo.new(0.15, Enum.EasingStyle.Quad)
local function tween(o, props) TweenService:Create(o, QUICK, props):Play() end

local win = make("Frame", gui, {
    Size = UDim2.fromOffset(700, 0), AutomaticSize = Enum.AutomaticSize.Y, Position = UDim2.fromOffset(40, 120),
    BackgroundColor3 = BG, Active = true,
})
make("UICorner", win, {CornerRadius = UDim.new(0, 12)})
make("UIStroke", win, {Color = LINE, Thickness = 1})
make("UIPadding", win, {PaddingTop = UDim.new(0, 10), PaddingBottom = UDim.new(0, 12), PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12)})
make("UIListLayout", win, {Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder})

local order = 0
local function nextOrder() order += 1 return order end
local function corner(o, r) make("UICorner", o, {CornerRadius = UDim.new(0, r)}) end
local function text(parent, props)
    props.BackgroundTransparency, props.TextColor3 = 1, props.TextColor3 or TEXT
    props.Font, props.TextSize = props.Font or FONT, props.TextSize or 12
    props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
    props.TextTruncate = props.TextTruncate or Enum.TextTruncate.AtEnd
    return make("TextLabel", parent, props)
end
local function vlist(parent, width)
    local f = make("Frame", parent, {Size = UDim2.new(width, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, LayoutOrder = nextOrder()})
    make("UIListLayout", f, {Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder})
    return f
end
local function hlist(parent, gap)
    local f = make("Frame", parent, {Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, LayoutOrder = nextOrder()})
    make("UIListLayout", f, {FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, gap), SortOrder = Enum.SortOrder.LayoutOrder})
    return f
end
-- a rounded panel that holds one group of settings
local function card(parent, width, offset)
    local c = make("Frame", parent, {
        Size = UDim2.new(width, offset or 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundColor3 = CARD, LayoutOrder = nextOrder(),
    })
    corner(c, 9)
    make("UIStroke", c, {Color = LINE, Thickness = 1})
    make("UIPadding", c, {PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8), PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10)})
    make("UIListLayout", c, {Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder})
    return c
end
local function label(parent, str)
    return text(parent, {Size = UDim2.new(1, 0, 0, 16), Text = str, TextColor3 = DIM, TextSize = 11, LayoutOrder = nextOrder()})
end
local function header(parent, str)
    return text(parent, {Size = UDim2.new(1, 0, 0, 20), Text = str:upper(), TextColor3 = ACCENT, TextSize = 10,
        Font = FONT_BOLD, LayoutOrder = nextOrder()})
end
-- a row that lights up under the mouse
local function hoverRow(parent)
    local row = make("TextButton", parent, {
        Size = UDim2.new(1, 0, 0, ROW), BackgroundColor3 = CARD_HI, BackgroundTransparency = 1,
        Text = "", AutoButtonColor = false, LayoutOrder = nextOrder(),
    })
    corner(row, 5)
    row.MouseEnter:Connect(function() tween(row, {BackgroundTransparency = 0}) end)
    row.MouseLeave:Connect(function() tween(row, {BackgroundTransparency = 1}) end)
    return row
end
-- row: square + text; the whole row is clickable. Returns a setter for the tick, and the row.
local function check(parent, str, onClick)
    local row = hoverRow(parent)
    -- 4 px in from the edge: lists clip, and the square's outline is drawn just outside it
    local sq = make("Frame", row, {Size = UDim2.fromOffset(14, 14), Position = UDim2.new(0, 4, 0.5, -7), BackgroundColor3 = BG})
    corner(sq, 4)
    local stroke = make("UIStroke", sq, {Color = LINE, Thickness = 1})
    local dot = make("Frame", sq, {Size = UDim2.fromOffset(6, 6), Position = UDim2.fromOffset(4, 4), BackgroundColor3 = Color3.new(1, 1, 1), Visible = false})
    corner(dot, 2)
    local title = text(row, {Size = UDim2.new(1, -26, 1, 0), Position = UDim2.fromOffset(26, 0), Text = str})
    row.MouseButton1Click:Connect(onClick)
    return function(on)
        tween(sq, {BackgroundColor3 = on and ACCENT or BG})
        stroke.Color = on and ACCENT or LINE
        dot.Visible = on
        title.TextColor3 = on and TEXT or DIM
    end, row
end
-- on / off switch
local function toggle(parent, str, initial, onChange)
    local on = initial
    local row = hoverRow(parent)
    local title = text(row, {Size = UDim2.new(1, -44, 1, 0), Position = UDim2.fromOffset(4, 0), Text = str})
    local track = make("Frame", row, {Size = UDim2.fromOffset(30, 16), Position = UDim2.new(1, -34, 0.5, -8), BackgroundColor3 = LINE})
    corner(track, 8)
    local knob = make("Frame", track, {Size = UDim2.fromOffset(12, 12), Position = UDim2.fromOffset(2, 2), BackgroundColor3 = Color3.new(1, 1, 1)})
    corner(knob, 6)
    local function show()
        tween(track, {BackgroundColor3 = on and ACCENT or LINE})
        tween(knob, {Position = UDim2.fromOffset(on and 16 or 2, 2)})
        title.TextColor3 = on and TEXT or DIM
    end
    row.MouseButton1Click:Connect(function() on = not on show() onChange(on) saveConfig() end)
    show()
end
-- small dark box for numbers
local function numberBox(row, value, width, rightOffset)
    local box = make("TextBox", row, {
        Size = UDim2.new(0, width, 1, -4), Position = UDim2.new(1, -(width + (rightOffset or 0)), 0, 2), BackgroundColor3 = BG,
        Text = value, TextColor3 = TEXT, Font = FONT_MED, TextSize = 12, ClearTextOnFocus = false,
        TextXAlignment = Enum.TextXAlignment.Right,
    })
    corner(box, 5)
    local stroke = make("UIStroke", box, {Color = LINE, Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border})
    make("UIPadding", box, {PaddingRight = UDim.new(0, 6), PaddingLeft = UDim.new(0, 6)})
    box.Focused:Connect(function() stroke.Color = ACCENT end)
    box.FocusLost:Connect(function() stroke.Color = LINE end)
    return box
end
-- number field on the right of a row
local function field(row, value, onDone, width)
    local box = numberBox(row, value, width or 70, 4)
    box.FocusLost:Connect(function()
        local n = parseNumber(box.Text)
        if n then onDone(n) end
        saveConfig()
        box.Text = onDone(nil) -- shows the value actually in use
    end)
    return box
end
local function input(parent, str, value, onDone)
    local row = make("Frame", parent, {Size = UDim2.new(1, 0, 0, ROW), BackgroundTransparency = 1, LayoutOrder = nextOrder()})
    text(row, {Size = UDim2.new(1, -80, 1, 0), Position = UDim2.fromOffset(4, 0), Text = str, TextColor3 = DIM})
    field(row, value, onDone)
end
-- a number plus a suffix picked from a list (K, M ... Tg)
local function suffixInput(parent, str, onChange)
    local num, sfx = 0, 0 -- sfx 0 = no suffix
    local function apply() onChange(num * (sfx > 0 and 10 ^ (3 * sfx) or 1)); saveConfig() end
    local row = make("Frame", parent, {Size = UDim2.new(1, 0, 0, ROW), BackgroundTransparency = 1, LayoutOrder = nextOrder()})
    text(row, {Size = UDim2.new(1, -104, 1, 0), Position = UDim2.fromOffset(4, 0), Text = str, TextColor3 = DIM})
    local box = numberBox(row, "0", 48, 52)
    box.FocusLost:Connect(function()
        local n = tonumber((box.Text:gsub("[%s,$]", "")))
        if n and n >= 0 then num = n apply() end
        box.Text = tostring(num)
    end)
    local pick = make("TextButton", row, {
        Size = UDim2.new(0, 46, 1, -4), Position = UDim2.new(1, -50, 0, 2), BackgroundColor3 = CARD_HI,
        Text = "—  ▾", TextColor3 = TEXT, Font = FONT_MED, TextSize = 12, AutoButtonColor = false,
    })
    corner(pick, 5)
    make("UIStroke", pick, {Color = LINE, Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border})
    local list = make("ScrollingFrame", row, {
        Size = UDim2.new(0, 64, 0, ROW * 6), Position = UDim2.new(1, -68, 1, 2), BackgroundColor3 = CARD_HI, Visible = false,
        ZIndex = 20, BorderSizePixel = 0, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollBarThickness = 3, ScrollBarImageColor3 = ACCENT,
    })
    corner(list, 6)
    make("UIStroke", list, {Color = LINE, Thickness = 1})
    make("UIListLayout", list, {SortOrder = Enum.SortOrder.LayoutOrder})
    for i = 0, #SUFFIXES do
        local b = make("TextButton", list, {
            Size = UDim2.new(1, 0, 0, ROW - 4), BackgroundTransparency = 1, Text = i == 0 and "—" or SUFFIXES[i],
            TextColor3 = TEXT, Font = FONT, TextSize = 12, ZIndex = 21, LayoutOrder = i,
        })
        b.MouseButton1Click:Connect(function()
            sfx = i
            pick.Text = (i == 0 and "—" or SUFFIXES[i]) .. "  ▾"
            list.Visible = false
            apply()
        end)
    end
    pick.MouseButton1Click:Connect(function() list.Visible = not list.Visible end)
end
-- card with a scrolling list of checkboxes; set[name] = true when ticked
local function checkList(parent, title, names, set)
    local col = card(parent, 1 / 3, -6)
    local head = header(col, title)
    local box = make("ScrollingFrame", col, {
        Size = UDim2.new(1, 0, 0, ROW * 6), BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = nextOrder(),
        CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollBarThickness = 3, ScrollBarImageColor3 = ACCENT,
    })
    make("UIListLayout", box, {SortOrder = Enum.SortOrder.LayoutOrder})
    local function count()
        local n = 0
        for _ in set do n += 1 end
        head.Text = title:upper() .. (n > 0 and ("  ·  " .. n) or "")
    end
    for _, name in names do
        local tick
        tick = check(box, name, function()
            set[name] = not set[name] or nil
            tick(set[name])
            count()
            saveConfig()
        end)
        tick(set[name])
    end
    count()
end

-- title bar (drag the window by it); the – and × buttons are as big as a row, so a finger hits them
local bar = make("Frame", win, {Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1, LayoutOrder = nextOrder()})
local logo = make("TextLabel", bar, {
    Size = UDim2.fromOffset(26, 26), Position = UDim2.new(0, 0, 0.5, -13), BackgroundColor3 = ACCENT,
    Text = "M", TextColor3 = Color3.new(1, 1, 1), Font = FONT_BOLD, TextSize = 14,
})
corner(logo, 7)
make("UIGradient", logo, {Color = ColorSequence.new(Color3.fromRGB(170, 150, 255), Color3.fromRGB(110, 80, 240)), Rotation = 45})
text(bar, {Size = UDim2.new(0, 120, 0, 16), Position = UDim2.fromOffset(36, 0), Text = "Market Sniper", Font = FONT_BOLD, TextSize = 14})
text(bar, {Size = UDim2.new(1, -36 - 2 * ROW, 0, 12), Position = UDim2.fromOffset(36, 16), Text = "Chop a Tree and Grow an Egg", TextColor3 = DIM, TextSize = 10})
local close = make("TextButton", bar, {
    Size = UDim2.fromOffset(ROW, ROW), Position = UDim2.new(1, -ROW, 0.5, -ROW / 2), BackgroundColor3 = CARD_HI, BackgroundTransparency = 1,
    Text = "×", TextColor3 = DIM, Font = FONT, TextSize = 18,
})
local minimize = make("TextButton", bar, {
    Size = UDim2.fromOffset(ROW, ROW), Position = UDim2.new(1, -2 * ROW - 4, 0.5, -ROW / 2), BackgroundColor3 = CARD_HI, BackgroundTransparency = 1,
    Text = "–", TextColor3 = DIM, Font = FONT, TextSize = 18,
})
for _, b in {close, minimize} do
    corner(b, 6)
    b.MouseEnter:Connect(function() tween(b, {BackgroundTransparency = 0}) b.TextColor3 = TEXT end)
    b.MouseLeave:Connect(function() tween(b, {BackgroundTransparency = 1}) b.TextColor3 = DIM end)
end
do
    local dragFrom, dragStart
    bar.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            dragFrom, dragStart = win.Position, i.Position
        end
    end)
    UserInputService.InputChanged:Connect(function(i)
        if dragFrom and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            local d = i.Position - dragStart
            win.Position = UDim2.fromOffset(dragFrom.X.Offset + d.X, dragFrom.Y.Offset + d.Y)
        end
    end)
    UserInputService.InputEnded:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then dragFrom = nil end
    end)
end

-- fit the screen: shrink the window if it is bigger than the screen, and keep it on screen
local uiScale = make("UIScale", win, {})
local placed = false
local function fit(viewport)
    viewport = viewport or workspace.CurrentCamera.ViewportSize - game:GetService("GuiService"):GetGuiInset()
    local w, h = win.AbsoluteSize.X / uiScale.Scale, win.AbsoluteSize.Y / uiScale.Scale
    local scale = math.min(1, (viewport.X - 16) / w, (viewport.Y - 16) / h)
    if math.abs(uiScale.Scale - scale) > 0.01 then uiScale.Scale = scale end
    local sw, sh = w * scale, h * scale
    local x = placed and win.Position.X.Offset or (viewport.X - sw) / 2 -- first time: centered at the top
    local y = placed and win.Position.Y.Offset or 8
    win.Position = UDim2.fromOffset(math.clamp(x, 0, math.max(0, viewport.X - sw)), math.clamp(y, 0, math.max(0, viewport.Y - sh)))
    placed = true
end
workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(function() fit() end)
UserInputService.InputEnded:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then fit() end
end)

-- status pill: the dot is green while watching, amber when busy or short on points, grey when off
local pill = make("Frame", win, {Size = UDim2.new(1, 0, 0, 26), BackgroundColor3 = CARD, LayoutOrder = nextOrder()})
corner(pill, 13)
make("UIStroke", pill, {Color = LINE, Thickness = 1})
local statusDot = make("Frame", pill, {Size = UDim2.fromOffset(8, 8), Position = UDim2.new(0, 12, 0.5, -4), BackgroundColor3 = DIM})
corner(statusDot, 4)
local status = text(pill, {Size = UDim2.new(1, -32, 1, 0), Position = UDim2.fromOffset(28, 0), Text = "Off", TextColor3 = TEXT, TextSize = 12})
status:GetPropertyChangedSignal("Text"):Connect(function()
    local t = status.Text
    statusDot.BackgroundColor3 = t:find("^Watching") and GOOD or (t:find("busy") or t:find("Not enough") or t:find("Nothing")) and WARN or DIM
end)

-- body: left = what to do (buy / sell), right = what to buy, one tab per kind
local body = hlist(win, 8)

local left = card(body, 0.25, -6)
header(left, "Main")
toggle(left, "Auto buy", settings.on, function(on) settings.on = on end)
toggle(left, "Auto sell bought", settings.autoSell, function(on) settings.autoSell = on end)
-- tick the markup you want: only that one is used
local tickPct, tickAdd, pctRow, addRow
local function showMode()
    tickPct(settings.markupMode == "pct")
    tickAdd(settings.markupMode == "add")
end
tickPct, pctRow = check(left, "Markup %", function() settings.markupMode = "pct" showMode() saveConfig() end)
field(pctRow, tostring(settings.markupPct), function(n)
    if n then settings.markupPct = n end
    return tostring(settings.markupPct)
end, 46)
tickAdd, addRow = check(left, "Markup +", function() settings.markupMode = "add" showMode() saveConfig() end)
field(addRow, amount(settings.markupAdd), function(n)
    if n then settings.markupAdd = n end
    return amount(settings.markupAdd)
end, 46)
showMode()
toggle(left, "Auto relist", settings.autoRelist, function(on) settings.autoRelist = on end)
input(left, "Every, min", tostring(settings.relistEvery), function(n)
    if n then settings.relistEvery = math.max(1, n) end
    return tostring(settings.relistEvery)
end)
label(left, ("  Game takes %g%% + %g%%"):format((tonumber(MarketCfg.ListFee) or 0) * 100, (tonumber(MarketCfg.Tax) or 0) * 100))

local right = vlist(body, 0.75)
right.Size = UDim2.new(0.75, -2, 0, 0)
-- segmented tabs: Pets / Eggs / Fruits
local tabRow = make("Frame", right, {Size = UDim2.new(1, 0, 0, ROW + 10), BackgroundColor3 = CARD, LayoutOrder = nextOrder()})
corner(tabRow, 9)
make("UIStroke", tabRow, {Color = LINE, Thickness = 1})
make("UIPadding", tabRow, {PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4), PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4)})
make("UIListLayout", tabRow, {FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder})
local tabs, panels = {}, {}
local TAB_NAME = {Pet = "Pets", Egg = "Eggs", Fruit = "Fruits"}
local CAT_TITLE = {Pet = "Rarity", Egg = "Eggs", Fruit = "Fruits"}
local shown
local function showKind(kind)
    shown = kind
    for k, b in tabs do
        tween(b, {BackgroundTransparency = k == kind and 0 or 1})
        b.TextColor3 = k == kind and Color3.new(1, 1, 1) or DIM
        panels[k].Visible = k == kind
    end
end
local function retitle(kind)
    local k = settings.kinds[kind]
    tabs[kind].Text = TAB_NAME[kind] .. (k.on and "  •" or "") -- dot = this kind is being bought
end
for i, kind in KINDS do
    local k = settings.kinds[kind]
    local tab = make("TextButton", tabRow, {
        Size = UDim2.new(1 / 3, -3, 1, 0), BackgroundColor3 = ACCENT, BackgroundTransparency = 1,
        Font = FONT_MED, TextSize = 13, LayoutOrder = i, Text = "", AutoButtonColor = false,
    })
    corner(tab, 6)
    tab.MouseEnter:Connect(function() if shown ~= kind then tab.TextColor3 = TEXT end end)
    tab.MouseLeave:Connect(function() if shown ~= kind then tab.TextColor3 = DIM end end)
    tab.MouseButton1Click:Connect(function() showKind(kind) end)
    tabs[kind] = tab

    local panel = hlist(right, 8)
    panels[kind] = panel
    -- settings of this kind
    local opts = card(panel, 1 / 3, -6)
    header(opts, "Filters")
    toggle(opts, "Buy " .. TAB_NAME[kind]:lower(), k.on, function(on) k.on = on retitle(kind) saveConfig() end)
    toggle(opts, "Only mutated", k.mutatedOnly, function(on) k.mutatedOnly = on saveConfig() end)
    input(opts, "Max price", amount(k.maxPrice), function(n)
        if n then k.maxPrice = n end
        saveConfig()
        return amount(k.maxPrice)
    end)
    if kind == "Pet" then
        suffixInput(opts, "Min $/s", function(v) k.minIncome = v end)
    end
    checkList(panel, CAT_TITLE[kind], CATS[kind], k.cats)
    checkList(panel, "Mutations", MUTATIONS, k.muts)
    retitle(kind)
end
showKind("Pet")
saveConfig()

-- history: every buy try and every sell, newest on top
local histCard = card(win, 1)
header(histCard, "History")
local histBox = make("ScrollingFrame", histCard, {
    Size = UDim2.new(1, 0, 0, 84), BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = nextOrder(),
    CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollBarThickness = 3,
    ScrollBarImageColor3 = ACCENT, ScrollingDirection = Enum.ScrollingDirection.Y,
})
make("UIListLayout", histBox, {SortOrder = Enum.SortOrder.LayoutOrder})
local histEmpty = text(histBox, {Size = UDim2.new(1, 0, 0, 16), Text = "Nothing yet", TextColor3 = DIM, TextSize = 11})
local histN = 0
local HIST_MAX = 50
local WORD_COLOR = {Bought = "#5fd68a", Listed = "#8b70ff", Relisted = "#8b70ff", Missed = "#7a7a8c", Failed = "#e06c6c"}
-- one short row: time  Word  item  price  (note)
local function history(word, name, price, note)
    histEmpty.Visible = false
    histN += 1
    text(histBox, {
        Size = UDim2.new(1, -6, 0, 16), LayoutOrder = -histN, TextSize = 11, RichText = true, TextColor3 = TEXT,
        Text = ('<font color="#73737d">%s</font>   <font color="%s">%s</font>   %s   <font color="#73737d">%s%s</font>'):format(
            os.date("%H:%M"), WORD_COLOR[word] or "#ebebf0", word, name, price and amount(price) or "", note and ("   " .. note) or ""),
    })
    local rows = {}
    for _, c in histBox:GetChildren() do if c:IsA("TextLabel") and c ~= histEmpty then table.insert(rows, c) end end
    table.sort(rows, function(a, b) return a.LayoutOrder > b.LayoutOrder end) -- oldest first
    for i = 1, #rows - HIST_MAX do rows[i]:Destroy() end
end
-- the game's answer codes in plain words
local WHY = {Gone = "taken", PriceUp = "price up", Later = "busy", Poor = "no " .. CURRENCY,
    Refunded = "refunded", Bad = "gone", Full = "10 listings max", Pending = "busy"}
local function why(r) return r and (WHY[r.code] or tostring(r.code)) or "no answer" end
-- "Shiny+Wet+Gold Qilin" -> "Qilin +3": mutations make names too long to read
local function itemName(name, mutation)
    local n = (mutation and mutation ~= "Normal") and #string.split(mutation, "+") or 0
    return tostring(name) .. (n > 0 and (" +" .. n) or "")
end

-- Collapse to a draggable circular restore button; automation continues in the background.
local collapsed = false
local restoreCircle = make("TextButton", gui, {
    Name = "MarketSniperRestore", Size = UDim2.fromOffset(56, 56),
    Position = UDim2.fromOffset(24, 150), BackgroundColor3 = ACCENT,
    Text = "M", TextColor3 = TEXT, Font = FONT_BOLD, TextSize = 20,
    Visible = false, Active = true, AutoButtonColor = true, ZIndex = 1000,
})
make("UICorner", restoreCircle, {CornerRadius = UDim.new(1, 0)})
make("UIAspectRatioConstraint", restoreCircle, {AspectRatio = 1})
make("UIStroke", restoreCircle, {Color = Color3.fromRGB(190, 175, 255), Thickness = 2})
local circleDragging, circleDragStart, circleStartPos, circleMoved = false, nil, nil, false
restoreCircle.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
        circleDragging, circleMoved = true, false
        circleDragStart, circleStartPos = input.Position, restoreCircle.Position
    end
end)
UserInputService.InputChanged:Connect(function(input)
    if circleDragging and (input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseMovement) then
        local delta = input.Position - circleDragStart
        if math.abs(delta.X) + math.abs(delta.Y) > 5 then circleMoved = true end
        if circleMoved then
            local camera = workspace.CurrentCamera
            local viewport = camera and camera.ViewportSize or Vector2.new(800, 600)
            local x = math.clamp(circleStartPos.X.Offset + delta.X, 0, viewport.X - restoreCircle.AbsoluteSize.X)
            local y = math.clamp(circleStartPos.Y.Offset + delta.Y, 0, viewport.Y - restoreCircle.AbsoluteSize.Y)
            restoreCircle.Position = UDim2.fromOffset(x, y)
        end
    end
end)
UserInputService.InputEnded:Connect(function(input)
    if circleDragging and (input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1) then circleDragging = false end
end)
local function restoreWindow()
    collapsed = false
    win.Visible = true
    restoreCircle.Visible = false
    saveConfig()
end
restoreCircle.Activated:Connect(function() if not circleMoved then restoreWindow() end end)
minimize.Activated:Connect(function()
    if collapsed then return end
    collapsed = true
    saveConfig()
    win.Visible = false
    restoreCircle.Visible = true
end)
close.Activated:Connect(function() saveConfig(); gui:Destroy() end)
task.spawn(function()
    while gui.Parent do saveConfig(); task.wait(5) end
end)
UserInputService.InputBegan:Connect(function(i, gp)
    if not gp and i.KeyCode == Enum.KeyCode.RightShift and gui.Parent then win.Visible = not win.Visible end
end)

-- ── selling ──────────────────────────────────────────────────────────────
local function sellPrice(paid)
    local p = settings.markupMode == "pct" and math.floor(paid * (1 + settings.markupPct / 100)) or math.floor(paid + settings.markupAdd)
    local max = MarketCfg.MaxPrice
    max = type(max) == "table" and tonumber(max[CURRENCY]) or tonumber(max) or math.huge
    return math.clamp(p, tonumber(MarketCfg.MinPrice) or 1, max)
end
-- what you can sell = Tools in your bag, the same ones the game's Sell tab lists.
-- The sell handle is PetId for pets, EggId for eggs, and the Tool itself for fruits.
local function handleOf(kind, t)
    if not t:IsA("Tool") then return nil end
    if kind == "Pet" then return t:GetAttribute("PetId") end
    if kind == "Egg" then return t:GetAttribute("EggId") end
    if t:GetAttribute("Fruit") and t:GetAttribute("Secured") == true and t:GetAttribute("GiantEggId") == nil then return t end
    return nil
end
local function itemTools(kind)
    local found = {}
    for _, root in {LocalPlayer:FindFirstChildOfClass("Backpack"), LocalPlayer.Character} do
        for _, t in root and root:GetChildren() or {} do
            local h = handleOf(kind, t)
            if h then found[h] = t end
        end
    end
    return found
end
-- does this Tool hold the item? strict = also mutation and giant (for relisting the exact one)
local function sameItem(kind, t, item, strict)
    local mut, giant, ok
    if kind == "Pet" then
        ok = t:GetAttribute("PetSpecies") == item.Name and t:GetAttribute("PetTier") == item.Tier
        mut, giant = t:GetAttribute("PetMutation"), t:GetAttribute("PetGiant")
    elseif kind == "Egg" then
        ok = true -- the egg Tool keeps a tier number, not the market name: the new EggId is enough
        mut, giant = t:GetAttribute("EggMutation"), t:GetAttribute("EggGiant")
    else
        ok = t:GetAttribute("Fruit") == item.Name
        mut, giant = t:GetAttribute("Mutation"), t:GetAttribute("Giant")
    end
    if ok and strict then
        ok = (mut or "Normal") == (item.Mutation or "Normal") and (tonumber(giant) or 0) == (tonumber(item.Giant) or 0)
    end
    return ok
end
-- bought items arrive late (seen: ~70 s after the buy), so they wait in a queue until they show up
local pending, claimed = {}, {}
local WAIT_LIMIT = 15 * 60 -- give up on an item after 15 min
local function sellPending()
    if #pending == 0 then return end
    local mine = ask("mine", true) -- some arrive in the market inbox: take them out
    for _, item in mine and mine.inbox or {} do ask("collect", item.Index) end
    local tools = {}
    for i = #pending, 1, -1 do
        local p = pending[i]
        tools[p.kind] = tools[p.kind] or itemTools(p.kind)
        local handle
        for h, t in tools[p.kind] do
            if not p.before[h] and not claimed[h] and sameItem(p.kind, t, p.e) then handle = h end
        end
        if handle then
            local price = sellPrice(p.e.Price)
            local r = ask("sell", handle, p.kind, CURRENCY, price)
            if r and r.ok then
                claimed[handle] = true
                table.remove(pending, i)
                history("Listed", itemName(p.e.Name, p.e.Mutation), price)
            elseif not (r and (r.code == "Later" or r.code == "Pending")) then
                table.remove(pending, i)
                history("Failed", itemName(p.e.Name, p.e.Mutation), price, "sell: " .. why(r))
            end
            task.wait(1)
        elseif os.clock() - p.at > WAIT_LIMIT then
            table.remove(pending, i)
            history("Failed", itemName(p.e.Name, p.e.Mutation), nil, "never arrived")
        end
    end
end
task.spawn(function()
    while gui.Parent do
        if settings.autoSell then sellPending() end
        task.wait(3)
    end
end)

-- ── relisting: cancel each open listing and put the same item back at the same price ──
local function relist(l)
    local kind = l.Item.Kind
    local name = itemName(l.Item.Name, l.Item.Mutation)
    local before = itemTools(kind)
    local c = ask("cancel", l.Id)
    if not (c and c.code == "Returned") then
        if not (c and c.code == "Sold") then history("Failed", name, l.Price, "relist: " .. why(c)) end
        return
    end
    local handle
    for _ = 1, 60 do -- it can come back late, like after a buy
        for h, t in itemTools(kind) do
            if not before[h] and sameItem(kind, t, l.Item, true) then handle = h end
        end
        if handle then break end
        task.wait(2)
    end
    if not handle then
        history("Failed", name, l.Price, "relist: did not come back")
        return
    end
    claimed[handle] = true
    local r
    for _ = 1, 6 do
        r = ask("sell", handle, kind, l.Currency or CURRENCY, l.Price)
        if not (r and (r.code == "Later" or r.code == "Pending")) then break end
        task.wait(1.5)
    end
    history(r and r.ok and "Relisted" or "Failed", name, l.Price, not (r and r.ok) and ("relist: " .. why(r)) or nil)
end
task.spawn(function()
    local last = os.clock()
    while gui.Parent do
        if settings.autoRelist and os.clock() - last >= settings.relistEvery * 60 then
            last = os.clock()
            local mine = ask("mine", true)
            for _, l in mine and mine.listings or {} do
                if not (settings.autoRelist and gui.Parent) then break end
                if l.Step == "Open" and l.Item and CATS[l.Item.Kind] then
                    relist(l)
                    task.wait(1.5)
                end
            end
        elseif not settings.autoRelist then
            last = os.clock() - settings.relistEvery * 60 -- first round right after you turn it on
        end
        task.wait(2)
    end
end)

-- ── buying loop ──────────────────────────────────────────────────────────
local tried = {}
local function wanted(e, kind)
    local k = settings.kinds[kind]
    if e.Mine or type(e.Id) ~= "string" or tried[e.Id] then return false end
    if (tonumber(e.Price) or math.huge) > k.maxPrice then return false end
    if k.mutatedOnly and (e.Mutation == nil or e.Mutation == "Normal") then return false end
    if next(k.muts) then -- has at least one of the ticked mutations
        local has = false
        for _, m in string.split(e.Mutation or "", "+") do if k.muts[m] then has = true end end
        if not has then return false end
    end
    return kind ~= "Pet" or income(e) >= k.minIncome -- only pets have an income
end

task.spawn(function()
    while gui.Parent do
        if not settings.on then
            status.Text = "Off"
            task.wait(0.5)
            continue
        end
        local watching = false
        for _, kind in KINDS do
            local k = settings.kinds[kind]
            for _, cat in CATS[kind] do
                if not (settings.on and gui.Parent) then break end
                if k.on and k.cats[cat] then
                    watching = true
                    local list = ask("list", kind, CURRENCY, cat, 1) -- page 1 = cheapest listings
                    if list and list.code == "Later" then
                        status.Text = "Market is busy, waiting..."
                        task.wait(0.1)
                    elseif list and list.ok and type(list.entries) == "table" then
                        local fit = 0
                        for _, e in list.entries do if wanted(e, kind) then fit += 1 end end
                        status.Text = ("Watching  •  %s %s  •  %s: %d fit your filters"):format(amount(balance()), CURRENCY, cat, fit)
                        for _, e in list.entries do
                            if wanted(e, kind) then
                                if balance() < e.Price then
                                    status.Text = "Not enough " .. CURRENCY .. " for " .. tostring(e.Name)
                                    break -- the list is sorted by price, the rest costs more
                                end
                                tried[e.Id] = true
                                local before = itemTools(kind)
                                local r = ask("buy", e.Id, CURRENCY, e.Price)
                                if r and (r.code == "Later" or r.code == "Pending") then
                                    tried[e.Id] = nil -- the game said "wait", not "no": try it again next round
                                    task.wait(0.1)
                                    break
                                end
                                local got = r and r.ok and r.code ~= "Refunded"
                                history(got and "Bought" or "Missed", itemName(e.Name, e.Mutation), e.Price,
                                    not got and why(r) or kind == "Pet" and (money(income(e)) .. "/s") or kind)
                                if got then
                                    -- queued even with auto sell off: turning it on later still sells it
                                    table.insert(pending, {e = e, kind = kind, before = before, at = os.clock()})
                                end
                            end
                        end
                    end
                    task.wait(0.1) -- one request per category each round; raise it if the game answers "busy" often
                end
            end
        end
        if not watching then
            status.Text = "Nothing to buy: tick a kind and something in its list"
            task.wait(0.5)
        end
    end
end)

task.defer(fit) -- after the layout has its real size
win:GetPropertyChangedSignal("AbsoluteSize"):Connect(function() fit() end) -- collapse / expand

-- self-checks: number parser and sell price
assert(parseNumber("2.5k") == 2500 and parseNumber("1T") == 1e12 and parseNumber("1Qi") == 1e18
    and math.abs(parseNumber("2Tg") / 2e93 - 1) < 1e-9 and parseNumber("abc") == nil, "parseNumber broken")
do -- 100 paid → +20% = 120, +5 = 105
    local m, p, a = settings.markupMode, settings.markupPct, settings.markupAdd
    settings.markupPct, settings.markupAdd = 20, 5
    settings.markupMode = "pct" assert(sellPrice(100) == 120, "sellPrice % broken")
    settings.markupMode = "add" assert(sellPrice(100) == 105, "sellPrice + broken")
    settings.markupMode, settings.markupPct, settings.markupAdd = m, p, a
end