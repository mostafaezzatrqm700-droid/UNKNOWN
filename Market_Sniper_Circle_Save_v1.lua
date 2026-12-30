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

local function newBuyList(kind)
    return {
        name = kind .. " Buy",
        kind = kind,
        on = true,
        maxPrice = 50,
        minIncome = 0,
        onlyMutation = false,
        withoutMutation = false,
        cats = {},
        muts = {},
        giantMin = 0,
    }
end
local function newSellList(kind)
    return {
        name = kind .. " Sell",
        kind = kind,
        on = true,
        fixedPrice = 100,
        withoutMutation = false,
        cats = {},
    }
end
local settings = {
    on = false,
    autoSell = false,
    autoRelist = false,
    buyLists = {},
    sellLists = {},
    priority = {},
}
for _, kind in KINDS do
    local b = newBuyList(kind)
    b.on = kind == "Pet"
    for _, cat in CATS[kind] do
        if kind == "Pet" and (cat == "Celestial" or cat == "Cosmic") then b.cats[cat] = true end
    end
    table.insert(settings.buyLists, b)
    local s = newSellList(kind)
    s.on = false
    for _, cat in CATS[kind] do s.cats[cat] = true end
    table.insert(settings.sellLists, s)
end

-- Local JSON config: saved lists and settings survive script/game restarts.
local HttpService = game:GetService("HttpService")
local CONFIG_FILE = "MarketSniper_Config.json"
local function mergeConfig(dst, saved)
    if type(dst) ~= "table" or type(saved) ~= "table" then return dst end
    for key, value in saved do
        if key == "buyLists" or key == "sellLists" or key == "priority" then
            dst[key] = value
        elseif type(value) == "table" and type(dst[key]) == "table" then
            mergeConfig(dst[key], value)
        else
            dst[key] = value
        end
    end
    return dst
end
local function loadConfig()
    if type(isfile) ~= "function" or type(readfile) ~= "function" then return end
    local ok, raw = pcall(function()
        if isfile(CONFIG_FILE) then return readfile(CONFIG_FILE) end
    end)
    if not ok or type(raw) ~= "string" or raw == "" then return end
    local decodedOk, decoded = pcall(HttpService.JSONDecode, HttpService, raw)
    if decodedOk and type(decoded) == "table" then mergeConfig(settings, decoded) end
end
local function saveConfig()
    if type(writefile) ~= "function" then return end
    pcall(function() writefile(CONFIG_FILE, HttpService:JSONEncode(settings)) end)
end
loadConfig()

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
gui.DisplayOrder = 999999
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
    Size = UDim2.fromOffset(620, 0), AutomaticSize = Enum.AutomaticSize.Y, Position = UDim2.fromOffset(40, 120),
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
    row.MouseButton1Click:Connect(function() on = not on show() onChange(on) end)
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
    local function apply()
        onChange(num * (sfx > 0 and 10 ^ (3 * sfx) or 1))
        saveConfig()
    end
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
    Size = UDim2.fromOffset(ROW, ROW), Position = UDim2.new(1, -ROW, 0.5, -ROW / 2), BackgroundColor3 = Color3.fromRGB(105,40,48), BackgroundTransparency = 0,
    Text = "×", TextColor3 = TEXT, Font = FONT_BOLD, TextSize = 17, ZIndex = 20, Active = true,
})
local minimize = make("TextButton", bar, {
    Size = UDim2.fromOffset(ROW, ROW), Position = UDim2.new(1, -2 * ROW - 4, 0.5, -ROW / 2), BackgroundColor3 = CARD_HI, BackgroundTransparency = 0,
    Text = "–", TextColor3 = TEXT, Font = FONT_BOLD, TextSize = 18, ZIndex = 20, Active = true,
})
for _, b in {close, minimize} do
    corner(b, 6)
    b.MouseEnter:Connect(function() tween(b, {BackgroundTransparency = 0}) b.TextColor3 = TEXT end)
    b.MouseLeave:Connect(function() tween(b, {BackgroundTransparency = 0}) b.TextColor3 = TEXT end)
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

