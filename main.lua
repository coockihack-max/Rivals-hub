-- language: Lua, file: main.lua
-- target: Delta / Roblox Rivals
-- v18 MANUAL: Ручное включение/выключение. В лобби полностью заблокировано. Без лагов.

local Players    = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace  = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then
    repeat task.wait(0.1); LocalPlayer = Players.LocalPlayer until LocalPlayer
end

local PlayerGui = LocalPlayer:WaitForChild("PlayerGui", 10)
local Camera    = Workspace.CurrentCamera
local is_running = false
local last_fire  = 0
local orbit_angle = 0
local health_conn = nil
local needs_restore = false
local ui_btn = nil
local ui_status = nil

local CFG = {
    orbit_radius  = 8,
    orbit_speed   = 6,
    orbit_height  = 1.5,
    fire_delay    = 0.13,
    min_safe_dist = 4,
    fall_y_reset  = 50,
    detect_radius = 60, -- Оставляем только для отображения дистанции в UI
}

local TEAMMATES = {}
local confirmed_enemies = {}
local last_hp = {}

-- ═══════════════════════════════════════════════════════
-- 1. ДЕТЕКТ УРОНА И ФРАКЦИЙ (без лагов)
-- ═══════════════════════════════════════════════════════
local function attach_hp_listener(plr, char)
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if not hum then return end
    last_hp[plr.UserId] = hum.Health
    hum.HealthChanged:Connect(function(new_hp)
        local old = last_hp[plr.UserId]
        if old and new_hp < old then
            confirmed_enemies[plr.UserId] = true
            confirmed_enemies[plr.Name] = true
        end
        last_hp[plr.UserId] = new_hp
    end)
end

local function watch_player(plr)
    if plr == LocalPlayer then return end
    if plr.Character then attach_hp_listener(plr, plr.Character) end
    plr.CharacterAdded:Connect(function(char)
        task.wait(0.3)
        attach_hp_listener(plr, char)
    end)
end

for _, plr in ipairs(Players:GetPlayers()) do watch_player(plr) end
Players.PlayerAdded:Connect(watch_player)
Players.PlayerRemoving:Connect(function(plr)
    confirmed_enemies[plr.UserId] = nil
    confirmed_enemies[plr.Name] = nil
    last_hp[plr.UserId] = nil
end)

local function is_teammate(plr)
    if plr == LocalPlayer then return true end
    if confirmed_enemies[plr.UserId] or confirmed_enemies[plr.Name] then return false end
    for _, name in ipairs(TEAMMATES) do
        if plr.Name:lower() == name:lower() then return true end
    end
    if LocalPlayer.Team and plr.Team and LocalPlayer.Team == plr.Team then return true end
    return false
end

local function is_alive(plr)
    if not plr or not plr.Character then return false end
    local hum = plr.Character:FindFirstChildOfClass("Humanoid")
    return hum and hum.Health > 0
end

-- ═══════════════════════════════════════════════════════
-- 2. ПОИСК ЦЕЛИ (вызывается только когда is_running == true)
-- ═══════════════════════════════════════════════════════
local function get_enemy()
    local my_hrp = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    if not my_hrp then return nil, math.huge end
    local closest, min_dist = nil, math.huge
    for _, plr in ipairs(Players:GetPlayers()) do
        if not is_teammate(plr) and is_alive(plr) then
            local hrp = plr.Character:FindFirstChild("HumanoidRootPart")
            if hrp then
                local d = (hrp.Position - my_hrp.Position).Magnitude
                if d < min_dist then min_dist, closest = d, plr end
            end
        end
    end
    return closest, min_dist
end

-- ═══════════════════════════════════════════════════════
-- 3. ЛОББИ И РАУНД
-- ═══════════════════════════════════════════════════════
local function is_in_lobby()
    local phase = Workspace:GetAttribute("RoundPhase")
    if phase then
        local p = tostring(phase):lower()
        if p == "intermission" or p == "lobby" or p == "waiting" then return true end
        if p == "active" or p == "playing" or p == "inprogress" then return false end
        if p == "ended" or p == "gameover" or p == "victory" or p == "defeat" or p == "won" or p == "lost" or p == "win" or p == "lose" then return true end
    end
    -- Если атрибута нет, проверяем наличие врагов в радиусе
    for _, plr in ipairs(Players:GetPlayers()) do
        if not is_teammate(plr) and is_alive(plr) then return false end
    end
    return true
end

-- ═══════════════════════════════════════════════════════
-- 4. ГОДМОУД И ЗАЩИТА
-- ═══════════════════════════════════════════════════════
local function apply_godmode()
    local char = LocalPlayer.Character
    if not char then return end
    if not char:FindFirstChild("GodField") then
        local ff = Instance.new("ForceField")
        ff.Name = "GodField"; ff.Visible = false; ff.Parent = char
    end
    for _, part in ipairs(char:GetDescendants()) do
        if part:IsA("BasePart") then part.CanTouch = false end
    end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if hum and hum.Health < hum.MaxHealth then hum.Health = hum.MaxHealth end
end

local function setup_health_guard()
    if health_conn then health_conn:Disconnect(); health_conn = nil end
    local char = LocalPlayer.Character
    if not char then return end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum then return end
    health_conn = hum.HealthChanged:Connect(function(hp)
        if is_running and hp < hum.MaxHealth then hum.Health = hum.MaxHealth end
    end)
end

