--[[
    MARKET SNIPER v2.9
    Version: 2.8
    Target: Chop a Tree and Grow an Egg - MarketMenu

    Features:
      - Continuously scans visible Market Buy rows.
      - Editable max price, minimum income, name and mutation filters.
      - Separate START/STOP and AUTO BUY ON/OFF controls.
      - AUTO BUY starts OFF.
      - Purchase flow: click the matching result -> click its matching visible price button -> confirm Buy.
      - Does not navigate fruit/animal category tabs or other upper-menu controls.

    Safety:
      - No RemoteEvents / RemoteFunctions are called.
      - If the confirmation dialog cannot be identified, no purchase is made.
      - Test with AUTO BUY OFF first. UI layouts can change between game updates.
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

-- Resolve market UI without blocking script startup.
local market, window, buyPage, listHolder, groups, itemPanel

local function refreshMarketReferences()
    market = playerGui:FindFirstChild("MarketMenu")
    window = market and market:FindFirstChild("Window")
    buyPage = window and window:FindFirstChild("BuyPage")
    listHolder = buyPage and buyPage:FindFirstChild("ListHolder")
    groups = listHolder and listHolder:FindFirstChild("Groups")
    itemPanel = listHolder and listHolder:FindFirstChild("Item")
    return groups ~= nil and itemPanel ~= nil
end

-- State
local scanning = false
local autoBuy = false
local busy = false
local attempted = {}

-- Number suffixes used by the game.
local suffixes = {
    K = 1e3, M = 1e6, B = 1e9, T = 1e12,
    QA = 1e15, QI = 1e18, SX = 1e21, SP = 1e24,
    OC = 1e27, NO = 1e30
}

local function parseNumber(value)
    if value == nil then return nil end

    local s = tostring(value)
        :gsub(",", "")
        :gsub("%$", "")
        :gsub("%+", "")
        :gsub("%s+", "")

    local number, suffix = s:match("([%d%.]+)([%a]+)")
    if number then
        return tonumber(number) * (suffixes[string.upper(suffix)] or 1)
    end

    return tonumber(s:match("[%d%.]+"))
end

local function getText(parent, childName)
    local child = parent and parent:FindFirstChild(childName)
    if child and (child:IsA("TextLabel") or child:IsA("TextButton") or child:IsA("TextBox")) then
        return child.Text
    end
    return ""
end

local function isVisibleThroughParents(object)
    local current = object
    while current and current ~= playerGui do
        if current:IsA("GuiObject") and not current.Visible then
            return false
        end
        current = current.Parent
    end
    return current == playerGui
end

-- Executor-side GUI activation: Roblox TextButton has Activated (event), not Activate() (method).
local function fireGuiButton(button)
    if not button or not button:IsA("GuiButton") then
        return false, "Target is not a GUI button."
    end

    if type(mousemoveabs) ~= "function"
        or type(mouse1press) ~= "function"
        or type(mouse1release) ~= "function" then
        return false, "Executor press/release input functions are unavailable."
    end

    if not button.Visible or not button.Interactable then
        return false, "Target button is not visible/interactable."
    end

    -- Use the button's exact screen-space center and a real press/release pair.
    local position = button.AbsolutePosition
    local size = button.AbsoluteSize
    local x = position.X + size.X / 2
    local y = position.Y + size.Y / 2

    local activated = false
    local connection = button.Activated:Connect(function()
        activated = true
    end)

    local ok, err = pcall(function()
        mousemoveabs(x, y)
        task.wait(0.12)
        mouse1press()
        task.wait(0.10)
        mouse1release()
    end)

    if not ok then
        pcall(function() mouse1release() end)
        connection:Disconnect()
        return false, tostring(err)
    end

    local deadline = os.clock() + 0.6
    while not activated and os.clock() < deadline do
        task.wait(0.03)
    end
    connection:Disconnect()

    if not activated then
        return false, "Input sent, but this button did not report Activated; no success assumed."
    end
    return true
end

local function readRow(row)
    local name = getText(row, "Name")
    local detail = getText(row, "Detail")

    local countFrame = row:FindFirstChild("Count")
    local countButton = countFrame and countFrame:FindFirstChild("Button")
    local count = getText(countButton, "Label")

    local priceFrame = row:FindFirstChild("Price")
    local priceButton = priceFrame and priceFrame:FindFirstChild("Button")
    local money = priceButton and priceButton:FindFirstChild("Money")
    local priceText = getText(money, "Amount")

    local incomeText = detail:match("([%+%-]?%$?[%d%.]+%s*[%a]*)%s*/s")
    return {
        name = name,
        detail = detail,
        count = count,
        priceText = priceText,
        price = parseNumber(priceText),
        income = parseNumber(incomeText)
    }
end

-- UI
local previous = playerGui:FindFirstChild("MarketSniperUI_v1_6")
if previous then previous:Destroy() end
local old = playerGui:FindFirstChild("MarketSniperUI_v2_9")
if old then old:Destroy() end

local screen = Instance.new("ScreenGui")
screen.Name = "MarketSniperUI_v2_9"
screen.ResetOnSpawn = false
screen.DisplayOrder = 2147483647
screen.ZIndexBehavior = Enum.ZIndexBehavior.Global
screen.Parent = playerGui

local frame = Instance.new("Frame")
frame.Name = "Main"
frame.Size = UDim2.fromOffset(320, 440)
frame.Position = UDim2.new(0, 18, 0.28, 0)
frame.BackgroundColor3 = Color3.fromRGB(25, 28, 36)
frame.BorderSizePixel = 0
frame.Active = true
frame.ZIndex = 1
frame.Parent = screen

local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(0, 9)
corner.Parent = frame

local scroll = Instance.new("ScrollingFrame")
scroll.Name = "SettingsScroll_v2_9"
scroll.Position = UDim2.fromOffset(0, 42)
scroll.Size = UDim2.new(1, 0, 1, -42)
scroll.BackgroundTransparency = 1
scroll.BorderSizePixel = 0
scroll.ScrollBarThickness = 6
scroll.ScrollingDirection = Enum.ScrollingDirection.Y
scroll.CanvasSize = UDim2.new(0, 0, 0, 440)
scroll.ZIndex = 2
scroll.Parent = frame

local function makeLabel(text, y, height)
    local label = Instance.new("TextLabel")
    label.Size = UDim2.new(1, -20, 0, height or 24)
    label.Position = UDim2.fromOffset(10, y - 39)
    label.BackgroundTransparency = 1
    label.ZIndex = 3
    label.TextColor3 = Color3.fromRGB(240, 240, 245)
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.TextYAlignment = Enum.TextYAlignment.Center
    label.Font = Enum.Font.Gotham
    label.TextSize = 13
    label.Text = text
    label.Parent = scroll
    return label
end

local function makeInput(placeholder, y, initial)
    local box = Instance.new("TextBox")
    box.Size = UDim2.new(1, -20, 0, 30)
    box.Position = UDim2.fromOffset(10, y - 39)
    box.BackgroundColor3 = Color3.fromRGB(43, 48, 60)
    box.ZIndex = 3
    box.TextColor3 = Color3.new(1, 1, 1)
    box.PlaceholderColor3 = Color3.fromRGB(165, 170, 180)
    box.PlaceholderText = placeholder
    box.Text = initial or ""
    box.ClearTextOnFocus = false
    box.Font = Enum.Font.Gotham
    box.TextSize = 13
    box.Parent = scroll
    Instance.new("UICorner", box).CornerRadius = UDim.new(0, 6)
    return box
end

local function makeButton(text, y, callback)
    local button = Instance.new("TextButton")
    button.Size = UDim2.new(1, -20, 0, 32)
    button.Position = UDim2.fromOffset(10, y - 39)
    button.BackgroundColor3 = Color3.fromRGB(55, 85, 125)
    button.ZIndex = 3
    button.TextColor3 = Color3.new(1, 1, 1)
    button.Font = Enum.Font.GothamBold
    button.TextSize = 13
    button.Text = text
    button.Parent = scroll
    Instance.new("UICorner", button).CornerRadius = UDim.new(0, 6)
    button.Activated:Connect(callback)
    return button
end

local titleLabel = makeLabel("MARKET SNIPER v2.4  •  SCROLL SETTINGS", 8, 28)
-- MARKET SNIPER v2.4: mobile touch drag using GuiObject.InputChanged tracking.
frame.Draggable = false

local dragBar = Instance.new("TextButton")
dragBar.Name = "MobileDragBar_v2_9"
dragBar.Size = UDim2.new(1, 0, 0, 42)
dragBar.Position = UDim2.fromOffset(0, 0)
dragBar.BackgroundColor3 = Color3.fromRGB(38, 45, 58)
dragBar.BackgroundTransparency = 0.08
dragBar.Text = "MARKET SNIPER v2.9  |  اسحب من هنا"
dragBar.TextColor3 = Color3.fromRGB(255, 255, 255)
dragBar.TextSize = 14
dragBar.Font = Enum.Font.GothamBold
dragBar.AutoButtonColor = false
dragBar.Active = true
dragBar.Selectable = false
dragBar.ZIndex = 4
dragBar.Parent = frame
Instance.new("UICorner", dragBar).CornerRadius = UDim.new(0, 8)

titleLabel.Visible = false

local dragging = false
local dragStartPosition
local frameStartPosition
local dragInput

local function moveWindow(input)
    if not dragging or not dragStartPosition or not frameStartPosition then return end
    local delta = input.Position - dragStartPosition
    frame.Position = UDim2.new(
        frameStartPosition.X.Scale,
        frameStartPosition.X.Offset + delta.X,
        frameStartPosition.Y.Scale,
        frameStartPosition.Y.Offset + delta.Y
    )
end

dragBar.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.Touch
        or input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = true
        dragStartPosition = input.Position
        frameStartPosition = frame.Position
        dragInput = nil
    end
end)

dragBar.InputChanged:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.Touch
        or input.UserInputType == Enum.UserInputType.MouseMovement then
        dragInput = input
    end
end)

