-- open.lua: open the focused pane's folder in Finder, an editor, or GitHub.
--
-- Press cmd+o to choose an app from a list, and open the focused terminal
-- pane's folder in it. Press cmd+shift+o to open the folder in your default
-- app (Finder unless you choose another) without the list. When the folder is
-- in a git repository whose origin is on GitHub, the list also has "Open on
-- GitHub", which opens the repository in your web browser.
--
-- Change the keys, the default app and the apps in the list with
-- "Open: Settings…" in the command palette, or "Settings…" at the end of the
-- list. They are saved in .open-settings.json in Rex's config folder, and
-- take the place of the same options in init.lua.
--
-- Install: run ./install.sh from the rex-open repo (see README.md), or put
-- this file in Rex's config folder, add this line to init.lua, then run
-- `rex config reload`:
--
--   require("open").setup()
--
-- Options, all optional:
--
--   require("open").setup{
--     pick_key = "cmd+o",            -- shows the list of apps
--     default_key = "cmd+shift+o",   -- opens the folder in the default app
--     default = "finder",            -- the default app, or "github"
--     github = true,                 -- offer "Open on GitHub" in the list
--     apps = {                       -- add apps, or turn built-in ones off
--       nova = { title = "Nova", app = "Nova", key = "n" },
--       xcode = false,
--     },
--   }

local M = {}

local TERMINAL = "com.superlogical.terminal"
local MODE = "open"  -- the key mode used when the list can't be shown

-- The apps Rex can open a folder in, in the order the list shows them.
--   title  what the list and the command palette call it
--   app    the macOS app name, for `open -a APP FOLDER`
--   cmd    instead of app: a command; the folder is added at the end, or
--          replaces an argument that is exactly "{dir}"
--   key    the key that picks the app when the list falls back to a key mode
local BUILTIN_ORDER = {
  "finder", "vscode", "cursor", "windsurf", "zed", "sublime",
  "xcode", "intellij", "webstorm", "phpstorm",
}
local BUILTIN = {
  finder = { title = "Finder", cmd = { "open" }, key = "f", icon = "folder" },
  vscode = { title = "VS Code", app = "Visual Studio Code", key = "v" },
  cursor = { title = "Cursor", app = "Cursor", key = "c" },
  windsurf = { title = "Windsurf", app = "Windsurf", key = "w" },
  zed = { title = "Zed", app = "Zed", key = "z" },
  sublime = { title = "Sublime Text", app = "Sublime Text", key = "s" },
  xcode = { title = "Xcode", app = "Xcode", key = "x" },
  intellij = { title = "IntelliJ IDEA", app = "IntelliJ IDEA", key = "j" },
  webstorm = { title = "WebStorm", app = "WebStorm", key = "e" },
  phpstorm = { title = "PhpStorm", app = "PhpStorm", key = "p" },
}
local GITHUB = "github"
local GITHUB_KEY = "g"
local SETTINGS_ITEM = "__settings"  -- the "Settings…" item at the end of the list
local NEED_UI = "Settings need a newer Rex server. Choose Restart Server\226\128\166 in the "
  .. "command palette, then try again."

-- Option name -> { the types it accepts, its default }.
local OPTIONS = {
  default = { types = { string = true }, default = "finder" },
  pick_key = { types = { string = true, boolean = true }, default = "cmd+o" },
  default_key = { types = { string = true, boolean = true }, default = "cmd+shift+o" },
  github = { types = { boolean = true }, default = true },
  apps = { types = { table = true }, default = {} },
  settings_file = { types = { string = true } },  -- where settings are saved; for tests
}

local opts = nil      -- the options in use: init.lua's, then the saved settings
local code_opts = nil -- the checked options from init.lua
local saved = {}      -- the settings saved from Open: Settings…
local apps = {}       -- [name] = app spec, for every app that is turned on
local order = {}      -- app names, in list order
local installed = {}  -- [name] = true or false, once checked

local function warn(message)
  if rex and rex.log then rex.log("warn", "open: " .. message) end
end

-- Fail the action with a message Rex shows and logs.
local function fail(message)
  warn(message)
  error(message, 0)