-- Compact dashboard: Pets / Eggs / Fruits tabs, with dedicated buy and sell lists.
local TAB_NAME = {Pet="PETS", Egg="EGGS", Fruit="FRUITS"}
local function addButton(parent, caption, callback, color)
    local b = make("TextButton", parent, {
        Size = UDim2.new(1, 0, 0, ROW + 5), BackgroundColor3 = color or ACCENT,
        Text = caption, TextColor3 = Color3.new(1,1,1), Font = FONT_BOLD,
        TextSize = 12, AutoButtonColor = true, LayoutOrder = nextOrder()
    })
    corner(b, 7)
    b.MouseButton1Click:Connect(callback)
    return b
end
local dashboard = card(win, 1)
header(dashboard, "Control center")
local mainControls = hlist(dashboard, 6)
local autoCard = card(mainControls, 0.34, -3)
header(autoCard, "Automation")
toggle(autoCard, "Auto buy", settings.on, function(v) settings.on = v saveConfig() end)
toggle(autoCard, "Auto sell", settings.autoSell, function(v) settings.autoSell = v saveConfig() end)
toggle(autoCard, "Auto relist", settings.autoRelist, function(v) settings.autoRelist = v saveConfig() end)
label(autoCard, "Relist interval: 5 seconds")
local statsCard = card(mainControls, 0.66, -3)
header(statsCard, "Account")
local balanceLabel = text(statsCard,{Size=UDim2.new(1,0,0,22),Text=amount(balance()).." "..CURRENCY,TextColor3=TEXT,Font=FONT_BOLD,TextSize=16,LayoutOrder=nextOrder()})
local feesLabel = text(statsCard,{Size=UDim2.new(1,0,0,16),Text=("Fees %g%%  •  Tax %g%%"):format((tonumber(MarketCfg.ListFee) or 0)*100,(tonumber(MarketCfg.Tax) or 0)*100),TextColor3=DIM,TextSize=10,LayoutOrder=nextOrder()})
task.spawn(function()
    while gui.Parent do
        if balanceLabel.Parent then balanceLabel.Text=amount(balance()).." "..CURRENCY end
        task.wait(2)
    end
end)

local tabBar = hlist(dashboard, 5)
local tabPages = {}
local tabButtons = {}
local pageRefreshers = {}
local openListCreator
local activeKind = "Pet"
local function addListRow(parent, title, onDelete, onPriority, enabled)
    local row = make("Frame", parent, {Size=UDim2.new(1,0,0,ROW+6), BackgroundColor3=CARD_HI, LayoutOrder=nextOrder()})
    corner(row, 7)
    local name = text(row, {Size=UDim2.new(1,-82,1,0), Position=UDim2.fromOffset(8,0), Text=title, TextSize=11,TextColor3=enabled==false and DIM or TEXT})
    local del = make("TextButton", row, {Size=UDim2.fromOffset(28,ROW), Position=UDim2.new(1,-31,0.5,-ROW/2), BackgroundColor3=Color3.fromRGB(105,40,48), Text="×", TextColor3=TEXT, TextSize=16})
    corner(del,6); del.MouseButton1Click:Connect(onDelete)
    if onPriority then
        local up = make("TextButton", row, {Size=UDim2.fromOffset(28,ROW), Position=UDim2.new(1,-63,0.5,-ROW/2), BackgroundColor3=LINE, Text="↑", TextColor3=TEXT, TextSize=14})
        corner(up,6); up.MouseButton1Click:Connect(onPriority)
    end
    return row