UserInputService.InputChanged:Connect(function(input)
    if dragging and (input.UserInputType == Enum.UserInputType.Touch
        or input.UserInputType == Enum.UserInputType.MouseMovement) then
        moveWindow(input)
    end
end)

UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.Touch
        or input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = false
        dragInput = nil
    end
end)

makeLabel("Max price (leave blank = no limit)", 39, 20)
local maxPriceBox = makeInput("e.g. 100", 59, "")
makeLabel("Minimum income (leave blank = no limit)", 94, 20)
local minIncomeBox = makeInput("e.g. 1.5T/s", 114, "")
makeLabel("Name filter (optional)", 149, 20)
local nameBox = makeInput("e.g. Qilin", 169, "")
makeLabel("Required mutations, comma separated", 204, 20)
local mutationsBox = makeInput("e.g. Rainbow, Giant", 224, "")

local statusLabel = makeLabel("Scanner: STOPPED", 261, 22)
local matchesLabel = makeLabel("Matching offers: 0", 284, 22)
local logLabel = makeLabel("Ready. Start scanner with AUTO BUY off first.", 307, 52)
logLabel.TextWrapped = true
logLabel.TextYAlignment = Enum.TextYAlignment.Top

local autoButton
local scanButton

autoButton = makeButton("AUTO BUY: OFF", 365, function()
    autoBuy = not autoBuy
    autoButton.Text = autoBuy and "AUTO BUY: ON" or "AUTO BUY: OFF"
    autoButton.BackgroundColor3 = autoBuy
        and Color3.fromRGB(145, 75, 55)
        or Color3.fromRGB(55, 85, 125)
end)

