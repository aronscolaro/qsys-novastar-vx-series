-- Minimal, deterministic Q-SYS runtime used by the Lua unit tests.
-- It intentionally models only the APIs used by this plugin.

local Stub = {
  now = 0,
  timers = {},
  sockets = {},
  logs = {},
}

local function removeTimer(timer)
  for i = #Stub.timers, 1, -1 do
    if Stub.timers[i] == timer then
      table.remove(Stub.timers, i)
    end
  end
end

local function schedule(timer, seconds, repeating)
  removeTimer(timer)
  timer.period = tonumber(seconds) or 0
  timer.due = Stub.now + timer.period
  timer.repeating = repeating == true
  timer.running = true
  table.insert(Stub.timers, timer)
end

Timer = {}

function Timer.Now()
  return Stub.now
end

function Timer.New()
  local timer = { EventHandler = nil, running = false }

  function timer:Start(seconds)
    schedule(self, seconds, true)
  end

  function timer:Stop()
    self.running = false
    removeTimer(self)
  end

  function timer:Fire()
    if type(self.EventHandler) == "function" then
      self.EventHandler(self)
    end
  end

  return timer
end

function Timer.CallAfter(callback, seconds)
  local timer = Timer.New()
  timer.EventHandler = callback
  schedule(timer, seconds, false)
  return timer
end

function Stub.Advance(seconds)
  local target = Stub.now + (tonumber(seconds) or 0)
  local guard = 0

  while true do
    local nextTimer = nil
    for _, timer in ipairs(Stub.timers) do
      if timer.running and timer.due <= target and
          (not nextTimer or timer.due < nextTimer.due) then
        nextTimer = timer
      end
    end

    if not nextTimer then break end
    guard = guard + 1
    assert(guard < 10000, "timer loop did not settle")

    Stub.now = nextTimer.due
    removeTimer(nextTimer)
    local repeating = nextTimer.repeating
    local period = nextTimer.period
    if not repeating then nextTimer.running = false end

    if type(nextTimer.EventHandler) == "function" then
      nextTimer.EventHandler(nextTimer)
    end

    if repeating and nextTimer.running then
      schedule(nextTimer, period, true)
    end
  end

  Stub.now = target
end

function Stub.RunPending()
  Stub.Advance(0)
end

local function newControl(name)
  local control = {
    Name = name,
    String = "",
    Value = 0,
    Boolean = false,
    Position = 0,
    Choices = {},
    IsDisabled = false,
    IsInvisible = false,
    EventHandler = nil,
  }

  function control:Trigger(value)
    if type(value) == "string" then
      self.String = value
    elseif type(value) == "boolean" then
      self.Boolean = value
      self.Value = value and 1 or 0
    elseif value ~= nil then
      self.Value = value
      self.Position = value
      self.Boolean = value ~= 0
    end
    if type(self.EventHandler) == "function" then
      self.EventHandler(self)
    end
  end

  return control
end

Controls = setmetatable({}, {
  __index = function(t, name)
    local control = newControl(name)
    rawset(t, name, control)
    return control
  end,
})

TcpSocket = {
  Events = {
    Connected = "Connected",
    Reconnect = "Reconnect",
    Data = "Data",
    Closed = "Closed",
    Error = "Error",
    Timeout = "Timeout",
  },
}

function TcpSocket.New()
  local socket = {
    EventHandler = nil,
    IsConnected = false,
    writes = {},
    reads = {},
    connectCalls = {},
    disconnectCalls = 0,
    readBuffer = "",
    BufferLength = 0,
  }

  function socket:Connect(host, port)
    table.insert(self.connectCalls, { host = host, port = port })
    self.host = host
    self.port = port
  end

  function socket:Disconnect()
    self.disconnectCalls = self.disconnectCalls + 1
    self.IsConnected = false
  end

  function socket:Write(data)
    table.insert(self.writes, data)
    return #data
  end

  function socket:Read(length)
    length = math.min(tonumber(length) or #self.readBuffer, #self.readBuffer)
    local result = self.readBuffer:sub(1, length)
    self.readBuffer = self.readBuffer:sub(length + 1)
    self.BufferLength = #self.readBuffer
    table.insert(self.reads, result)
    return result
  end

  function socket:Search(delimiter)
    local first, last = self.readBuffer:find(delimiter, 1, true)
    if not first then return nil end
    local result = self.readBuffer:sub(1, last)
    self.readBuffer = self.readBuffer:sub(last + 1)
    self.BufferLength = #self.readBuffer
    return result
  end

  function socket:Emit(event, errorText)
    if event == TcpSocket.Events.Connected then self.IsConnected = true end
    if event == TcpSocket.Events.Closed or event == TcpSocket.Events.Error or
        event == TcpSocket.Events.Timeout then
      self.IsConnected = false
    end
    if type(self.EventHandler) == "function" then
      self.EventHandler(self, event, errorText)
    end
  end

  function socket:EmitConnected()
    self:Emit(TcpSocket.Events.Connected)
  end

  function socket:Feed(data)
    self.readBuffer = self.readBuffer .. data
    self.BufferLength = #self.readBuffer
    self:Emit(TcpSocket.Events.Data)
  end

  table.insert(Stub.sockets, socket)
  return socket
end

function Stub.Reset()
  Stub.now = 0
  Stub.timers = {}
  Stub.sockets = {}
  Stub.logs = {}
  Controls = setmetatable({}, {
    __index = function(t, name)
      local control = newControl(name)
      rawset(t, name, control)
      return control
    end,
  })
end

function Stub.LastSocket()
  return Stub.sockets[#Stub.sockets]
end

function Stub.InstallControls(definitions)
  Controls = {}
  local function applyDefault(control, value)
    if value == nil then return end
    if type(value) == "string" then
      control.String = value
    elseif type(value) == "boolean" then
      control.Boolean = value
      control.Value = value and 1 or 0
    else
      control.Value = value
      control.Position = value
    end
  end
  for _, definition in ipairs(definitions or {}) do
    local count = definition.Count or 1
    if count > 1 then
      local controls = {}
      for index = 1, count do
        controls[index] = newControl(definition.Name .. " " .. index)
        applyDefault(controls[index], definition.DefaultValue)
      end
      Controls[definition.Name] = controls
    else
      Controls[definition.Name] = newControl(definition.Name)
      applyDefault(Controls[definition.Name], definition.DefaultValue)
    end
  end
  return Controls
end

function Stub.Log(level, message)
  table.insert(Stub.logs, { level = level, message = tostring(message) })
end

Log = {
  Message = function(message) Stub.Log("message", message) end,
  Warning = function(message) Stub.Log("warning", message) end,
  Error = function(message) Stub.Log("error", message) end,
}

System = { IsEmulating = true }

return Stub
