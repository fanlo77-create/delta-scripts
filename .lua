-- TSB Optimizer + Hitbox Roja Agrupada (250m + FOV + Fusión >5) + Mouse Tablet M1 (Delta / Móvil)
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local CoreGui = game:GetService("CoreGui")
local Debris = game:GetService("Debris")

local lp = Players.LocalPlayer

local config = {
	fpsBoost = true,
	replaceVfxWithRedBox = true,
	autoM1 = false,
	holdToM1 = true,
	m1Delay = 0.08,
	maxDistance = 250,
	boxDuration = 0.65,
	redBoxTransparency = 0.65,
	clusterThreshold = 5,
	clusterRadius = 28,
	clusterWindow = 0.35,
	largeAttackMagnitude = 45
}

local isHoldingMouse = false
local lastM1Tick = 0
local activeGui = nil
local activeClusters = {}

-- 1. Optimizacion de graficos y FPS (sin alterar animaciones ni velocidad)
local function applyFpsOptimization()
	pcall(function()
		Lighting.GlobalShadows = false
		Lighting.FogEnd = 9e9
		Lighting.Brightness = 1
		for _, v in ipairs(Lighting:GetChildren()) do
			if v:IsA("PostEffect") or v:IsA("Atmosphere") or v:IsA("Sky") then
				v.Enabled = false
			end
		end
	end)

	local function simplifyPart(obj)
		local char = lp.Character
		if obj:IsA("BasePart") and (not char or not obj:IsDescendantOf(char)) then
			obj.CastShadow = false
			if obj.Material ~= Enum.Material.ForceField then
				obj.Material = Enum.Material.SmoothPlastic
			end
		elseif obj:IsA("Decal") or obj:IsA("Texture") then
			obj.Transparency = 1
		end
	end

	Workspace.DescendantAdded:Connect(function(obj)
		if config.fpsBoost then
			task.defer(simplifyPart, obj)
		end
	end)
end

-- 2. Filtros de distancia (<= 250) y campo de vision de camara
local function isWithinRangeAndView(part)
	if not part or not part:IsA("BasePart") or not part.Parent then
		return false
	end

	local cam = Workspace.CurrentCamera
	local char = lp.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local originPos = (root and root.Position) or (cam and cam.CFrame.Position)

	if not originPos then
		return false
	end

	if (part.Position - originPos).Magnitude > config.maxDistance then
		return false
	end

	if cam then
		local _, onScreen = cam:WorldToViewportPoint(part.Position)
		if not onScreen then
			return false
		end
	end

	return true
end

local function isAttackEffectObject(obj)
	local name = obj.Name:lower()
	local parentName = obj.Parent and obj.Parent.Name:lower() or ""

	if parentName == "thrown" or parentName == "effects" or parentName == "vfx" or parentName == "fx" then
		return true
	end
	if name:find("hitbox") or name:find("slash") or name:find("wave") or name:find("blast")
		or name:find("aura") or name:find("vfx") or name:find("fx") or name:find("shock")
		or name:find("beam") or name:find("explosion") or name:find("punch") or name:find("kick") then
		return true
	end
	return false
end

local function computeBounds(parts, fallbackPart)
	local minV = Vector3.new(math.huge, math.huge, math.huge)
	local maxV = Vector3.new(-math.huge, -math.huge, -math.huge)
	local validCount = 0

	for _, p in ipairs(parts) do
		if p and p.Parent and p:IsA("BasePart") then
			local half = p.Size * 0.5
			local pos = p.Position
			minV = Vector3.new(
				math.min(minV.X, pos.X - half.X),
				math.min(minV.Y, pos.Y - half.Y),
				math.min(minV.Z, pos.Z - half.Z)
			)
			maxV = Vector3.new(
				math.max(maxV.X, pos.X + half.X),
				math.max(maxV.Y, pos.Y + half.Y),
				math.max(maxV.Z, pos.Z + half.Z)
			)
			validCount += 1
		end
	end

	if validCount == 0 and fallbackPart and fallbackPart.Parent then
		return fallbackPart.CFrame, fallbackPart.Size
	end

	local center = (minV + maxV) * 0.5
	local size = Vector3.new(
		math.max(maxV.X - minV.X, 1),
		math.max(maxV.Y - minV.Y, 1),
		math.max(maxV.Z - minV.Z, 1)
	)
	return CFrame.new(center), size