end
local function makeKindPage(kind)
    local page = make("Frame",dashboard,{Size=UDim2.new(1,0,0,0),AutomaticSize=Enum.AutomaticSize.Y,BackgroundTransparency=1,Visible=false,LayoutOrder=nextOrder()})
    make("UIListLayout",page,{Padding=UDim.new(0,7),SortOrder=Enum.SortOrder.LayoutOrder})
    tabPages[kind]=page
    local columns=hlist(page,6)
    local buy=card(columns,0.5,-3); local sell=card(columns,0.5,-3)
    header(buy,"Buy lists"); header(sell,"Sell lists")
    local buyRows=make("Frame",buy,{Size=UDim2.new(1,0,0,0),AutomaticSize=Enum.AutomaticSize.Y,BackgroundTransparency=1,LayoutOrder=nextOrder()})
    make("UIListLayout",buyRows,{Padding=UDim.new(0,5),SortOrder=Enum.SortOrder.LayoutOrder})
    local sellRows=make("Frame",sell,{Size=UDim2.new(1,0,0,0),AutomaticSize=Enum.AutomaticSize.Y,BackgroundTransparency=1,LayoutOrder=nextOrder()})
    make("UIListLayout",sellRows,{Padding=UDim.new(0,5),SortOrder=Enum.SortOrder.LayoutOrder})
    local function redraw()
        for _, container in {buyRows,sellRows} do
            for _, child in container:GetChildren() do if child:IsA("GuiObject") then child:Destroy() end end
        end
        local indices={}
        for i,item in settings.buyLists do
            if item.kind==kind then
                table.insert(indices,i)
                local row=addListRow(buyRows,(item.name or TAB_NAME[kind]).."  •  "..amount(item.maxPrice or 0).." max  •  "..(item.on and "ON" or "OFF"),function()
                    table.remove(settings.buyLists,i);saveConfig();redraw()
                end,function()
                    if i>1 then settings.buyLists[i],settings.buyLists[i-1]=settings.buyLists[i-1],settings.buyLists[i];saveConfig();redraw() end
                end,item.on)
                row.InputBegan:Connect(function(inputObj)
                    if inputObj.UserInputType==Enum.UserInputType.MouseButton1 or inputObj.UserInputType==Enum.UserInputType.Touch then
                        item.on=not item.on;saveConfig();redraw()
                    end
                end)
            end
        end
        local countBuy=0
        for _,item in settings.buyLists do if item.kind==kind then countBuy+=1 end end
        if countBuy==0 then label(buy,"No buy lists yet") end
        for i,item in settings.sellLists do
            if item.kind==kind then
                local row=addListRow(sellRows,(item.name or TAB_NAME[kind]).."  •  "..amount(item.fixedPrice).."  •  "..(item.on and "ON" or "OFF"),function()
                    table.remove(settings.sellLists,i);saveConfig();redraw()
                end,nil,item.on)
                row.InputBegan:Connect(function(inputObj)
                    if inputObj.UserInputType==Enum.UserInputType.MouseButton1 or inputObj.UserInputType==Enum.UserInputType.Touch then
                        item.on=not item.on;saveConfig();redraw()
                    end
                end)
            end
        end
        local countSell=0
        for _,item in settings.sellLists do if item.kind==kind then countSell+=1 end end
        if countSell==0 then label(sell,"No sell lists yet") end
        local addWrap=make("Frame",page,{Size=UDim2.new(1,0,0,ROW+12),BackgroundTransparency=1,LayoutOrder=nextOrder()})
        local addOne=make("TextButton",addWrap,{Size=UDim2.new(1,0,0,ROW+8),Position=UDim2.fromOffset(0,2),BackgroundColor3=ACCENT,Text="＋   ADD LIST",TextColor3=TEXT,Font=FONT_BOLD,TextSize=13,AutoButtonColor=true})
        corner(addOne,8)
        addOne.MouseButton1Click:Connect(function()
            if addWrap:FindFirstChild("AddChoice") then addWrap.AddChoice:Destroy() return end
            local choice=make("Frame",addWrap,{Name="AddChoice",Size=UDim2.new(1,0,0,ROW+8),Position=UDim2.new(0,0,1,3),BackgroundColor3=CARD,ZIndex=30})
            corner(choice,8); make("UIStroke",choice,{Color=LINE,Thickness=1})
            local buyChoice=make("TextButton",choice,{Size=UDim2.new(0.49,-3,1,-6),Position=UDim2.fromOffset(3,3),BackgroundColor3=CARD_HI,Text="＋  BUY LIST",TextColor3=TEXT,Font=FONT_BOLD,TextSize=11,ZIndex=31})
            local sellChoice=make("TextButton",choice,{Size=UDim2.new(0.49,-3,1,-6),Position=UDim2.new(0.51,0,0,3),BackgroundColor3=CARD_HI,Text="＋  SELL LIST",TextColor3=TEXT,Font=FONT_BOLD,TextSize=11,ZIndex=31})
            corner(buyChoice,6); corner(sellChoice,6)
            buyChoice.MouseButton1Click:Connect(function() choice:Destroy(); openListCreator(false,kind) end)
            sellChoice.MouseButton1Click:Connect(function() choice:Destroy(); openListCreator(true,kind) end)
        end)
    end
    tabButtons[kind]=make("TextButton",tabBar,{Size=UDim2.new(1/3,-4,0,ROW+8),BackgroundColor3=CARD_HI,Text=TAB_NAME[kind],TextColor3=DIM,Font=FONT_BOLD,TextSize=12,LayoutOrder=nextOrder()})
    corner(tabButtons[kind],7)
    tabButtons[kind].MouseButton1Click:Connect(function()
        activeKind=kind
        for k,p in tabPages do p.Visible=(k==kind) end
        for k,b in tabButtons do b.BackgroundColor3=(k==kind) and ACCENT or CARD_HI;b.TextColor3=(k==kind) and TEXT or DIM end
    end)
    page:SetAttribute("Kind",kind)
    pageRefreshers[kind]=redraw
    redraw()