scanButton = makeButton("START SCANNER", 400, function()
    scanning = not scanning
    scanButton.Text = scanning and "STOP SCANNER" or "START SCANNER"
    statusLabel.Text = scanning and "Scanner: RUNNING" or "Scanner: STOPPED"
end)

local function matches(data)
    if data.name == "" or data.price == nil then
        return false
    end

    local maxPrice = tonumber(maxPriceBox.Text)
    local minIncome = parseNumber(minIncomeBox.Text)
    local wantedName = string.lower(nameBox.Text)

    if wantedName ~= "" and not string.find(string.lower(data.name), wantedName, 1, true) then
        return false
    end

    if maxPrice and data.price > maxPrice then
        return false
    end

    if minIncome and (data.income == nil or data.income < minIncome) then
        return false
    end

    for mutation in mutationsBox.Text:gmatch("[^,]+") do
        mutation = mutation:match("^%s*(.-)%s*$")
        if mutation ~= "" and not string.find(string.lower(data.detail), string.lower(mutation), 1, true) then
            return false
        end
    end

    return true
end

-- Use the exact confirmation GUI path reported by the user's inspector.
local function findConfirmationBuy()
    local confirmGui = playerGui:FindFirstChild("MarketConfirm")
    local shade = confirmGui and confirmGui:FindFirstChild("Shade")
    local window = shade and shade:FindFirstChild("Window")
    local confirm = window and window:FindFirstChild("Confirm")
    local button = confirm and confirm:FindFirstChild("Button")

    if button and button:IsA("GuiButton") and isVisibleThroughParents(button) then
        return button
    end
    return nil
end