end

local function destroySingleAdornments(part)
	if not part then return end
	local b = part:FindFirstChild("SingleRedBox")
	local o = part:FindFirstChild("SingleRedOutline")
	if b then b:Destroy() end
	if o then o:Destroy() end
end

local function createSingleAdornments(part)
	if not part or not part.Parent or part:FindFirstChild("SingleRedBox") then return end

	local box = Instance.new("BoxHandleAdornment")
	box.Name = "SingleRedBox"
	box.Adornee = part
	box.AlwaysOnTop = false
	box.ZIndex = 5
	box.Size = part.Size
	box.Color3 = Color3.fromRGB(255, 35, 35)
	box.Transparency = config.redBoxTransparency
	box.Parent = part

	local outline = Instance.new("SelectionBox")
	outline.Name = "SingleRedOutline"
	outline.Adornee = part
	outline.Color3 = Color3.fromRGB(255, 0, 0)
	outline.LineThickness = 0.04
	outline.Transparency = 0.25
	outline.Parent = part

	Debris:AddItem(box, config.boxDuration)
	Debris:AddItem(outline, config.boxDuration)
end

local function ensureClusterVisuals(cluster)
	if not cluster.anchor or not cluster.anchor.Parent then
		local anchor = Instance.new("Part")
		anchor.Name = "MergedRedClusterAnchor"
		anchor.Anchored = true
		anchor.CanCollide = false
		anchor.CanQuery = false
		anchor.CanTouch = false
		anchor.Transparency = 1
		anchor.Size = Vector3.one
		anchor.Parent = Workspace
		cluster.anchor = anchor
		Debris:AddItem(anchor, config.boxDuration + 0.15)
	end

	local cf, sz = computeBounds(cluster.parts, cluster.anchor)
	cluster.anchor.CFrame = cf
	cluster.anchor.Size = sz

	if not cluster.box then
		local box = Instance.new("BoxHandleAdornment")
		box.Name = "MergedRedBox"
		box.Adornee = cluster.anchor
		box.AlwaysOnTop = false
		box.ZIndex = 6
		box.Size = sz
		box.Color3 = Color3.fromRGB(255, 25, 25)
		box.Transparency = math.clamp(config.redBoxTransparency - 0.1, 0.2, 0.85)
		box.Parent = cluster.anchor
		cluster.box = box
		Debris:AddItem(box, config.boxDuration + 0.15)
	else
		cluster.box.Size = sz
	end

	if not cluster.outline then
		local outline = Instance.new("SelectionBox")
		outline.Name = "MergedRedOutline"
		outline.Adornee = cluster.anchor
		outline.Color3 = Color3.fromRGB(255, 0, 0)
		outline.LineThickness = 0.08
		outline.Transparency = 0.15
		outline.Parent = cluster.anchor
		cluster.outline = outline
		Debris:AddItem(outline, config.boxDuration + 0.15)
	end
end

local function findOrCreateCluster(part)
	local now = os.clock()
	local bestCluster = nil
	local bestDist = config.clusterRadius

	for i = #activeClusters, 1, -1 do
		local c = activeClusters[i]
		if not c.anchor or not c.anchor.Parent or (now - c.createdAt) > (config.boxDuration + 0.25) then
			table.remove(activeClusters, i)
		elseif (now - c.lastAddedAt) <= config.clusterWindow then
			local d = (part.Position - c.anchor.Position).Magnitude
			if d <= bestDist then
				bestDist = d
				bestCluster = c
			end
		end
	end

	if not bestCluster then
		bestCluster = {
			createdAt = now,
			lastAddedAt = now,
			parts = {},
			merged = false,
			anchor = nil,
			box = nil,
			outline = nil
		}
		table.insert(activeClusters, bestCluster)
	end

	bestCluster.lastAddedAt = now
	table.insert(bestCluster.parts, part)
	return bestCluster
end