end
for _,kind in KINDS do makeKindPage(kind) end
tabPages.Pet.Visible=true
tabButtons.Pet.BackgroundColor3=ACCENT
tabButtons.Pet.TextColor3=TEXT

openListCreator = function(isSell, presetKind)
    local overlay = make("Frame", gui, {Size=UDim2.fromScale(1,1), BackgroundColor3=Color3.new(0,0,0), BackgroundTransparency=0.48, ZIndex=500, Active=true})
    local panel = make("Frame", overlay, {Size=UDim2.new(0.54,0,0.78,0), Position=UDim2.fromScale(0.23,0.11), BackgroundColor3=CARD, ZIndex=501, Active=true})
    corner(panel,10); make("UIStroke",panel,{Color=LINE,Thickness=1})
    -- Keep all creator controls above the full-screen dark overlay.
    -- Recalculate after the options list is rebuilt for another item kind.
    local function refreshCreatorZIndex()
        for _, obj in panel:GetDescendants() do
            if obj:IsA("GuiObject") then
                local depth, ancestor = 1, obj.Parent
                while ancestor and ancestor ~= panel do depth += 1; ancestor = ancestor.Parent end
                obj.ZIndex = 501 + depth
            end
        end
    end
    make("UIPadding",panel,{PaddingTop=UDim.new(0,10),PaddingBottom=UDim.new(0,10),PaddingLeft=UDim.new(0,10),PaddingRight=UDim.new(0,10)})
    make("UIListLayout",panel,{Padding=UDim.new(0,6),SortOrder=Enum.SortOrder.LayoutOrder})
    local modalBar=hlist(panel,6)
    local modalTitle=text(modalBar,{Size=UDim2.new(1,-42,0,ROW+4),Text=isSell and "CREATE SELL LIST" or "CREATE BUY LIST",TextColor3=ACCENT,Font=FONT_BOLD,TextSize=14})
    local exit=make("TextButton",modalBar,{Size=UDim2.fromOffset(ROW+4,ROW+4),BackgroundColor3=Color3.fromRGB(105,40,48),Text="×",TextColor3=TEXT,TextSize=18,Font=FONT_BOLD})
    corner(exit,6)
    exit.MouseButton1Click:Connect(function() overlay:Destroy() end)
    local kind = presetKind or "Pet"
    local redrawOptions
    local choose = hlist(panel,6)
    for _, k in KINDS do
        local b = make("TextButton",choose,{Size=UDim2.new(1/3,-4,0,ROW+4),BackgroundColor3=(k==kind and ACCENT or CARD_HI),Text=(k=="Pet" and "PETS" or k=="Egg" and "EGGS" or "FRUITS"),TextColor3=TEXT,TextSize=11,Font=FONT_BOLD})
        corner(b,6); b.MouseButton1Click:Connect(function() kind=k; for _,btn in choose:GetChildren() do if btn:IsA("TextButton") then btn.BackgroundColor3=(btn.Text==(k=="Pet" and "PETS" or k=="Egg" and "EGGS" or "FRUITS")) and ACCENT or CARD_HI end end; redrawOptions() end)
    end
    local nameBox = make("TextBox",panel,{Size=UDim2.new(1,0,0,ROW+6),BackgroundColor3=BG,Text=isSell and "Sell list" or "Buy list",TextColor3=TEXT,PlaceholderText="List name",ClearTextOnFocus=false,TextSize=12})
    corner(nameBox,5)
    local priceBox = make("TextBox",panel,{Size=UDim2.new(1,0,0,ROW+6),BackgroundColor3=BG,Text=isSell and "100" or "50",TextColor3=TEXT,PlaceholderText=isSell and "Fixed sell price" or "Maximum buy price",ClearTextOnFocus=false,TextSize=12})
    corner(priceBox,5)
    local giantBox = make("TextBox",panel,{Size=UDim2.new(1,0,0,ROW+6),BackgroundColor3=BG,Text="0",TextColor3=TEXT,PlaceholderText="Minimum Giant (0 = off)",ClearTextOnFocus=false,TextSize=12})
    corner(giantBox,5)
    local minIncomeBox = make("TextBox",panel,{Size=UDim2.new(1,0,0,ROW+6),BackgroundColor3=BG,Text="0",TextColor3=TEXT,PlaceholderText="Minimum pet income",ClearTextOnFocus=false,TextSize=12})
    corner(minIncomeBox,5)
    local onlyMut, withoutMut = false, false
    local function smallToggle(caption, getter, setter)
        local b=make("TextButton",panel,{Size=UDim2.new(1,0,0,ROW),BackgroundColor3=CARD_HI,Text=caption.." : OFF",TextColor3=TEXT,TextSize=11})
        corner(b,5)
        b.MouseButton1Click:Connect(function() setter(not getter()); b.Text=caption.." : "..(getter() and "ON" or "OFF") end)
    end
    smallToggle("Only Mutation",function() return onlyMut end,function(v) onlyMut=v if v then withoutMut=false end end)
    smallToggle("Without Mutation",function() return withoutMut end,function(v) withoutMut=v if v then onlyMut=false end end)
    local selectedCats, selectedMuts = {}, {}
    local optionScroll = make("ScrollingFrame",panel,{
        Size=UDim2.new(1,0,0,ROW*4), BackgroundColor3=BG, BorderSizePixel=0,
        CanvasSize=UDim2.new(), AutomaticCanvasSize=Enum.AutomaticSize.Y,
        ScrollBarThickness=3, ScrollBarImageColor3=ACCENT
    })
    corner(optionScroll,7); make("UIStroke",optionScroll,{Color=LINE,Thickness=1})
    local optionLayout=make("UIListLayout",optionScroll,{Padding=UDim.new(0,2),SortOrder=Enum.SortOrder.LayoutOrder})
    redrawOptions = function()
        for _, child in optionScroll:GetChildren() do
            if child:IsA("GuiObject") and child ~= optionLayout then child:Destroy() end
        end
        selectedCats, selectedMuts = {}, {}
        local catHead=text(optionScroll,{Size=UDim2.new(1,-6,0,18),Text="Categories",TextColor3=ACCENT,Font=FONT_BOLD,TextSize=11})
        for _, category in CATS[kind] do
            selectedCats[category]=true
            local b=make("TextButton",optionScroll,{Size=UDim2.new(1,-6,0,ROW-3),BackgroundColor3=CARD_HI,Text="✓  "..category,TextColor3=TEXT,TextSize=11})
            corner(b,4)
            b.MouseButton1Click:Connect(function()
                selectedCats[category]=not selectedCats[category]
                b.Text=(selectedCats[category] and "✓  " or "○  ")..category
            end)
        end
        if not isSell then
            text(optionScroll,{Size=UDim2.new(1,-6,0,18),Text="Mutations (optional)",TextColor3=ACCENT,Font=FONT_BOLD,TextSize=11})
            for _, mutation in MUTATIONS do
                local b=make("TextButton",optionScroll,{Size=UDim2.new(1,-6,0,ROW-3),BackgroundColor3=CARD_HI,Text="○  "..mutation,TextColor3=DIM,TextSize=11})
                corner(b,4)
                b.MouseButton1Click:Connect(function()
                    selectedMuts[mutation]=not selectedMuts[mutation]
                    b.Text=(selectedMuts[mutation] and "✓  " or "○  ")..mutation
                    b.TextColor3=selectedMuts[mutation] and TEXT or DIM
                end)
            end
        end
        refreshCreatorZIndex()
    end
    redrawOptions()
    local actions = hlist(panel,6)
    local create = make("TextButton",actions,{Size=UDim2.new(0.68,-3,0,ROW+6),BackgroundColor3=ACCENT,Text="CREATE LIST",TextColor3=TEXT,TextSize=12,Font=FONT_BOLD})
    local cancel = make("TextButton",actions,{Size=UDim2.new(0.32,-3,0,ROW+6),BackgroundColor3=LINE,Text="CLOSE",TextColor3=TEXT,TextSize=12,Font=FONT_BOLD})
    corner(create,6); corner(cancel,6)
    refreshCreatorZIndex()
    cancel.MouseButton1Click:Connect(function() overlay:Destroy() end)
    create.MouseButton1Click:Connect(function()
        local price = parseNumber(priceBox.Text) or 0
        local item
        if isSell then
            item = newSellList(kind); item.name=nameBox.Text; item.fixedPrice=math.max(1,price); item.withoutMutation=withoutMut
            item.cats = selectedCats
            local duplicate = false
            for _, old in settings.sellLists do
                if old.kind == item.kind and old.fixedPrice == item.fixedPrice and old.withoutMutation == item.withoutMutation
                    and HttpService:JSONEncode(old.cats or {}) == HttpService:JSONEncode(item.cats or {}) then duplicate = true break end
            end
            if not duplicate then table.insert(settings.sellLists,item) end
        else
            item = newBuyList(kind); item.name=nameBox.Text; item.maxPrice=math.max(0,price)
            item.giantMin=math.max(0,tonumber(giantBox.Text) or 0)
            item.minIncome=math.max(0,parseNumber(minIncomeBox.Text) or 0)
            item.onlyMutation=onlyMut; item.withoutMutation=withoutMut
            item.cats = selectedCats
            item.muts = selectedMuts
            local duplicate = false
            for _, old in settings.buyLists do
                if old.kind == item.kind and old.maxPrice == item.maxPrice and old.minIncome == item.minIncome
                    and old.giantMin == item.giantMin and old.onlyMutation == item.onlyMutation
                    and old.withoutMutation == item.withoutMutation
                    and HttpService:JSONEncode(old.cats or {}) == HttpService:JSONEncode(item.cats or {})
                    and HttpService:JSONEncode(old.muts or {}) == HttpService:JSONEncode(item.muts or {}) then duplicate = true break end
            end
            if not duplicate then table.insert(settings.buyLists,item) end
        end
        saveConfig()
        if pageRefreshers[kind] then pageRefreshers[kind]() end
        overlay:Destroy()
    end)