local function getMatchingOfferPriceButton(expectedPrice)
    if not itemPanel then return nil end

    -- Only inspect the currently selected result's detail panel.
    -- Do not click category tabs, fruit/animal filters, search controls, or result navigation.
    local candidates = {}
    for _, object in ipairs(itemPanel:GetDescendants()) do
        if (object:IsA("TextLabel") or object:IsA("TextButton") or object:IsA("TextBox"))
            and isVisibleThroughParents(object) then
            local value = parseNumber(object.Text)
            if value == expectedPrice then
                local parent = object
                while parent and parent ~= itemPanel and not parent:IsA("GuiButton") do
                    parent = parent.Parent
                end
                if parent and parent:IsA("GuiButton")
                    and isVisibleThroughParents(parent) and parent.Interactable then
                    candidates[parent] = true
                end
            end
        end
    end

    -- Prefer the actual price control (the button containing the Money/Amount label).
    for button in pairs(candidates) do
        if button:FindFirstChild("Money", true)
            or button:FindFirstChild("Amount", true) then
            return button
        end
    end
    for button in pairs(candidates) do
        return button
    end
    return nil
end

local function purchaseOffer(row, data, key)
    if not autoBuy or busy or not itemPanel then return end

    local openButton = row:FindFirstChild("Open")
    if not openButton or not openButton:IsA("GuiButton") then return end

    busy = true
    attempted[key] = true

    local ok, err = pcall(function()
        local opened, openError = fireGuiButton(openButton)
        if not opened then
            logLabel.Text = "Open failed: " .. tostring(openError)
            return
        end
        task.wait(0.4)

        if not autoBuy then return end

        local hero = itemPanel:FindFirstChild("Hero")
        if not hero or getText(hero, "Name") ~= data.name then
            logLabel.Text = "Skipped: item details did not match the listing."
            return
        end

        local detail = getText(hero, "Detail")
        if data.detail ~= "" and detail ~= data.detail then
            logLabel.Text = "Skipped: item detail changed; re-checking required."
            return
        end

        local priceButton = getMatchingOfferPriceButton(data.price)
        if not priceButton then
            logLabel.Text = "Skipped: could not find the listing's exact offer price."
            return
        end

        if not autoBuy then return end
        local selected, selectError = fireGuiButton(priceButton)
        if not selected then
            logLabel.Text = "Price click failed: " .. tostring(selectError)
            return
        end
        -- The confirmation modal may appear after a short animation/network delay.
        local confirmButton = nil
        local deadline = os.clock() + 5
        repeat
            if not autoBuy then return end
            confirmButton = findConfirmationBuy()
            if confirmButton then break end
            task.wait(0.1)
        until os.clock() >= deadline

        if not confirmButton then
            logLabel.Text = "Confirm dialog not found after 5s. Check that price selection opened it."
            return
        end

        local confirmed, confirmError = fireGuiButton(confirmButton)
        if not confirmed then
            logLabel.Text = "Buy click failed: " .. tostring(confirmError)
            return
        end
        logLabel.Text = "BUY click sent: " .. data.name .. " | " .. data.priceText
    end)

    if not ok then
        logLabel.Text = "Purchase flow error: " .. tostring(err)
    end

    task.wait(0.7)
    busy = false
end

-- Scanner loop
task.spawn(function()
    while screen.Parent do
        if scanning and not busy then
            if not refreshMarketReferences() then
                statusLabel.Text = "Scanner: MARKET NOT FOUND"
                logLabel.Text = "Open the game's Market > Buy page. The panel stays open."
                task.wait(1)
                continue
            end
            statusLabel.Text = "Scanner: RUNNING"
            local found = 0
            local firstMatch = nil

            for _, row in ipairs(groups:GetChildren()) do
                if row.Name == "Row" and isVisibleThroughParents(row) then
                    local data = readRow(row)

                    if matches(data) then
                        found += 1
                        firstMatch = firstMatch or data

                        local key = table.concat({
                            data.name, data.detail, data.priceText, data.count
                        }, "|")

                        if autoBuy and not attempted[key] then
                            purchaseOffer(row, data, key)
                            break
                        end
                    end
                end
            end

            matchesLabel.Text = "Matching offers: " .. found

            if firstMatch and not busy then
                logLabel.Text = firstMatch.name .. " | " .. firstMatch.detail
                    .. " | Price: " .. firstMatch.priceText
                    .. " | " .. firstMatch.count
            elseif found == 0 then
                logLabel.Text = "No offers match the current filters."
            end
        end

        task.wait(0.5)
    end
end)

print("[Market Sniper v2.9] Loaded. AUTO BUY is OFF.")