local function processGroupedHitbox(part)
	if not part or not part:IsA("BasePart") or not part.Parent then return end
	if part.Name == "MergedRedClusterAnchor" then return end

	if part.Size.Magnitude > 110 or (part.Size.Y < 0.25 and part.Size.X > 55) then
		return
	end

	if not isWithinRangeAndView(part) then
		return
	end

	part.Transparency = 1
	part.CastShadow = false

	local cluster = findOrCreateCluster(part)
	local isLargeSingle = part.Size.Magnitude >= config.largeAttackMagnitude

	if #cluster.parts > config.clusterThreshold or isLargeSingle then
		cluster.merged = true
		for _, p in ipairs(cluster.parts) do
			destroySingleAdornments(p)
		end
		ensureClusterVisuals(cluster)
	elseif not cluster.merged then
		createSingleAdornments(part)
	else
		ensureClusterVisuals(cluster)
	end
end

local function processAttackVfx(obj)
	if not config.replaceVfxWithRedBox then return end
	if not obj or not obj.Parent then return end

	local char = lp.Character
	if char and obj:IsDescendantOf(char) then
		if obj:IsA("BasePart") and (obj.Name == "HumanoidRootPart" or obj.Name == "Head" or obj.Name:find("Torso") or obj.Name:find("Arm") or obj.Name:find("Leg")) then
			return
		end
	end

	if obj:IsA("ParticleEmitter") or obj:IsA("Trail") or obj:IsA("Beam") or obj:IsA("Smoke") or obj:IsA("Fire") or obj:IsA("Sparkles") then
		obj.Enabled = false
		return
	elseif obj:IsA("PointLight") or obj:IsA("SpotLight") or obj:IsA("SurfaceLight") then
		obj.Enabled = false
		return
	elseif obj:IsA("Explosion") then
		obj.Visible = false
		return
	end

	if isAttackEffectObject(obj) then
		if obj:IsA("SpecialMesh") or obj:IsA("FileMesh") then
			obj.Scale = Vector3.zero
		elseif obj:IsA("BasePart") then
			processGroupedHitbox(obj)
		end
	end
end

-- 3. Ejecucion de M1 compatible con mouse de tablet / Delta
local function isPointerOverOurMenu(pos)
	if not activeGui then return false end
	local main = activeGui:FindFirstChild("MainFrame")
	if not main or not main.Visible then return false end
	local p0 = main.AbsolutePosition
	local p1 = p0 + main.AbsoluteSize
	return pos.X >= p0.X and pos.X <= p1.X and pos.Y >= p0.Y and pos.Y <= p1.Y
end

local function triggerM1()
	local now = os.clock()
	if (now - lastM1Tick) < config.m1Delay then return end
	lastM1Tick = now

	local char = lp.Character
	if char then
		local tool = char:FindFirstChildOfClass("Tool")
		if tool then
			pcall(function()
				tool:Activate()
			end)
		end

		for _, obj in ipairs(char:GetDescendants()) do
			if obj:IsA("RemoteEvent") then
				local n = obj.Name:lower()
				if n:find("punch") or n:find("m1") or n:find("attack") or n:find("combat") or n:find("hit") then
					pcall(function()
						obj:FireServer()
					end)
				end
			end
		end
	end

	if type(mouse1click) == "function" then
		pcall(mouse1click)
	end

	pcall(function()
		local vim = game:GetService("VirtualInputManager")
		local cam = Workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(800, 600)
		vim:SendMouseButtonEvent(vp.X * 0.5, vp.Y * 0.5, 0, true, game, 1)
		task.delay(0.02, function()
			pcall(function()
				vim:SendMouseButtonEvent(vp.X * 0.5, vp.Y * 0.5, 0, false, game, 1)
			end)
		end)
	end)
end

UserInputService.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		if isPointerOverOurMenu(input.Position) then
			return
		end
		isHoldingMouse = true
		if config.holdToM1 then
			triggerM1()
		end
	end
end)

UserInputService.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		isHoldingMouse = false
	end
end)

RunService.Heartbeat:Connect(function()
	if config.autoM1 or (config.holdToM1 and isHoldingMouse) then
		triggerM1()
	end
end)

Workspace.DescendantAdded:Connect(function(desc)
	task.defer(processAttackVfx, desc)
end)

if config.fpsBoost then
	applyFpsOptimization()
end