end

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

-- Smooth collapse to a small centered floating circle; tapping restores the window.
local collapsed = false
local restoreCircle = make("TextButton", gui, {
    Size=UDim2.fromOffset(58,58), Position=UDim2.fromScale(0.5,0.5), AnchorPoint=Vector2.new(0.5,0.5),
    BackgroundColor3=ACCENT, Text="M", TextColor3=TEXT, Font=FONT_BOLD, TextSize=20, Visible=false, AutoButtonColor=true, ZIndex=2000, Active=true
})
make("UICorner",restoreCircle,{CornerRadius=UDim.new(1,0)})
make("UIAspectRatioConstraint",restoreCircle,{AspectRatio=1})
make("UIStroke",restoreCircle,{Color=Color3.fromRGB(190,175,255),Thickness=2})
local function collapseWindow()
    if collapsed then return end
    collapsed=true
    win.Visible=false
    restoreCircle.Visible=true
    restoreCircle.Size=UDim2.fromOffset(58,58)
    restoreCircle.Visible=true
    restoreCircle.BackgroundTransparency=0
    tween(restoreCircle,{Size=UDim2.fromOffset(58,58),BackgroundTransparency=0})
end
local function restoreWindow()
    if not collapsed then return end
    collapsed=false
    restoreCircle.Visible=false
    win.Visible=true
