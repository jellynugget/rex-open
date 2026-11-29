-- An in-memory stand-in for the `rex` global that open.lua talks to: the
-- actions, key bindings and modes the module registers, the terminal panes it
-- asks about, the commands it runs, and the list it shows.
--
--   local fake = dofile("test/fake_rex.lua").install()
--   local pane = fake:add_pane{ cwd = "/Users/me/app" }
--   fake.apps["Cursor"] = true        -- `open -Ra Cursor` succeeds
--   fake.remotes["/Users/me/app"] = "git@github.com:me/app.git"
--   fake.answers = { "cursor" }       -- what each rex.ui.pick returns, in turn
--   fake:press("cmd+o", pane)         -- runs the bound action, as Rex would
--   fake.commands                     -- every command run, as argv lists
--
-- Like the real rex, rex.block.call raises for a block that isn't a terminal.

local dir = (debug.getinfo(1, "S").source or ""):gsub("^@", ""):match("^(.*)/[^/]*$") or "."
local json = dofile(dir .. "/json.lua")

local TERMINAL = "com.superlogical.terminal"

local Fake = {}
Fake.__index = Fake

-- Replace the rex global with a new fake. Returns the fake.
function Fake.install()
  local fake = setmetatable({}, Fake)
  fake:reset()
  rex = fake:api()
  return fake
end

function Fake:reset()
  self.bindings = {}     -- [key] = action name, or function
  self.binding_args = {} -- [key] = args table given to rex.bind
  self.actions = {}      -- [name] = the table given to rex.action
  self.modes = {}        -- [name] = options
  self.logs = {}         -- { level, message }
  self.panes = {}        -- [block_id] = { cwd, pwd, creator_name, home }
  self.focused = nil     -- block_id used when a call names no block
  self.commands = {}     -- { argv, opts } for each rex.exec
  self.apps = { }        -- [macOS app name] = true if installed
  self.remotes = {}      -- [dir] = origin URL
  self.failing = {}      -- [argv[1] .. " " .. argv[#argv]] = stderr, to make a command fail
  self.answers = {}      -- what each rex.ui.pick returns; then nil
  self.pick_why = nil    -- reason returned with a nil answer
  self.picks = {}        -- the tables given to rex.ui.pick
  self.queued = {}       -- { name, args } for each rex.client.queue
  self.ui = true         -- false: no rex.ui, like an older Rex
  self.next_id = 0
end

-- Add a terminal pane and focus it. opts: cwd (foreground program's folder),
-- pwd (the file:// URL the shell reported), creator_name, home.
function Fake:add_pane(opts)
  opts = opts or {}
  self.next_id = self.next_id + 1
  local id = "block:" .. self.next_id
  self.panes[id] = {
    cwd = opts.cwd, pwd = opts.pwd,
    creator_name = opts.creator_name or TERMINAL,
    home = opts.home or "/Users/me",
  }
  self.focused = id
  return id
end

-- Run what key is bound to, as Rex does when the key is pressed in pane.
-- Returns the action's result, or false and the error it raised.
function Fake:press(key, pane)
  local b = self.bindings[key]
  if b == nil then return "unbound" end
  local ctx = { block_id = pane, origin = "key" }
  if type(b) == "function" then return b(ctx, { keybinding = key }) end
  return self:run_action(b, self.binding_args[key], ctx)
end

-- Run an action. Returns its result, or false and the error it raised.
function Fake:run_action(name, args, ctx)
  local a = self.actions[name]
  if not a then return false, "no action " .. tostring(name) end
  local ok, result = pcall(a.run, ctx or { block_id = self.focused, origin = "palette" }, args or {})
  if not ok then return false, result end
  return result
end

function Fake:warnings()
  local found = {}
  for _, l in ipairs(self.logs) do
    if l[1] == "warn" then found[#found + 1] = l[2] end
  end
  return found
end

-- The commands run, each joined with spaces, except the app checks and git
-- lookups, which most tests don't care about.
function Fake:opened()
  local found = {}
  for _, c in ipairs(self.commands) do
    local argv = c[1]
    if argv[1] == "open" and argv[2] ~= "-Ra" then found[#found + 1] = table.concat(argv, " ") end
  end
  return found
end

local function result(ok, stdout, stderr)
  return { ok = ok, code = ok and 0 or 1, stdout = stdout or "", stderr = stderr or "" }
end

function Fake:exec(argv, opts)
  self.commands[#self.commands + 1] = { argv, opts or {} }
  local fail = self.failing[argv[1] .. " " .. argv[#argv]]
  if fail then return result(false, "", fail) end
  if argv[1] == "open" and argv[2] == "-Ra" then
    if self.apps[argv[3]] then return result(true) end
    return result(false, "", "Unable to find application named '" .. argv[3] .. "'")
  end
  if argv[1] == "git" then
    local url = self.remotes[(opts or {}).cwd]
    if url then return result(true, url .. "\n") end
    return result(false, "", "fatal: not a git repository")
  end
  return result(true)
end

-- The rex global.
function Fake:api()
  local fake = self
  local api = {
    bind = function(key, target, args)
      fake.bindings[key] = target
      fake.binding_args[key] = args
    end,
    mode = function(name, options) fake.modes[name] = options or {} end,
    action = function(t) fake.actions[t.name] = t end,
    log = function(level, message) fake.logs[#fake.logs + 1] = { level, message } end,
    json = { encode = json.encode, decode = json.decode },
    exec = function(argv, opts) return fake:exec(argv, opts) end,
    client = {
      queue = function(name, args) fake.queued[#fake.queued + 1] = { name, args } end,
    },
    block = {
      call = function(creator, method, args)
        local id = (args and args.block_id) or fake.focused
        local p = fake.panes[id]
        if not p or p.creator_name ~= creator then error("not_found: block " .. tostring(id), 0) end
        if method == "process" then
          if not p.cwd then return { home = p.home } end
          return { home = p.home, foreground = { name = "zsh", cwd = p.cwd } }
        elseif method == "pwd" then
          return { pwd = p.pwd }
        end
        error("unknown method " .. method, 0)
      end,
    },
  }
  -- rex.ui only exists on newer Rex; leave it out when fake.ui is false.
  setmetatable(api, { __index = function(_, k)
    if k == "ui" and fake.ui then
      return {
        pick = function(t)
          fake.picks[#fake.picks + 1] = t
          if #fake.picks > 200 then error("rex.ui.pick called too many times", 0) end
          local answer = table.remove(fake.answers, 1)
          if answer ~= nil then return answer end
          return nil, fake.pick_why or "cancelled"
        end,
      }
    end
  end })
  return api
end

return Fake
