--[[
	PERP Cars spawn menu tab: every "(Audio Engine)" vehicle spawn entry (sh_perp.lua's PERP cars and job
	vehicles) grouped by brand, top speed or engine family, and on the right (SIDE_SHARE of the width) what a click
	spawns: the tier (Base / Upgrade 1 / Upgrade 2, where the car has it, else the highest it has under that) and
	the paint (colour + PERP's finish; job vehicles keep their livery). "Repaint my car" puts the paint on the car
	you sit in or look at. A light / dark switch top right. A tab in the sandbox spawn menu (Q) and a window,
	`audio_engine_spawnmenu`. Top speeds and tiers are asked from the server (PERP's scripts may only be mounted there).
]]

local AudioEngine = AUDIO_ENGINE
local SpawnMenu = AudioEngine.SpawnMenu

local CONVARS = {
	group = CreateClientConVar("audio_engine_spawnmenu_group", "brand", true, false,
		"PERP Cars spawn menu grouping: brand, speed or family"),
	dark = CreateClientConVar("audio_engine_spawnmenu_dark", "1", true, false,
		"PERP Cars spawn menu: 1 = dark mode", 0, 1),
	tier = CreateClientConVar("audio_engine_spawnmenu_tier", "1", true, false,
		"PERP Cars spawn menu: tier to spawn, 1 base, 2 upgrade 1, 3 upgrade 2", 1, #SpawnMenu.TIERS),
	paint = CreateClientConVar("audio_engine_spawnmenu_paint", "0", true, false,
		"PERP Cars spawn menu: 1 = spawn cars in the chosen colour", 0, 1),
	color = CreateClientConVar("audio_engine_spawnmenu_color", "200 30 30", true, false,
		"PERP Cars spawn menu: paint colour, r g b"),
	finish = CreateClientConVar("audio_engine_spawnmenu_finish", "1", true, false,
		"PERP Cars spawn menu: paint finish, 1-8 (PERP's paint types)", 1, #SpawnMenu.FINISHES),
}
local CONVAR_NAMES = {
	"audio_engine_spawnmenu_group",
	"audio_engine_spawnmenu_dark",
	"audio_engine_spawnmenu_tier",
	"audio_engine_spawnmenu_paint",
	"audio_engine_spawnmenu_color",
	"audio_engine_spawnmenu_finish",
}

local GROUPINGS = {
	{id = "brand", label = "Brand"},
	{id = "speed", label = "Top speed"},
	{id = "family", label = "Engine family"},
}
local SPEED_BANDS = {
	{from = 0, to = 30, label = "0-30 mph"},
	{from = 30, to = 60, label = "30-60 mph"},
	{from = 60, to = 80, label = "60-80 mph"},
	{from = 80, to = 100, label = "80-100 mph"},
	{from = 100, to = 110, label = "100-110 mph"},
	{from = 110, to = math.huge, label = "110+ mph"},
}
local TWO_WORD_BRANDS = {
	["Alfa Romeo"] = true,
	["Aston Martin"] = true,
	["Land Rover"] = true,
}
local SERVICE_BRAND = "Work & emergency"
local SERVICE_VEHICLES = {
	["Ambulance"] = true,
	["Courier Truck"] = true,
	["Fire Truck"] = true,
	["SWAT Stockade"] = true,
}
local THEMES = {
	light = {
		background = Color(232, 234, 238),
		panel = Color(246, 247, 249),
		header = Color(213, 217, 224),
		input = Color(255, 255, 255),
		hover = Color(224, 228, 235),
		border = Color(190, 195, 204),
		text = Color(28, 30, 34),
		mutedText = Color(100, 106, 116),
		accent = Color(47, 128, 237),
		accentText = Color(255, 255, 255),
		fallbackTag = Color(90, 96, 106, 220),
	},
	dark = {
		background = Color(27, 28, 31),
		panel = Color(38, 40, 44),
		header = Color(50, 53, 58),
		input = Color(31, 33, 36),
		hover = Color(58, 62, 68),
		border = Color(68, 72, 79),
		text = Color(228, 230, 234),
		mutedText = Color(145, 150, 160),
		accent = Color(88, 160, 255),
		accentText = Color(15, 17, 20),
		fallbackTag = Color(110, 115, 125, 220),
	},
}
local UNKNOWN_SPEED_LABEL = "Top speed unknown"
local LAST_GROUP_ORDER = 1000
local TILE_SHARE = 0.085 -- of the screen height
local LABEL_HEIGHT_SHARE = 0.22 -- of a tile
local SIDE_SHARE = 0.2 -- of the menu's width
local MIXER_SHARE = 0.26 -- of the screen height
local CONTROL_SHARE = 0.026 -- of the screen height
local HEADER_SHARE = 0.034 -- of the screen height
local HEADER_STRIPE = 5 -- px
local WINDOW_SHARE = 0.8 -- of the screen
local SPACING = 4
local CORNER = 4
local COLOR_SAVE_DELAY = 0.25 -- s after the last colour change
local SPAWN_DEBOUNCE = 0.3 -- s
local TITLE_FONT = "AudioEngineSpawnMenuTitle"
local SMALL_FONT = "AudioEngineSpawnMenuSmall"
local TAG_FONT = "AudioEngineSpawnMenuTag"

local scriptTiers = {} -- base script -> {available = {tier = true}, mph = {tier = mph}}
local tiersKnown = false
local anyUpgrades = false
local carsRequested = false
local lastSpawnAt = -math.huge
local openBrowsers = setmetatable({}, {__mode = "k"})

local function readColor(text)
	local red, green, blue = string.match(text or "", "(%d+)%s+(%d+)%s+(%d+)")

	return Color(math.Clamp(tonumber(red) or 0, 0, 255), math.Clamp(tonumber(green) or 0, 0, 255),
		math.Clamp(tonumber(blue) or 0, 0, 255))
end

-- dark became the default after light: a light mode saved under the old default goes dark once
local DARK_DEFAULT_COOKIE = "audio_engine_spawnmenu_dark_default"
local forceDark = cookie.GetString(DARK_DEFAULT_COOKIE) == nil
if forceDark then
	cookie.Set(DARK_DEFAULT_COOKIE, "1")
	RunConsoleCommand(CONVARS.dark:GetName(), "1")
end

-- the menu's own copy: a convar set with RunConsoleCommand only changes next frame
local settings = {
	dark = forceDark or CONVARS.dark:GetBool(),
	tier = math.Clamp(CONVARS.tier:GetInt(), 1, #SpawnMenu.TIERS),
	paint = CONVARS.paint:GetBool(),
	color = readColor(CONVARS.color:GetString()),
	finish = math.Clamp(CONVARS.finish:GetInt(), 1, #SpawnMenu.FINISHES),
}

local function theme()
	return settings.dark and THEMES.dark or THEMES.light
end

local function createFonts()
	local height = ScrH()
	surface.CreateFont(TITLE_FONT, {font = "Roboto", size = math.max(15, math.Round(height * 0.017)), weight = 700})
	surface.CreateFont(SMALL_FONT, {font = "Roboto", size = math.max(13, math.Round(height * 0.013)), weight = 500})
	surface.CreateFont(TAG_FONT, {font = "Roboto", size = math.max(11, math.Round(height * 0.011)), weight = 800})
end
createFonts()

local function controlHeight()
	return math.max(22, math.Round(ScrH() * CONTROL_SHARE))
end

local function currentPaint()
	return {custom = settings.paint, color = settings.color, finish = settings.finish}
end

local function brandOf(carName)
	if SERVICE_VEHICLES[carName] then return SERVICE_BRAND end
	local firstTwoWords = string.match(carName, "^(%S+ %S+)")
	if firstTwoWords and TWO_WORD_BRANDS[firstTwoWords] then return firstTwoWords end

	return string.match(carName, "^(%S+)") or carName
end

local function speedBandOf(mph)
	if not mph or mph <= 0 then return nil end
	for index, band in ipairs(SPEED_BANDS) do
		if mph >= band.from and mph < band.to then return index, band end
	end
end

local function familyOf(presetId)
	local preset = AudioEngine.EnginePreset and AudioEngine.EnginePreset(presetId)

	return preset and preset.name or tostring(presetId)
end

-- the tier a click spawns: the chosen one, else the highest the car has under it
local function spawnTierOf(car)
	local tiers = scriptTiers[car.script]
	if not tiers then return 1 end
	for tier = settings.tier, 2, -1 do
		if tiers.available[tier] then return tier end
	end

	return 1
end

local function topSpeedOf(car, tier)
	local tiers = scriptTiers[car.script]

	return tiers and tiers.mph[tier or spawnTierOf(car)]
end

local function collectCars()
	if not AudioEngine.Cars then return {} end
	local cars = {}
	for entryId, entry in pairs(list.Get("Vehicles")) do
		local carConfig = SpawnMenu.IsEngineEntry(entry) and isstring(entry.Model)
			and AudioEngine.Cars[string.lower(entry.Model)]
		if carConfig then
			cars[#cars + 1] = {
				entryId = entryId,
				name = entry.Name or carConfig.name,
				model = entry.Model,
				icon = entry.IconOverride, -- the car's photo (sh_perp.lua), nil for the work vehicles
				skin = entry.AudioSkin or 0,
				carName = carConfig.name,
				presetId = carConfig.preset,
				script = entry.AudioPerpScript,
				job = SpawnMenu.IsJobEntry(entry),
				paintable = not SpawnMenu.IsJobEntry(entry) and SpawnMenu.IsPaintableModel(entry.Model),
			}
		end
	end

	return cars
end

local function groupOf(car, grouping)
	if grouping == "speed" then
		local index, band = speedBandOf(topSpeedOf(car))
		if not index then return UNKNOWN_SPEED_LABEL, LAST_GROUP_ORDER end

		return band.label, index
	end
	if grouping == "family" then return familyOf(car.presetId), 0 end
	local brand = brandOf(car.carName)

	return brand, brand == SERVICE_BRAND and LAST_GROUP_ORDER or 0
end

local function matchesSearch(car, search)
	if search == "" then return true end
	local haystack = string.lower(car.name .. " " .. car.carName .. " " .. familyOf(car.presetId))

	return string.find(haystack, search, 1, true) ~= nil
end

local function buildGroups(grouping, search)
	local groupsByLabel, groups = {}, {}
	for _, car in ipairs(collectCars()) do
		if matchesSearch(car, search) then
			local label, order = groupOf(car, grouping)
			local group = groupsByLabel[label]
			if not group then
				group = {label = label, order = order, cars = {}}
				groupsByLabel[label] = group
				groups[#groups + 1] = group
			end
			group.cars[#group.cars + 1] = car
		end
	end
	table.sort(groups, function(first, second)
		if first.order ~= second.order then return first.order < second.order end

		return first.label < second.label
	end)
	local function bySpeedThenName(first, second)
		local firstSpeed, secondSpeed = topSpeedOf(first) or 0, topSpeedOf(second) or 0
		if grouping == "speed" and firstSpeed ~= secondSpeed then return firstSpeed < secondSpeed end

		return first.name < second.name
	end
	for _, group in ipairs(groups) do table.sort(group.cars, bySpeedThenName) end

	return groups
end

local function tooltipOf(car)
	local lines = {car.name}
	if car.job then lines[#lines + 1] = "Job vehicle (" .. car.carName .. "), its own livery" end
	lines[#lines + 1] = "Engine: " .. familyOf(car.presetId)
	local tiers = scriptTiers[car.script]
	for tier, tierInfo in ipairs(SpawnMenu.TIERS) do
		local mph = tiers and tiers.mph[tier]
		if mph and mph > 0 then
			lines[#lines + 1] = string.format("%s: %d mph (%d km/h)", tierInfo.label, math.Round(mph),
				math.Round(mph * SpawnMenu.KMH_PER_MPH))
		elseif tiers and tiers.available[tier] then
			lines[#lines + 1] = tierInfo.label .. ": top speed unknown"
		elseif tiers and tier > 1 then
			lines[#lines + 1] = tierInfo.label .. ": not available"
		end
	end
	if not car.paintable and not car.job then lines[#lines + 1] = "Paint: not on this model" end
	lines[#lines + 1] = tostring(car.script)

	return table.concat(lines, "\n")
end

local function spawnCar(car, tier)
	local now = RealTime()
	if now - lastSpawnAt < SPAWN_DEBOUNCE then return end
	lastSpawnAt = now
	net.Start(SpawnMenu.SPAWN_NET)
	net.WriteString(car.entryId)
	net.WriteUInt((tier or settings.tier) - 1, 2)
	SpawnMenu.WritePaint(currentPaint())
	net.SendToServer()
	surface.PlaySound("ui/buttonclickrelease.wav")
end

local function repaintMyCar()
	net.Start(SpawnMenu.PAINT_NET)
	SpawnMenu.WritePaint(currentPaint())
	net.SendToServer()
	surface.PlaySound("ui/buttonclickrelease.wav")
end

local function paintBox(width, height, fill, border)
	draw.RoundedBox(CORNER, 0, 0, width, height, border or theme().border)
	draw.RoundedBox(CORNER, 1, 1, width - 2, height - 2, fill)
end

local function styleLabel(label, muted, font)
	label:SetTextColor(muted and theme().mutedText or theme().text)
	if font then label:SetFont(font) end
end

-- a flat button drawing its own text (a DButton's text is the engine label's, coloured once)
local function makeButton(parent, text, onClick, isActive)
	local button = parent:Add("DButton")
	button:SetText("")
	button.labelText = text
	button.DoClick = onClick
	button.Paint = function(panel, width, height)
		local colors = theme()
		local active = isActive and isActive()
		local enabled = panel:IsEnabled()
		local fill = colors.input
		if active then
			fill = colors.accent
		elseif enabled and panel:IsHovered() then
			fill = colors.hover
		end
		paintBox(width, height, fill)
		local textColor = active and colors.accentText or (enabled and colors.text or colors.mutedText)
		draw.SimpleText(panel.labelText, SMALL_FONT, width / 2, height / 2, textColor, TEXT_ALIGN_CENTER,
			TEXT_ALIGN_CENTER)
	end

	return button
end

local function styleTextEntry(entry)
	entry:SetFont(SMALL_FONT)
	entry.Paint = function(panel, width, height)
		local colors = theme()
		paintBox(width, height, colors.input, panel:HasFocus() and colors.accent or colors.border)
		if panel:GetText() == "" and not panel:HasFocus() then
			draw.SimpleText(panel:GetPlaceholderText() or "", SMALL_FONT, SPACING + 1, height / 2, colors.mutedText,
				TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
		end
		panel:DrawTextEntryText(colors.text, colors.accent, colors.text)
	end
end

local function styleComboBox(comboBox)
	comboBox:SetTextColor(theme().text)
	comboBox:SetFont(SMALL_FONT)
	comboBox.Paint = function(_, width, height)
		paintBox(width, height, theme().input)
	end
end

local function styleScroll(scroll)
	local bar = scroll:GetVBar()
	bar:SetHideButtons(true)
	bar.Paint = function(_, width, height)
		draw.RoundedBox(CORNER, 0, 0, width, height, theme().panel)
	end
	bar.btnGrip.Paint = function(_, width, height)
		draw.RoundedBox(CORNER, 2, 0, width - 4, height, theme().border)
	end
end

local function sectionTitle(parent, text)
	local title = parent:Add("DLabel")
	title:Dock(TOP)
	title:DockMargin(0, SPACING * 2, 0, SPACING)
	title:SetText(text)
	styleLabel(title, false, TITLE_FONT)
	title:SizeToContentsY()

	return title
end

local function note(parent, text)
	local label = parent:Add("DLabel")
	label:Dock(TOP)
	label:DockMargin(0, SPACING, 0, 0)
	label:SetText(text)
	label:SetWrap(true)
	label:SetAutoStretchVertical(true)
	styleLabel(label, true, SMALL_FONT)

	return label
end

-- tier the tile spawns, top right on the photo, when a tier other than base is chosen
local function paintTierTag(car, width)
	if settings.tier == 1 then return end
	local tier = spawnTierOf(car)
	local text = SpawnMenu.TIERS[tier].short
	surface.SetFont(TAG_FONT)
	local textWidth, textHeight = surface.GetTextSize(text)
	local tagWidth, tagHeight = textWidth + SPACING * 2, textHeight + 2
	local colors = theme()
	local fill = tier == settings.tier and colors.accent or colors.fallbackTag
	local textColor = tier == settings.tier and colors.accentText or color_white
	draw.RoundedBox(CORNER, width - tagWidth - 2, 2, tagWidth, tagHeight, fill)
	draw.SimpleText(text, TAG_FONT, width - tagWidth / 2 - 2, 2 + tagHeight / 2, textColor, TEXT_ALIGN_CENTER,
		TEXT_ALIGN_CENTER)
end

local function headerHeight()
	return math.max(26, math.Round(ScrH() * HEADER_SHARE))
end

-- an open / closed arrow, centred on x, y
local function arrowPoints(x, y, size, expanded)
	local half = size / 2
	if expanded then
		return {{x = x - half, y = y - half / 2}, {x = x + half, y = y - half / 2}, {x = x, y = y + half / 2}}
	end

	return {{x = x - half / 2, y = y - half}, {x = x + half / 2, y = y}, {x = x - half / 2, y = y + half}}
end

-- a group's header: accent stripe, arrow, bold title, the number of cars in a badge on the right
local function paintGroupHeader(header, width, height, group, expanded)
	local colors = theme()
	local fill = header:IsHovered() and colors.hover or colors.header
	draw.RoundedBox(CORNER, 0, 0, width, height, fill)
	draw.RoundedBoxEx(CORNER, 0, 0, HEADER_STRIPE, height, colors.accent, true, false, true, false)
	local arrowSize = math.Round(height * 0.32)
	local arrowX = HEADER_STRIPE + SPACING * 2 + arrowSize / 2
	draw.NoTexture()
	surface.SetDrawColor(colors.text)
	surface.DrawPoly(arrowPoints(arrowX, height / 2, arrowSize, expanded))
	local titleX = arrowX + arrowSize / 2 + SPACING * 2
	draw.SimpleText(group.label, TITLE_FONT, titleX, height / 2, colors.text, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
	local count = tostring(#group.cars)
	surface.SetFont(SMALL_FONT)
	local countWidth, countHeight = surface.GetTextSize(count)
	local badgeWidth, badgeHeight = countWidth + SPACING * 4, countHeight + SPACING
	local badgeX = width - badgeWidth - SPACING * 2
	draw.RoundedBox(badgeHeight / 2, badgeX, (height - badgeHeight) / 2, badgeWidth, badgeHeight, colors.accent)
	draw.SimpleText(count, SMALL_FONT, badgeX + badgeWidth / 2, height / 2, colors.accentText, TEXT_ALIGN_CENTER,
		TEXT_ALIGN_CENTER)
end

local function openTileMenu(car)
	local menu = DermaMenu()
	menu:AddOption("Spawn", function() spawnCar(car) end):SetIcon("icon16/car.png")
	local tiers = scriptTiers[car.script]
	for tier, tierInfo in ipairs(SpawnMenu.TIERS) do
		if tiers and tiers.available[tier] then
			menu:AddOption("Spawn as " .. tierInfo.label, function() spawnCar(car, tier) end):SetIcon("icon16/car_add.png")
		end
	end
	menu:AddOption("Copy spawn command", function()
		SetClipboardText("gm_spawnvehicle " .. car.entryId)
	end):SetIcon("icon16/page_copy.png")
	menu:Open()
end

local function addTile(layout, car)
	local tileSize = math.Round(ScrH() * TILE_SHARE)
	local labelHeight = math.Round(tileSize * LABEL_HEIGHT_SHARE)
	local tile = layout:Add("DPanel")
	tile:SetSize(tileSize, tileSize + labelHeight)
	tile:SetPaintBackground(false)
	local icon
	if car.icon then
		-- the car's photo (cropped from PERP's car site), outlined while hovered
		icon = tile:Add("DImageButton")
		icon:SetImage(car.icon)
		icon.DoRightClick = function() openTileMenu(car) end
		icon.PaintOver = function(panel, width, height)
			if not panel:IsHovered() then return end
			surface.SetDrawColor(theme().accent)
			surface.DrawOutlinedRect(0, 0, width, height, 2)
		end
	else
		icon = tile:Add("SpawnIcon")
		icon:SetModel(car.model, car.skin)
		icon.OpenMenu = function() openTileMenu(car) end
	end
	icon:SetSize(tileSize, tileSize)
	icon:Dock(TOP)
	icon:SetTooltip(tooltipOf(car))
	icon.DoClick = function() spawnCar(car) end
	tile.PaintOver = function(_, width) paintTierTag(car, width) end
	local label = tile:Add("DLabel")
	label:Dock(FILL)
	label:SetText(car.name)
	label:SetContentAlignment(8)
	label:SetWrap(true)
	styleLabel(label, false, SMALL_FONT)
end

local function fillCars(browser)
	local scroll = browser.scroll
	scroll:Clear()
	local search = string.lower(string.Trim(browser.search:GetValue()))
	local groups = buildGroups(CONVARS.group:GetString(), search)
	for _, group in ipairs(groups) do
		local category = scroll:Add("DCollapsibleCategory")
		category:Dock(TOP)
		category:DockMargin(0, 0, 0, SPACING)
		category:SetLabel("")
		category:SetHeaderHeight(headerHeight())
		category.Paint = function(_, width, height)
			draw.RoundedBox(CORNER, 0, 0, width, height, theme().panel)
		end
		category.Header.Paint = function(panel, width, height)
			paintGroupHeader(panel, width, height, group, category:GetExpanded())
		end
		local layout = vgui.Create("DIconLayout")
		layout:SetSpaceX(SPACING)
		layout:SetSpaceY(SPACING)
		layout:DockPadding(SPACING, SPACING, SPACING, SPACING)
		category:SetContents(layout)
		for _, car in ipairs(group.cars) do addTile(layout, car) end
	end
	if #groups == 0 then
		local empty = scroll:Add("DLabel")
		empty:Dock(TOP)
		empty:SetText("No PERP cars match.")
		styleLabel(empty, true)
	end
end

local function refreshCars()
	for browser in pairs(openBrowsers) do
		if IsValid(browser) then fillCars(browser) end
	end
end

local rebuildBrowsers

local function setSetting(key, value, convarValue)
	settings[key] = value
	RunConsoleCommand(CONVARS[key]:GetName(), convarValue or tostring(value))
end

local function addThemeSwitch(bar)
	local height = controlHeight()
	local switch = bar:Add("DButton")
	switch:Dock(RIGHT)
	switch:SetWide(height * 2)
	switch:SetText("")
	switch:SetTooltip("Dark mode")
	switch.DoClick = function()
		setSetting("dark", not settings.dark, settings.dark and "0" or "1")
		rebuildBrowsers()
	end
	switch.Paint = function(_, width, barHeight)
		local colors = theme()
		local trackHeight = math.min(barHeight, height)
		local top = (barHeight - trackHeight) / 2
		draw.RoundedBox(trackHeight / 2, 0, top, width, trackHeight, settings.dark and colors.accent or colors.border)
		local knob = trackHeight - 4
		local knobX = settings.dark and width - knob - 2 or 2
		draw.RoundedBox(knob / 2, knobX, top + 2, knob, knob, colors.input)
	end
	local label = bar:Add("DLabel")
	label:Dock(RIGHT)
	label:DockMargin(SPACING * 4, 0, SPACING * 2, 0)
	label:SetText(settings.dark and "Dark" or "Light")
	styleLabel(label, false, SMALL_FONT)
	label:SizeToContentsX()
end

local function buildTopBar(browser)
	local bar = browser:Add("DPanel")
	bar:Dock(TOP)
	bar:SetTall(controlHeight())
	bar:DockMargin(0, 0, 0, SPACING)
	bar:SetPaintBackground(false)
	local groupLabel = bar:Add("DLabel")
	groupLabel:Dock(LEFT)
	groupLabel:SetText("Group by")
	styleLabel(groupLabel, false, SMALL_FONT)
	groupLabel:SizeToContentsX(SPACING * 2)
	local groupChoice = bar:Add("DComboBox")
	groupChoice:Dock(LEFT)
	groupChoice:SetWide(math.Round(ScrH() * 0.15))
	groupChoice:SetSortItems(false)
	styleComboBox(groupChoice)
	for _, grouping in ipairs(GROUPINGS) do
		groupChoice:AddChoice(grouping.label, grouping.id, grouping.id == CONVARS.group:GetString())
	end
	groupChoice.OnSelect = function(_, _, _, groupingId)
		RunConsoleCommand("audio_engine_spawnmenu_group", groupingId)
		timer.Simple(0, refreshCars)
	end
	addThemeSwitch(bar)
	local search = bar:Add("DTextEntry")
	search:Dock(FILL)
	search:DockMargin(SPACING * 2, 0, 0, 0)
	search:SetPlaceholderText("Search cars...")
	search:SetUpdateOnType(true)
	search:SetValue(browser.searchText or "")
	search.OnValueChange = function(panel)
		browser.searchText = panel:GetValue()
		fillCars(browser)
	end
	styleTextEntry(search)
	browser.search = search
end

local function buildTierSection(side)
	sectionTitle(side, "Vehicle config")
	local row = side:Add("DPanel")
	row:Dock(TOP)
	row:SetTall(controlHeight())
	row:SetPaintBackground(false)
	local buttons = {}
	for tier, tierInfo in ipairs(SpawnMenu.TIERS) do
		local button = makeButton(row, tierInfo.label, function()
			setSetting("tier", tier)
			refreshCars()
		end, function() return settings.tier == tier end)
		button:SetEnabled(tier == 1 or not tiersKnown or anyUpgrades)
		buttons[#buttons + 1] = button
	end
	row.PerformLayout = function(_, width, height)
		local buttonWidth = math.floor((width - SPACING * (#buttons - 1)) / #buttons)
		for index, button in ipairs(buttons) do
			button:SetPos((index - 1) * (buttonWidth + SPACING), 0)
			button:SetSize(buttonWidth, height)
		end
	end
	if tiersKnown and not anyUpgrades then
		note(side, "No upgrade scripts on this server (PERP's vehicle scripts aren't mounted): base only.")
	else
		note(side, "A car without the chosen tier spawns as the highest it has (the tag on its photo).")
	end
end

local function buildPaintSection(side)
	sectionTitle(side, "Paint")
	local custom = side:Add("DCheckBoxLabel")
	custom:Dock(TOP)
	custom:SetText("Custom colour")
	custom:SetChecked(settings.paint)
	custom:SetTextColor(theme().text)
	custom:SetFont(SMALL_FONT)
	custom.OnChange = function(_, checked) setSetting("paint", checked, checked and "1" or "0") end
	local mixer = side:Add("DColorMixer")
	mixer:Dock(TOP)
	mixer:DockMargin(0, SPACING, 0, 0)
	mixer:SetTall(math.Round(ScrH() * MIXER_SHARE))
	mixer:SetPalette(true)
	mixer:SetAlphaBar(false)
	mixer:SetWangs(true)
	mixer:SetColor(settings.color)
	mixer.ValueChanged = function(_, color)
		settings.color = Color(color.r, color.g, color.b)
		if not settings.paint then
			settings.paint = true
			custom:SetChecked(true)
			RunConsoleCommand(CONVARS.paint:GetName(), "1")
		end
		timer.Create("audio_engine/spawnmenu/save-color", COLOR_SAVE_DELAY, 1, function()
			local saved = string.format("%d %d %d", settings.color.r, settings.color.g, settings.color.b)
			RunConsoleCommand(CONVARS.color:GetName(), saved)
		end)
	end
	local finishLabel = side:Add("DLabel")
	finishLabel:Dock(TOP)
	finishLabel:DockMargin(0, SPACING * 2, 0, SPACING)
	finishLabel:SetText("Finish")
	styleLabel(finishLabel, false, SMALL_FONT)
	local finish = side:Add("DComboBox")
	finish:Dock(TOP)
	finish:SetTall(controlHeight())
	finish:SetSortItems(false)
	styleComboBox(finish)
	for index, name in ipairs(SpawnMenu.FINISHES) do finish:AddChoice(name, index, index == settings.finish) end
	finish.OnSelect = function(_, _, _, index) setSetting("finish", index) end
	note(side, "Only the body paint is coloured. Job vehicles keep their livery; work vehicles off TDM models "
		.. "can't be painted.")
	local repaint = makeButton(side, "Repaint my car", repaintMyCar)
	repaint:Dock(TOP)
	repaint:DockMargin(0, SPACING * 2, 0, 0)
	repaint:SetTall(controlHeight())
	repaint:SetTooltip("Puts this paint on the car you sit in or look at (one you spawned or drive)")
end

local function buildSidePanel(browser)
	local side = browser:Add("DScrollPanel")
	side:Dock(RIGHT)
	side:DockMargin(SPACING, 0, 0, 0)
	side.Paint = function(_, width, height)
		draw.RoundedBox(CORNER, 0, 0, width, height, theme().panel)
	end
	styleScroll(side)
	local content = side:GetCanvas()
	content:DockPadding(SPACING * 2, 0, SPACING * 2, SPACING * 2)
	buildTierSection(content)
	buildPaintSection(content)
	note(content, "Click a car to spawn it with these settings; right click for the other tiers.")

	return side
end

local function buildBrowser(browser)
	browser:Clear()
	buildTopBar(browser)
	browser.side = buildSidePanel(browser)
	browser.scroll = browser:Add("DScrollPanel")
	browser.scroll:Dock(FILL)
	styleScroll(browser.scroll)
	fillCars(browser)
	browser:InvalidateLayout(true)
end

rebuildBrowsers = function()
	for browser in pairs(openBrowsers) do
		if IsValid(browser) then buildBrowser(browser) end
	end
end

local function requestCars()
	if carsRequested then return end
	carsRequested = true
	net.Start(SpawnMenu.CARS_NET)
	net.SendToServer()
end

local function readTiers()
	local tiers = {available = {}, mph = {}}
	for tier = 1, #SpawnMenu.TIERS do
		if net.ReadBool() then
			local mph = net.ReadFloat()
			tiers.available[tier] = true
			tiers.mph[tier] = mph > 0 and mph or nil
			if tier > 1 then anyUpgrades = true end
		end
	end

	return tiers
end

net.Receive(SpawnMenu.CARS_NET, function()
	local count = net.ReadUInt(12)
	anyUpgrades = false
	for _ = 1, count do
		local script = net.ReadString()
		scriptTiers[script] = readTiers()
	end
	tiersKnown = true
	rebuildBrowsers()
end)

local function createBrowser(parent)
	local browser = vgui.Create("DPanel", parent)
	browser.Paint = function(_, width, height)
		surface.SetDrawColor(theme().background)
		surface.DrawRect(0, 0, width, height)
	end
	browser:DockPadding(SPACING, SPACING, SPACING, SPACING)
	browser.PerformLayout = function(panel, width)
		if IsValid(panel.side) then panel.side:SetWide(math.Round(width * SIDE_SHARE)) end
	end
	openBrowsers[browser] = true
	requestCars()
	buildBrowser(browser)

	return browser
end

-- a convar changed from the console (the menu's own changes already match)
local function followConvar(key, value)
	if settings[key] == value then return end
	settings[key] = value
	rebuildBrowsers()
end
cvars.AddChangeCallback("audio_engine_spawnmenu_dark", function(_, _, value)
	followConvar("dark", value == "1")
end, "audio_engine/spawnmenu")
cvars.AddChangeCallback("audio_engine_spawnmenu_tier", function(_, _, value)
	followConvar("tier", math.Clamp(tonumber(value) or 1, 1, #SpawnMenu.TIERS))
end, "audio_engine/spawnmenu")
cvars.AddChangeCallback("audio_engine_spawnmenu_paint", function(_, _, value)
	followConvar("paint", value == "1")
end, "audio_engine/spawnmenu")
cvars.AddChangeCallback("audio_engine_spawnmenu_finish", function(_, _, value)
	followConvar("finish", math.Clamp(tonumber(value) or 1, 1, #SpawnMenu.FINISHES))
end, "audio_engine/spawnmenu")

hook.Add("OnScreenSizeChanged", "audio_engine/spawnmenu/fonts", function()
	createFonts()
	rebuildBrowsers()
end)

concommand.Add("audio_engine_spawnmenu", function()
	local frame = vgui.Create("DFrame")
	frame:SetSize(math.Round(ScrW() * WINDOW_SHARE), math.Round(ScrH() * WINDOW_SHARE))
	frame:SetTitle("PERP Cars")
	frame:SetSizable(true)
	frame:Center()
	frame:MakePopup()
	createBrowser(frame):Dock(FILL)
end, nil, "PERP cars grouped by brand, top speed or engine family, with tier and paint")

if spawnmenu and spawnmenu.AddCreationTab then
	spawnmenu.AddCreationTab("PERP Cars", function()
		local background = vgui.Create("DPanel")
		background:SetPaintBackground(false)
		createBrowser(background):Dock(FILL)

		return background
	end, "icon16/car.png", 60)
end

hook.Add("audio_engine/settings", "audio_engine/spawnmenu/list-settings", function(groups)
	groups[#groups + 1] = {title = "Spawn menu", player = CONVAR_NAMES}
end)