end
minimize.Activated:Connect(collapseWindow)
restoreCircle.Activated:Connect(restoreWindow)
close.MouseButton1Click:Connect(function()
    -- Preserve the user's saved automation toggles when closing the interface.
    saveConfig()
    gui:Destroy()
end)
UserInputService.InputBegan:Connect(function(i, gp)
    if not gp and i.KeyCode == Enum.KeyCode.RightShift and gui.Parent then win.Visible = not win.Visible end
end)

-- ── selling ──────────────────────────────────────────────────────────────
local function sellPrice(listing)
    local max = MarketCfg.MaxPrice
    max = type(max) == "table" and tonumber(max[CURRENCY]) or tonumber(max) or math.huge
    return math.clamp(tonumber(listing.fixedPrice) or 1, tonumber(MarketCfg.MinPrice) or 1, max)
end
local function mutationAllowedForSell(kind, tool, list)
    if not list.withoutMutation then return true end
    local mutation, giant
    if kind == "Pet" then mutation, giant = tool:GetAttribute("PetMutation"), tool:GetAttribute("PetGiant")
    elseif kind == "Egg" then mutation, giant = tool:GetAttribute("EggMutation"), tool:GetAttribute("EggGiant")
    else mutation, giant = tool:GetAttribute("Mutation"), tool:GetAttribute("Giant") end
    return (mutation == nil or mutation == "Normal") and (tonumber(giant) or 0) == 0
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
local function matchingSellList(kind, item)
    for _, list in settings.sellLists do
        if list.on and list.kind == kind and (not next(list.cats) or list.cats[item.Name]) then return list end
    end
    return nil