end

-- A key in Rex's binding syntax, written the way macOS menus show it, such
-- as "⇧⌘O" for "cmd+shift+o".
local MOD_SYMBOLS = {
  ctrl = "\226\140\131", alt = "\226\140\165", opt = "\226\140\165", option = "\226\140\165",
  shift = "\226\135\167", cmd = "\226\140\152", super = "\226\140\152",
}
local MOD_ORDER = { "ctrl", "alt", "opt", "option", "shift", "cmd", "super" }  -- macOS order: ⌃⌥⇧⌘
local function format_key(key)
  local parts = {}
  for part in key:gmatch("[^+]+") do parts[#parts + 1] = part:lower() end
  local base = table.remove(parts) or ""
  local held = {}
  for _, mod in ipairs(parts) do held[mod] = true end
  local out = ""
  for _, mod in ipairs(MOD_ORDER) do
    if held[mod] and not out:find(MOD_SYMBOLS[mod], 1, true) then out = out .. MOD_SYMBOLS[mod] end
  end
  if #base == 1 then return out .. base:upper() end
  return out .. base:sub(1, 1):upper() .. base:sub(2)
end
M.format_key = format_key

local MODIFIERS = { cmd = true, command = true, super = true, meta = true, win = true,
  ctrl = true, control = true, alt = true, opt = true, option = true, shift = true }

-- A key typed by a person, such as " Cmd+K ", in Rex's binding syntax:
-- "cmd+k". nil if it isn't one: modifiers and one key, joined by "+", or a
-- sequence of those joined by ">". Keys from init.lua aren't checked here;
-- Rex checks them.
local function normalize_key(key)
  if type(key) ~= "string" then return nil end
  key = key:lower():gsub("%s+", "")
  local function one(k)  -- one key with its modifiers
    if k == "" or k:find("++", 1, true) or k:sub(1, 1) == "+" or k:sub(-1) == "+" then return false end
    local parts = {}
    for part in k:gmatch("[^+]+") do parts[#parts + 1] = part end
    if MODIFIERS[parts[#parts]] then return false end
    for i = 1, #parts - 1 do
      if not MODIFIERS[parts[i]] then return false end
    end
    return true
  end
  if key == "" or key:sub(1, 1) == ">" or key:sub(-1) == ">" or key:find(">>", 1, true) then return nil end
  for k in key:gmatch("[^>]+") do
    if not one(k) then return nil end
  end
  return key
end
M.normalize_key = normalize_key

local function key_text(key) return key and format_key(key) or "None" end

-- Rex's config folder: $XDG_CONFIG_HOME/rex, or ~/.config/rex.
local function config_dir()
  local xdg = os.getenv("XDG_CONFIG_HOME")
  if xdg and xdg ~= "" then return xdg .. "/rex" end
  return (os.getenv("HOME") or "") .. "/.config/rex"
end

-- "/Users/me/src/app" -> "~/src/app" when home is "/Users/me".
local function short_path(path, home)
  home = home or os.getenv("HOME") or ""
  if home ~= "" and (path == home or path:sub(1, #home + 1) == home .. "/") then
    return "~" .. path:sub(#home + 1)
  end
  return path
end
M.short_path = short_path

-- "file://host/Users/me/my%20app" -> "/Users/me/my app". nil if the text
-- isn't a file URL.
local function file_url_path(url)
  if type(url) ~= "string" then return nil end
  local path = url:match("^file://[^/]*(/.*)$")
  if not path then return nil end
  return (path:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end
M.file_url_path = file_url_path

-- Split a git remote URL into its host and path, such as "github.com" and
-- "owner/repo". Handles "git@host:owner/repo.git", "ssh://git@host:22/owner/
-- repo", and "https://user:token@host/owner/repo.git". nil if it can't.
local function parse_remote(url)
  if type(url) ~= "string" then return nil end
  url = url:gsub("^%s+", ""):gsub("%s+$", "")
  local host, path
  local rest = url:match("^%a[%w+.-]*://(.+)$")
  if rest then
    rest = rest:gsub("^[^@/]*@", "")  -- user, or user:token
    host, path = rest:match("^([^/]+)/(.+)$")
    if host then host = host:gsub(":%d*$", "") end
  else
    rest = url:gsub("^[^@/:]*@", "")
    host, path = rest:match("^([^:/]+):(.+)$")
  end
  if not host or not path then return nil end
  path = path:gsub("^/+", ""):gsub("/+$", ""):gsub("%.git$", "")
  if path == "" then return nil end
  return host:lower(), path
end
M.parse_remote = parse_remote

local GITHUB_HOSTS = { ["github.com"] = true, ["www.github.com"] = true, ["ssh.github.com"] = true }

-- The https URL of a GitHub repository, from a git remote URL, plus its
-- "owner/repo". nil for a remote that isn't on GitHub.
local function github_url(remote)
  local host, path = parse_remote(remote)
  if not host or not GITHUB_HOSTS[host] then return nil end
  if not path:match("^[^/]+/[^/]+$") then return nil end
  return "https://github.com/" .. path, path
end
M.github_url = github_url

-- Call a terminal method, returning nil and an error instead of raising.
local function call(method, args)
  local ok, result, err = pcall(rex.block.call, TERMINAL, method, args)
  if not ok then return nil, result end
  return result, err
end

-- The folder of the pane the action was run from: where its foreground
-- program is, or else the folder the shell last reported. Also returns the
-- home folder, for shortening paths. nil and a message if there is none.
local function pane_dir(ctx)
  local args = {}
  if type(ctx) == "table" and ctx.block_id then args.block_id = ctx.block_id end
  local p, err = call("process", args)
  if type(p) == "table" then
    local fg = p.foreground
    if type(fg) == "table" and type(fg.cwd) == "string" and fg.cwd ~= "" then
      return fg.cwd, p.home
    end
  end
  local w = call("pwd", args)
  local path = type(w) == "table" and file_url_path(w.pwd)
  if path and path ~= "" then return path, type(p) == "table" and p.home or nil end
  if p == nil and err then return nil, "no terminal pane to open (" .. tostring(err) .. ")" end
  return nil, "can't tell which folder the focused pane is in"
end

-- Run a command and wait for it. Returns true, or false and a message.
local function run(argv, cwd)
  local result, err = rex.exec(argv, { cwd = cwd })
  if not result then return false, tostring(err) end
  if result.ok == false or (result.code and result.code ~= 0) then
    local msg = (result.stderr or ""):gsub("%s+$", "")
    return false, msg ~= "" and msg or ("exit code " .. tostring(result.code))
  end
  return true, result.stdout
end

-- The command that opens dir with this app.
local function command_for(spec, dir)
  if spec.app then return { "open", "-a", spec.app, dir } end
  local argv, placed = {}, false
  for _, a in ipairs(spec.cmd) do
    if a == "{dir}" then argv[#argv + 1] = dir; placed = true else argv[#argv + 1] = a end
  end
  if not placed then argv[#argv + 1] = dir end
  return argv
end
M.command_for = command_for

-- True if the app can be opened. Commands are assumed to work; apps are
-- looked up once, with `open -Ra`, and the answer is kept until reload.
local function is_installed(name)
  local spec = apps[name]
  if not spec then return false end
  if not spec.app then return true end
  if installed[name] == nil then installed[name] = run({ "open", "-Ra", spec.app }) == true end
  return installed[name]
end

-- The GitHub URL and "owner/repo" of the repository dir is in, or nil.
local function repo_on_github(dir)
  local ok, out = run({ "git", "remote", "get-url", "origin" }, dir)
  if not ok then return nil end
  return github_url(out)
end

local function open_app(name, dir)
  local spec = apps[name]
  if not spec then fail("no app named " .. tostring(name)) end
  local ok, err = run(command_for(spec, dir), dir)
  if not ok then fail("couldn't open " .. dir .. " in " .. spec.title .. ": " .. err) end
  return { opened = dir, app = name }
end

local function open_github(dir)
  local url = repo_on_github(dir)
  if not url then fail(short_path(dir) .. " isn't in a git repository with a GitHub origin") end
  local ok, err = run({ "open", url })
  if not ok then fail("couldn't open " .. url .. ": " .. err) end
  return { opened = url, app = GITHUB }
end

-- Open the pane's folder with name, an app name or "github".
local function open_with(name, ctx)
  local dir, err = pane_dir(ctx)
  if not dir then fail(err) end
  if name == GITHUB then return open_github(dir) end
  return open_app(name, dir)
end

-- The list for the picker, one line per item: the default app first, then
-- "Open on GitHub" if the folder is in a GitHub repository, then the other
-- installed apps, then Settings…. Rex only draws its own built-in icons, so
-- apps get a generic one.
local function picker_items(dir, home)
  local items = {}
  local function add_app(name)
    local spec = apps[name]
    items[#items + 1] = { id = name, title = spec.title, icon = spec.icon or "code" }
  end
  if opts.default ~= GITHUB and is_installed(opts.default) then add_app(opts.default) end
  if opts.github and repo_on_github(dir) then
    items[#items + 1] = { id = GITHUB, title = "Open on GitHub", icon = "globe" }
  end
  for _, name in ipairs(order) do
    if name ~= opts.default and not opts.hidden[name] and is_installed(name) then add_app(name) end
  end
  items[#items + 1] = { id = SETTINGS_ITEM, title = "Settings\226\128\166", icon = "gear" }
  return items
end
M.picker_items = function(dir, home) return picker_items(dir, home) end

-- Show the apps as the keys of a key mode, whose pop-up lists them. Used
-- when Rex is too old to show a list.
local function enter_mode()
  rex.client.queue("client.mode.enter", { name = MODE, once = true })
  return { mode = MODE }
end

-- Check one app spec from the apps option. Returns the spec or nil.
local function check_app(name, spec)
  if type(name) ~= "string" or not name:match("^[a-z][a-z0-9_]*$") then
    warn("app name " .. tostring(name) .. " must be lowercase letters, digits and _")
    return nil
  end
  if name == GITHUB then warn("\"github\" is built in; use github = false to hide it"); return nil end
  if type(spec) ~= "table" then
    warn("app " .. name .. " must be a table or false")
    return nil
  end
  local base = BUILTIN[name] or {}
  local checked = {}
  for k, v in pairs(base) do checked[k] = v end
  if spec.app ~= nil or spec.cmd ~= nil then checked.app, checked.cmd = nil, nil end
  for k, v in pairs(spec) do
    if k == "title" or k == "app" or k == "key" or k == "icon" then
      if type(v) ~= "string" or v == "" then
        warn("app " .. name .. ": " .. k .. " must be text"); return nil
      end
      checked[k] = v
    elseif k == "cmd" then
      if type(v) ~= "table" or #v == 0 then warn("app " .. name .. ": cmd must be a list"); return nil end
      for _, a in ipairs(v) do
        if type(a) ~= "string" then warn("app " .. name .. ": cmd must be a list of text"); return nil end
      end
      checked.cmd = v
    else
      warn("app " .. name .. ": unknown field " .. tostring(k))
    end
  end
  if checked.app and checked.cmd then warn("app " .. name .. ": give app or cmd, not both"); return nil end
  if not checked.app and not checked.cmd then warn("app " .. name .. " needs app or cmd"); return nil end
  checked.title = checked.title or (checked.app or name)
  return checked
end

-- Check the options given to setup(). A wrong type or unknown name is logged
-- and ignored.
local function check_options(given)
  local checked = {}
  if type(given) ~= "table" then
    if given ~= nil then warn("setup() takes a table of options; ignoring " .. type(given)) end
    given = {}
  end
  for name, value in pairs(given) do
    local spec = OPTIONS[name]
    if not spec then
      warn("unknown option " .. tostring(name))
    elseif not spec.types[type(value)] or (spec.types.boolean and spec.types.string and value == true) then
      warn("option " .. name .. " can't be " .. tostring(value) .. "; using the default")
    else
      checked[name] = value
    end
  end
  for name, spec in pairs(OPTIONS) do
    if checked[name] == nil then checked[name] = spec.default end
  end
  checked.settings_file = checked.settings_file or (config_dir() .. "/.open-settings.json")
  return checked
end

-- Build apps and order from the built-in apps and the apps option.
local function build_apps(given)
  apps, order, installed = {}, {}, {}
  for _, name in ipairs(BUILTIN_ORDER) do
    if given[name] ~= false then
      apps[name] = given[name] ~= nil and check_app(name, given[name]) or BUILTIN[name]
      if apps[name] then order[#order + 1] = name end
    end
  end
  local extra = {}
  for name, spec in pairs(given) do
    if not BUILTIN[name] and spec ~= false then extra[#extra + 1] = name end
  end
  table.sort(extra, function(a, b) return tostring(a) < tostring(b) end)
  for _, name in ipairs(extra) do
    local spec = check_app(name, given[name])
    if spec then apps[name] = spec; order[#order + 1] = name end
  end
end

-- The settings saved by Open: Settings…, checked. Anything that can't be
-- read is left out, so init.lua's option is used instead.
local function load_settings(file)
  local f = io.open(file, "r")
  if not f then return {} end
  local text = f:read("*a"); f:close()
  local ok, s = pcall(rex.json.decode, text)
  if not ok or type(s) ~= "table" then
    warn("ignoring unreadable settings file " .. file)
    return {}
  end
  local out = {}
  if type(s.default) == "string" then out.default = s.default end
  for _, name in ipairs{ "pick_key", "default_key" } do
    if s[name] == false then out[name] = false
    elseif normalize_key(s[name]) then out[name] = normalize_key(s[name]) end
  end
  if type(s.github) == "boolean" then out.github = s.github end
  if type(s.hidden) == "table" then
    out.hidden = {}
    for _, name in ipairs(s.hidden) do
      if type(name) == "string" then out.hidden[#out.hidden + 1] = name end
    end
  end
  return out
end

-- Save the settings, or remove the file when there are none. Returns true,
-- or false and a message.
local function save_settings()
  if next(saved) == nil then
    os.remove(code_opts.settings_file)
    return true
  end
  local f, err = io.open(code_opts.settings_file, "w")
  if not f then return false, tostring(err) end
  f:write(rex.json.encode(saved)); f:close()
  return true
end

-- The options in use: init.lua's options, with the saved settings on top,
-- fixed up where they don't fit together.
local function resolve()
  local o = {}
  for k, v in pairs(code_opts) do o[k] = v end
  for k, v in pairs(saved) do o[k] = v end
  o.hidden = {}
  for _, name in ipairs(saved.hidden or {}) do o.hidden[name] = true end
  if o.default ~= GITHUB and not apps[o.default] then
    warn("default " .. tostring(o.default) .. " isn't an app; using Finder")
    o.default = apps.finder and "finder" or order[1]
  end
  if o.default == GITHUB and not o.github then
    warn("default is github, but Open on GitHub is off; using Finder")
    o.default = apps.finder and "finder" or order[1]
  end
  if o.pick_key and o.pick_key == o.default_key then
    warn(o.pick_key .. " is both pick_key and default_key; using it for the list")
    o.default_key = false
  end
  return o
end

-- The title of the default app, such as "Cursor".
local function default_title()
  if opts.default == GITHUB then return "GitHub" end
  return opts.default and apps[opts.default] and apps[opts.default].title or "Finder"
end

-- Keys offered in the settings, besides typing one.
local KEY_CHOICES = { "cmd+o", "cmd+shift+o", "cmd+alt+o", "ctrl+o", "cmd+e", "cmd+shift+e" }
local KEY_TITLES = { pick_key = "Key for the list", default_key = "Key for the default app" }
local KEY_SHORT = { pick_key = "List key", default_key = "Default key" }

local dirty = false  -- true once a setting changed in this Open: Settings…

-- Save the settings and use them at once.
local function apply()
  dirty = true
  local ok, err = save_settings()
  if not ok then fail("couldn't save " .. code_opts.settings_file .. ": " .. err) end
  opts = resolve()
end

local function change(name, value)
  saved[name] = value
  apply()
end

-- rex.ui.pick, failing with a clear message on a Rex server too old for it.
local function ask(t)
  local id, why = rex.ui.pick(t)
  if id == nil and why == "unsupported" then fail(NEED_UI) end
  return id, why
end

-- Ask for the key of name ("pick_key" or "default_key"). Returns a note to
-- show, or nil.
local function choose_key(name, other)
  local items = {}
  for _, k in ipairs(KEY_CHOICES) do
    local sub = k
    if k == opts[name] then sub = "Current"
    elseif k == opts[other] then sub = "Now the " .. KEY_TITLES[other]:lower() end
    items[#items + 1] = { id = k, title = format_key(k), subtitle = sub, icon = "tag" }
  end
  items[#items + 1] = { id = "__none", title = "None", subtitle = "Use the command palette instead" }
  local id = ask{
    title = KEY_SHORT[name],
    placeholder = "Now " .. key_text(opts[name]) .. ". Choose a key, or type one such as cmd+k",
    items = items, allow_other = true,
  }
  if id == nil then return nil end
  local key
  if id == "__none" then
    key = false
  elseif type(id) == "table" then
    key = normalize_key(id.text)
    if not key then return "\"" .. tostring(id.text) .. "\" isn't a key. Write it like cmd+shift+o." end
  else
    key = id
  end
  local note
  if key and key == opts[other] then
    saved[other] = false
    note = KEY_TITLES[other] .. " is now None"
  end
  change(name, key)
  return note
end

local function choose_default()
  local items = {}
  local function add(id, title, icon)
    items[#items + 1] = { id = id, title = title, icon = icon,
      subtitle = id == opts.default and "Current" or nil }
  end
  for _, name in ipairs(order) do add(name, apps[name].title, apps[name].icon or "code") end
  if opts.github then add(GITHUB, "GitHub", "globe") end
  local id = ask{ title = "Default app", items = items,
    placeholder = "The app " .. key_text(opts.default_key) .. " opens. Now " .. default_title() }
  if type(id) == "string" then change("default", id) end
end

local function choose_apps()
  local items = {}
  for _, name in ipairs(order) do
    items[#items + 1] = { id = name, title = apps[name].title, icon = apps[name].icon or "code",
      selected = not opts.hidden[name] }
  end
  local chosen = ask{ title = "Apps", items = items, multiple = true,
    placeholder = "The list shows the ones you choose, if they are installed" }
  if type(chosen) ~= "table" then return end
  local keep, hidden = {}, {}
  for _, id in ipairs(chosen) do keep[id] = true end
  for _, name in ipairs(order) do
    if not keep[name] then hidden[#hidden + 1] = name end
  end
  change("hidden", hidden)
end

-- Show the settings until the person presses Esc, then reload the config so
-- that new keys take effect.
local function settings_ui()
  if not (rex.ui and rex.ui.pick) then fail(NEED_UI) end
  dirty = false
  local note
  for _ = 1, 100 do  -- a bound, in case a client answers without asking anyone
    local shown = 0
    for _, name in ipairs(order) do
      if not opts.hidden[name] then shown = shown + 1 end
    end
    local items = {
      { id = "pick_key", title = KEY_TITLES.pick_key, subtitle = key_text(opts.pick_key), icon = "tag" },
      { id = "default_key", title = KEY_TITLES.default_key, subtitle = key_text(opts.default_key),
        icon = "tag" },
      { id = "default", title = "Default app", subtitle = default_title(), icon = "star" },
      { id = "apps", title = "Apps in the list", icon = "package",
        subtitle = shown .. " of " .. #order .. "; only installed apps are shown" },
      { id = "github", title = "Open on GitHub", subtitle = opts.github and "On" or "Off", icon = "globe" },
      { id = "reset", title = "Reset", subtitle = "Go back to the options in init.lua", icon = "clock" },
    }
    local id = ask{
      title = "Settings",
      placeholder = note or "Choose a setting to change. Press Esc when done.",
      items = items,
    }
    if id == nil then break end
    note = nil
    if id == "pick_key" then note = choose_key("pick_key", "default_key")
    elseif id == "default_key" then note = choose_key("default_key", "pick_key")
    elseif id == "default" then choose_default()
    elseif id == "apps" then choose_apps()
    elseif id == "github" then change("github", not opts.github)
    elseif id == "reset" then
      saved = {}
      apply()
      note = "Back to the options in init.lua"
    end
  end
  if dirty then rex.client.queue("client.config.reload") end
  return { changed = dirty }
end

-- Ask which app to open the pane's folder with, then open it.
local function pick(ctx)
  local dir, home = pane_dir(ctx)
  if not dir then fail(home) end
  if not (rex.ui and rex.ui.pick) then return enter_mode() end
  local items = picker_items(dir, home)
  local id, why = rex.ui.pick{
    title = "Open",  -- Rex requires a title; it shows as a tag in the field
    placeholder = short_path(dir, home),
    items = items,
  }
  if id == nil then
    if why == "unsupported" then return enter_mode() end
    return { cancelled = true, reason = why }
  end
  if id == SETTINGS_ITEM then return settings_ui() end
  if id == GITHUB then return open_github(dir) end
  return open_app(id, dir)
end

-- Set up opening: add the actions, the key mode and the keys. Returns the
-- module.
function M.setup(given)
  code_opts = check_options(given)
  build_apps(code_opts.apps)
  saved = load_settings(code_opts.settings_file)
  opts = resolve()

  rex.action{
    name = "open_dir",
    title = "Open: Folder in " .. default_title(),
    description = "Open the focused pane's folder in the default app, or in args.app.",
    category = "Open",
    keywords = "finder reveal editor folder directory cwd",
    args = { app = "string?" },
    run = function(ctx, args)
      local name = args.app or opts.default
      if not name then fail("no app to open with") end
      return open_with(name, ctx)
    end,
  }
  rex.action{
    name = "open_dir_pick",
    title = "Open: Folder With\226\128\166",
    description = "Choose an app, then open the focused pane's folder in it.",
    category = "Open",
    keywords = "finder reveal editor folder directory cwd choose",
    run = function(ctx, args) return pick(ctx) end,
  }
  rex.action{
    name = "open_settings",
    title = "Open: Settings\226\128\166",
    description = "Change the keys, the default app, and the apps in the list.",
    category = "Open",
    keywords = "preferences options shortcut keybinding key default app",
    run = function(ctx, args) return settings_ui() end,
  }
  if opts.github then
    rex.action{
      name = "open_github",
      title = "Open: Repository on GitHub",
      description = "Open the origin of the focused pane's git repository in the web browser.",
      category = "Open",
      keywords = "git github origin remote browser web repo",
      run = function(ctx, args) return open_with(GITHUB, ctx) end,
    }
  end

  -- One action per app, for the command palette and the key mode.
  local mode_keys = {}
  for _, name in ipairs(order) do
    local spec = apps[name]
    rex.action{
      name = "open_in_" .. name,
      title = "Open: Folder in " .. spec.title,
      category = "Open",
      keywords = "folder directory cwd " .. name,
      run = function(ctx, args) return open_with(name, ctx) end,
    }
    if spec.key then
      if mode_keys[spec.key] then
        warn("key " .. spec.key .. " is used by " .. mode_keys[spec.key] .. " and " .. name)
      else
        mode_keys[spec.key] = name
      end
    end
  end

  -- The key mode the list falls back to on a Rex too old for rex.ui.pick.
  rex.mode(MODE, { exclusive = true })
  for _, name in ipairs(order) do
    local key = apps[name].key
    if key and mode_keys[key] == name and not opts.hidden[name] then
      rex.bind(MODE .. "/" .. key, "open_in_" .. name)
    end
  end
  if opts.github and not mode_keys[GITHUB_KEY] then
    rex.bind(MODE .. "/" .. GITHUB_KEY, "open_github")
  end

  if opts.pick_key then rex.bind(opts.pick_key, "open_dir_pick") end
  if opts.default_key then rex.bind(opts.default_key, "open_dir") end
  return M
end

return M