local function restore_character()
    if health_conn then health_conn:Disconnect(); health_conn = nil end
    local char = LocalPlayer.Character
    if not char then return end
    local ff = char:FindFirstChild("GodField")
    if ff then ff:Destroy() end
    for _, part in ipairs(char:GetDescendants()) do
        if part:IsA("BasePart") then part.CanTouch = true end
    end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if hum then
        pcall(function() hum.WalkSpeed = 16; hum.JumpPower = 50 end)
    end
end

-- ═══════════════════════════════════════════════════════
-- 5. КАМЕРА
-- ═══════════════════════════════════════════════════════
RunService.RenderStepped:Connect(function()
    if not is_running then return end
    local target = get_enemy()
    if target and Camera then
        local t_hrp = target.Character and target.Character:FindFirstChild("HumanoidRootPart")
        if t_hrp then
            Camera.CFrame = CFrame.lookAt(Camera.CFrame.Position, t_hrp.Position + Vector3.new(0, 1.5, 0))
        end
    end
end)

-- ═══════════════════════════════════════════════════════
-- 6. ОСНОВНОЙ ЦИКЛ (только если кнопка нажата)
-- ═══════════════════════════════════════════════════════
task.spawn(function()
    while task.wait(0.05) do
        if not is_running then continue end
        if is_in_lobby() then continue end
        
        local target, dist = get_enemy()
        if not target then continue end
        
        local my_char = LocalPlayer.Character
        local my_hrp = my_char and my_char:FindFirstChild("HumanoidRootPart")
        local t_hrp = target.Character and target.Character:FindFirstChild("HumanoidRootPart")
        if not my_hrp or not t_hrp then continue end
        
        apply_godmode()
        
        orbit_angle = orbit_angle + (CFG.orbit_speed * 0.05)
        if orbit_angle > math.pi * 2 then orbit_angle = orbit_angle - (math.pi * 2) end
        
        local new_pos = t_hrp.Position + Vector3.new(
            math.cos(orbit_angle) * CFG.orbit_radius,
            CFG.orbit_height,
            math.sin(orbit_angle) * CFG.orbit_radius
        )
        if new_pos.Y < CFG.fall_y_reset then
            new_pos = Vector3.new(new_pos.X, t_hrp.Position.Y + 2, new_pos.Z)
        end
        
        my_hrp.CFrame = CFrame.lookAt(new_pos, t_hrp.Position + Vector3.new(0, 1.5, 0))
        
        local now = tick()
        if now - last_fire < CFG.fire_delay then continue end
        if dist and dist < CFG.min_safe_dist then continue end
        
        local tool = my_char:FindFirstChildOfClass("Tool")
        if not tool then
            local bp = LocalPlayer:FindFirstChild("Backpack")
            if bp then tool = bp:FindFirstChildOfClass("Tool") end
        end
        if tool then
            pcall(function() tool:Activate() end)
            last_fire = now
        end
    end
end)

-- ═══════════════════════════════════════════════════════
-- 7. UI (Ручная кнопка)
-- ═══════════════════════════════════════════════════════
if PlayerGui then
    local old = PlayerGui:FindFirstChild("rivals_btn")
    if old then old:Destroy() end

    local gui = Instance.new("ScreenGui")
    gui.Name = "rivals_btn"
    gui.ResetOnSpawn = false
    gui.Parent = PlayerGui

    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(0, 180, 0, 50)
    btn.Position = UDim2.new(0, 20, 0, 150)
    btn.BackgroundColor3 = Color3.fromRGB(40, 40, 40)
    btn.TextColor3 = Color3.fromRGB(255, 255, 255)
    btn.Font = Enum.Font.GothamBold
    btn.TextSize = 15
    btn.Text = "KILL: OFF"
    btn.Parent = gui
    ui_btn = btn

    local c1 = Instance.new("UICorner"); c1.CornerRadius = UDim.new(0, 8); c1.Parent = btn

    -- Обработчик нажатия
    btn.MouseButton1Click:Connect(function()
        if is_in_lobby() then
            btn.Text = "ВЫ В ЛОББИ"
            task.delay(1.5, function()
                if btn and btn.Parent then
                    btn.Text = (is_running and "KILL: ON" or "KILL: OFF")
                end
            end)
            return
        end
        
        is_running = not is_running
        if is_running then
            btn.Text = "KILL: ON"
            btn.BackgroundColor3 = Color3.fromRGB(200, 40, 40)
            setup_health_guard()
        else
            btn.Text = "KILL: OFF"
            btn.BackgroundColor3 = Color3.fromRGB(40, 40, 40)
            needs_restore = true
        end
    end)

    -- Легкий цикл обновления (без поиска врагов, чтобы не лагало)
    task.spawn(function()
        while true do
            task.wait(0.5)
            if not btn or not btn.Parent then continue end
            
            if is_in_lobby() then
                if is_running then
                    is_running = false
                    needs_restore = true
                end
                btn.Text = "ВЫ В ЛОББИ"
                btn.BackgroundColor3 = Color3.fromRGB(80, 80, 80)
            else
                if not is_running then
                    btn.Text = "KILL: OFF"
                    btn.BackgroundColor3 = Color3.fromRGB(40, 40, 40)
                end
            end
            
            if needs_restore then
                needs_restore = false
                pcall(restore_character)
            end
        end
    end)
end

LocalPlayer.CharacterAdded:Connect(function()
    task.wait(0.5); setup_health_guard()
end)

print("[rivals] v18 MANUAL loaded. Lag-free.")