end
local function sellPending()
    if #pending == 0 then return end
    local mine = ask("mine", true)
    for _, item in mine and mine.inbox or {} do ask("collect", item.Index) end
    local tools = {}
    for i = #pending, 1, -1 do
        local p = pending[i]
        local sellList = matchingSellList(p.kind, p.e)
        if not sellList then
            -- Keep the acquired item queued; a sell list may be enabled later.
            continue
        end
        tools[p.kind] = tools[p.kind] or itemTools(p.kind)
        local handle, tool
        for h, t in tools[p.kind] do
            if not p.before[h] and not claimed[h] and sameItem(p.kind, t, p.e) and mutationAllowedForSell(p.kind,t,sellList) then
                handle, tool = h, t
                break
            end
        end
        if handle then
            local price = sellPrice(sellList)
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
        if settings.autoRelist and os.clock() - last >= 5 then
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
            last = os.clock() - 5 -- first round right after you turn it on
        end
        task.wait(2)
    end
end)

-- ── buying loop ──────────────────────────────────────────────────────────
local tried = {}
local function wanted(e, list)
    if e.Mine or type(e.Id) ~= "string" or tried[e.Id] then return false end
    if (tonumber(e.Price) or math.huge) > (tonumber(list.maxPrice) or 0) then return false end
    local mutation = e.Mutation or "Normal"
    if list.onlyMutation and mutation == "Normal" then return false end
    if list.withoutMutation and mutation ~= "Normal" then return false end
    if next(list.muts or {}) then
        local has = false
        for _, m in string.split(mutation, "+") do if list.muts[m] then has = true end end
        if not has then return false end
    end
    local giantMin = tonumber(list.giantMin) or 0
    if giantMin > 0 and (tonumber(e.Giant) or 0) < giantMin then return false end
    if list.kind == "Pet" and income(e) < (tonumber(list.minIncome) or 0) then return false end
    return true