-- Menu flotante tactil
local function getGuiParent()
	local okCore, core = pcall(function() return CoreGui end)
	if okCore and core then
		local test = Instance.new("ScreenGui")
		local ok = pcall(function() test.Parent = core end)
		test:Destroy()
		if ok then return core end
	end
	return lp:FindFirstChildOfClass("PlayerGui") or lp:WaitForChild("PlayerGui", 10)
end

local function createMenu()
	local parentGui = getGuiParent()
	if not parentGui then return end

	local old = parentGui:FindFirstChild("TsbCombatGui")
	if old then old:Destroy() end

	local sg = Instance.new("ScreenGui")
	sg.Name = "TsbCombatGui"
	sg.ResetOnSpawn = false
	sg.IgnoreGuiInset = true
	sg.DisplayOrder = 10000
	sg.Parent = parentGui
	activeGui = sg

	local main = Instance.new("Frame")
	main.Name = "MainFrame"
	main.Size = UDim2.fromOffset(215, 148)
	main.Position = UDim2.fromOffset(20, 110)
	main.BackgroundColor3 = Color3.fromRGB(18, 20, 26)
	main.BorderSizePixel = 0
	main.Active = true
	main.Parent = sg

	local drag, dInput, dStart, sPos = false, nil, Vector2.zero, main.Position
	main.InputBegan:Connect(function(inp)
		if inp.UserInputType == Enum.UserInputType.Touch or inp.UserInputType == Enum.UserInputType.MouseButton1 then
			drag = true
			dStart = inp.Position
			sPos = main.Position
			inp.Changed:Connect(function()
				if inp.UserInputState == Enum.UserInputState.End then drag = false end
			end)
		end
	end)
	main.InputChanged:Connect(function(inp)
		if inp.UserInputType == Enum.UserInputType.Touch or inp.UserInputType == Enum.UserInputType.MouseMovement then
			dInput = inp
		end
	end)
	UserInputService.InputChanged:Connect(function(inp)
		if drag and inp == dInput then
			local delta = inp.Position - dStart
			main.Position = UDim2.fromOffset(sPos.X.Offset + delta.X, sPos.Y.Offset + delta.Y)
		end
	end)

	local title = Instance.new("TextLabel")
	title.Size = UDim2.new(1, -12, 0, 20)
	title.Position = UDim2.fromOffset(6, 4)
	title.BackgroundTransparency = 1
	title.TextColor3 = Color3.fromRGB(255, 255, 255)
	title.TextSize = 11
	title.Font = Enum.Font.GothamBold
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Text = "TSB MERGED HITBOX + M1"
	title.Parent = main

	local function makeBtn(text, yPos, initialState, callback)
		local btn = Instance.new("TextButton")
		btn.Size = UDim2.new(1, -12, 0, 26)
		btn.Position = UDim2.fromOffset(6, yPos)
		btn.BackgroundColor3 = initialState and Color3.fromRGB(35, 135, 70) or Color3.fromRGB(140, 45, 45)
		btn.TextColor3 = Color3.fromRGB(255, 255, 255)
		btn.TextSize = 10
		btn.Font = Enum.Font.GothamBold
		btn.Text = text .. (initialState and ": ON" or ": OFF")
		btn.Parent = main

		btn.MouseButton1Click:Connect(function()
			local newState = callback()
			btn.Text = text .. (newState and ": ON" or ": OFF")
			btn.BackgroundColor3 = newState and Color3.fromRGB(35, 135, 70) or Color3.fromRGB(140, 45, 45)
		end)
		return btn
	end

	makeBtn("FPS BOOST", 28, config.fpsBoost, function()
		config.fpsBoost = not config.fpsBoost
		if config.fpsBoost then applyFpsOptimization() end
		return config.fpsBoost
	end)

	makeBtn("FUSION HITBOX (>5)", 58, config.replaceVfxWithRedBox, function()
		config.replaceVfxWithRedBox = not config.replaceVfxWithRedBox
		return config.replaceVfxWithRedBox
	end)

	makeBtn("CLIC / MANTENER M1", 88, config.holdToM1, function()
		config.holdToM1 = not config.holdToM1
		return config.holdToM1
	end)

	makeBtn("AUTO M1 CONTINUO", 118, config.autoM1, function()
		config.autoM1 = not config.autoM1
		return config.autoM1
	end)
end

createMenu()