end

task.spawn(function()
    while gui.Parent do
        if not settings.on then
            status.Text = "Off"
            task.wait(0.5)
            continue
        end
        local watching = false
        -- The list order is the priority order. Every matching opportunity is still processed.
        for _, buyList in settings.buyLists do
            local kind = buyList.kind
            if buyList.on and CATS[kind] then
                for _, cat in CATS[kind] do
                    if not (settings.on and gui.Parent) then break end
                    if buyList.cats[cat] then
                        watching = true
                        local list = ask("list", kind, CURRENCY, cat, 1)
                        if list and list.code == "Later" then
                            status.Text = "Market is busy, waiting..."
                            task.wait(1.2)
                        elseif list and list.ok and type(list.entries) == "table" then
                            local fitCount = 0
                            for _, e in list.entries do if wanted(e, buyList) then fitCount += 1 end end
                            status.Text = ("Watching • %s %s • %s: %d matches"):format(amount(balance()), CURRENCY, cat, fitCount)
                            for _, e in list.entries do
                                if wanted(e, buyList) then
                                    if balance() < e.Price then
                                        status.Text = "Not enough " .. CURRENCY .. " for " .. tostring(e.Name)
                                        break
                                    end
                                    tried[e.Id] = true
                                    local before = itemTools(kind)
                                    local r = ask("buy", e.Id, CURRENCY, e.Price)
                                    if r and (r.code == "Later" or r.code == "Pending") then
                                        tried[e.Id] = nil
                                        task.wait(1.2)
                                    else
                                        local got = r and r.ok and r.code ~= "Refunded"
                                        history(got and "Bought" or "Missed", itemName(e.Name, e.Mutation), e.Price,
                                            not got and why(r) or kind == "Pet" and (money(income(e)) .. "/s") or kind)
                                        if got then
                                            table.insert(pending, {e=e, kind=kind, before=before, at=os.clock()})
                                        end
                                    end
                                end
                            end
                        end
                        task.wait(0.05)
                    end
                end
            end
        end
        if not watching then
            status.Text = "Nothing to buy: enable Auto buy and a list"
            task.wait(0.5)
        end
    end
end)

task.spawn(function()
    while gui.Parent do
        saveConfig()
        task.wait(2)
    end
end)
pcall(function() game:BindToClose(saveConfig) end)

task.defer(fit) -- after the layout has its real size
win:GetPropertyChangedSignal("AbsoluteSize"):Connect(function() fit() end) -- collapse / expand

-- self-check: suffix parser remains available for price fields.
assert(parseNumber("2.5k") == 2500 and parseNumber("1T") == 1e12 and parseNumber("1Qi") == 1e18
    and math.abs(parseNumber("2Tg") / 2e93 - 1) < 1e-9 and parseNumber("abc") == nil, "parseNumber broken")