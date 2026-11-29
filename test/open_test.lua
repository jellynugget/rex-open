-- Tests for open.lua against the fake rex in fake_rex.lua.
--
--   luajit test/open_test.lua
--
-- Exits 1 if any check fails.

local dir = (debug.getinfo(1, "S").source or ""):gsub("^@", ""):match("^(.*)/[^/]*$") or "."
local root = dir:match("^(.*)/test$") or (dir .. "/..")
local Fake = dofile(dir .. "/fake_rex.lua")

local failed, passed = 0, 0

local function section(name) print("\n" .. name) end

local function check(name, condition, detail)
  if condition then
    passed = passed + 1
    print("  ok   " .. name)
  else
    failed = failed + 1
    print("  FAIL " .. name .. (detail ~= nil and ("\n       " .. tostring(detail)) or ""))
  end
end

local function show(list)
  local parts = {}
  for _, v in ipairs(list or {}) do parts[#parts + 1] = tostring(v) end
  return "{" .. table.concat(parts, " | ") .. "}"
end

local function ids(items)
  local out = {}
  for _, it in ipairs(items or {}) do out[#out + 1] = it.id end
  return table.concat(out, ",")
end

local tmp = (os.getenv("TMPDIR") or "/tmp"):gsub("/+$", "")
local settings_file = tmp .. "/rex-open-test-" .. os.time() .. "-" .. math.random(1, 1e9) .. ".json"

local function read_file(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local text = f:read("*a"); f:close()
  return text
end

local function write_file(path, text)
  local f = assert(io.open(path, "w")); f:write(text); f:close()
end

-- A fresh fake rex and a fresh copy of the module, set up with opts. The
-- settings file starts empty unless keep_settings is true.
local function load(opts, keep_settings)
  if not keep_settings then os.remove(settings_file) end
  local fake = Fake.install()
  local M = dofile(root .. "/open.lua")
  opts = opts or {}
  if opts.settings_file == nil then opts.settings_file = settings_file end
  M.setup(opts)
  return fake, M
end

local APP = "/Users/me/src/my app"

section("cmd+shift+o opens the pane's folder in the default app")
do
  local fake = load()
  local pane = fake:add_pane{ cwd = APP }
  local r = fake:press("cmd+shift+o", pane)
  check("Finder is the default", show(fake:opened()) == show{ "open " .. APP }, show(fake:opened()))
  check("the result names the folder", type(r) == "table" and r.opened == APP)
  check("the command runs in the folder", fake.commands[1][2].cwd == APP)
  check("no warnings", #fake:warnings() == 0, show(fake:warnings()))
end

do
  local fake = load{ default = "cursor" }
  local pane = fake:add_pane{ cwd = APP }
  fake:press("cmd+shift+o", pane)
  check("default = \"cursor\" opens Cursor",
    show(fake:opened()) == show{ "open -a Cursor " .. APP }, show(fake:opened()))
end

do
  local fake = load{ default = "vscode" }
  local pane = fake:add_pane{ cwd = APP }
  fake:press("cmd+shift+o", pane)
  check("default = \"vscode\" opens Visual Studio Code",
    show(fake:opened()) == show{ "open -a Visual Studio Code " .. APP }, show(fake:opened()))
end

do
  local fake = load()
  local a = fake:add_pane{ cwd = "/a" }
  local b = fake:add_pane{ cwd = "/b" }
  fake:press("cmd+shift+o", a)
  check("the pane the key was pressed in is used, not the last one",
    show(fake:opened()) == show{ "open /a" }, show(fake:opened()))
  local _ = b
end

do
  local fake = load()
  local pane = fake:add_pane{ pwd = "file://my-mac.local/Users/me/my%20dir" }
  fake:press("cmd+shift+o", pane)
  check("with no foreground folder, the shell's reported folder is used",
    show(fake:opened()) == show{ "open /Users/me/my dir" }, show(fake:opened()))
end

do
  local fake = load()
  local pane = fake:add_pane{ creator_name = "com.example.web" }
  local ok, err = fake:press("cmd+shift+o", pane)
  check("a pane that isn't a terminal fails with a message",
    ok == false and tostring(err):find("no terminal pane", 1, true), err)
  check("nothing is opened", #fake:opened() == 0)
end

do
  local fake = load()
  local pane = fake:add_pane{}
  local ok, err = fake:press("cmd+shift+o", pane)
  check("a pane with no known folder fails with a message",
    ok == false and tostring(err):find("which folder", 1, true), err)
end

do
  local fake = load{ default = "zed" }
  local pane = fake:add_pane{ cwd = APP }
  fake.failing["open " .. APP] = "Unable to find application named 'Zed'"
  local ok, err = fake:press("cmd+shift+o", pane)
  check("a failed open reports the app's error",
    ok == false and tostring(err):find("Zed", 1, true) and tostring(err):find("Unable", 1, true), err)
end

do
  local fake = load()
  local pane = fake:add_pane{ cwd = APP }
  fake:run_action("open_dir", { app = "cursor" }, { block_id = pane })
  check("open_dir takes app as an argument",
    show(fake:opened()) == show{ "open -a Cursor " .. APP }, show(fake:opened()))
end

section("cmd+o shows a list of apps")
do
  local fake = load{ default = "vscode" }
  fake.apps = { ["Visual Studio Code"] = true, Cursor = true, Xcode = true }
  local pane = fake:add_pane{ cwd = "/Users/me/src/app" }
  fake.answers = { "cursor" }
  fake:press("cmd+o", pane)
  local p = fake.picks[1]
  check("the list is shown", p ~= nil)
  check("installed apps only, default first", p and ids(p.items) == "vscode,finder,cursor,xcode,__settings",
    p and ids(p.items))
  check("the title is a short tag", p and p.title == "Open", p and p.title)
  check("the placeholder shows the folder from ~", p and p.placeholder == "~/src/app", p and p.placeholder)
  local subs = 0
  for _, it in ipairs(p and p.items or {}) do if it.subtitle then subs = subs + 1 end end
  check("items have one line, no subtitle", p and subs == 0, subs)
  check("the chosen app opens the folder",
    show(fake:opened()) == show{ "open -a Cursor /Users/me/src/app" }, show(fake:opened()))

  fake.commands = {}
  fake:press("cmd+o", pane)
  local checks = 0
  for _, c in ipairs(fake.commands) do if c[1][2] == "-Ra" then checks = checks + 1 end end
  check("installed apps are looked up only once", checks == 0, checks)
end

do
  local fake = load()
  local pane = fake:add_pane{ cwd = APP }
    fake.pick_why = "cancelled"
  local r = fake:press("cmd+o", pane)
  check("cancelling opens nothing", #fake:opened() == 0, show(fake:opened()))
  check("and says so", type(r) == "table" and r.cancelled == true)
end

section("GitHub")
do
  local fake = load()
  local pane = fake:add_pane{ cwd = APP }
  fake.remotes[APP] = "git@github.com:me/my-app.git"
  fake.answers = { "github" }
  fake:press("cmd+o", pane)
  local p = fake.picks[1]
  check("a GitHub repository adds Open on GitHub after the default",
    p and ids(p.items) == "finder,github,__settings", p and ids(p.items))
  check("it has a globe icon and no subtitle", p and p.items[2].icon == "globe" and p.items[2].subtitle == nil)
  check("choosing it opens the repository in the browser",
    show(fake:opened()) == show{ "open https://github.com/me/my-app" }, show(fake:opened()))
end

do
  local fake = load()
  local pane = fake:add_pane{ cwd = APP }
  fake.remotes[APP] = "https://gitlab.com/me/my-app.git"
  fake:press("cmd+o", pane)
  check("a repository elsewhere doesn't get Open on GitHub", ids(fake.picks[1].items) == "finder,__settings")
end

do
  local fake = load()
  local pane = fake:add_pane{ cwd = APP }
  fake:press("cmd+o", pane)
  check("a folder outside git doesn't get Open on GitHub", ids(fake.picks[1].items) == "finder,__settings")
end

do
  local fake = load{ github = false }
  local pane = fake:add_pane{ cwd = APP }
  fake.remotes[APP] = "git@github.com:me/my-app.git"
  fake:press("cmd+o", pane)
  check("github = false hides it", ids(fake.picks[1].items) == "finder,__settings")
  check("and adds no action", fake.actions.open_github == nil)
end

do
  local fake = load{ default = "github" }
  local pane = fake:add_pane{ cwd = APP }
  fake.remotes[APP] = "https://github.com/me/my-app"
  fake:press("cmd+shift+o", pane)
  check("default = \"github\" makes cmd+shift+o open the repository",
    show(fake:opened()) == show{ "open https://github.com/me/my-app" }, show(fake:opened()))
  fake.remotes[APP] = nil
  local ok, err = fake:press("cmd+shift+o", pane)
  check("outside a GitHub repository it fails with a message",
    ok == false and tostring(err):find("GitHub origin", 1, true), err)
end

do
  local _, M = load()
  local cases = {
    { "git@github.com:me/app.git", "https://github.com/me/app" },
    { "git@github.com:me/app", "https://github.com/me/app" },
    { "https://github.com/me/app.git", "https://github.com/me/app" },
    { "https://github.com/me/app/", "https://github.com/me/app" },
    { "https://me:ghp_secret@github.com/me/app.git", "https://github.com/me/app" },
    { "ssh://git@github.com/me/app.git", "https://github.com/me/app" },
    { "ssh://git@ssh.github.com:443/me/app.git", "https://github.com/me/app" },
    { "git://github.com/me/app.git", "https://github.com/me/app" },
    { "  git@GitHub.com:me/app.git\n", "https://github.com/me/app" },
    { "git@gitlab.com:me/app.git", nil },
    { "https://github.com/me", nil },
    { "/srv/git/app.git", nil },
    { "", nil },
  }
  for _, c in ipairs(cases) do
    local got = M.github_url(c[1])
    check("github_url(" .. c[1]:gsub("\n", "\\n") .. ")", got == c[2], tostring(got))
  end
end

section("Older Rex without a list")
do
  local fake = load()
  fake.ui = false
  local pane = fake:add_pane{ cwd = APP }
  fake:press("cmd+o", pane)
  check("with no rex.ui, the key mode is entered once",
    fake.queued[1] and fake.queued[1][1] == "client.mode.enter"
      and fake.queued[1][2].name == "open" and fake.queued[1][2].once == true)
end

do
  local fake = load()
  local pane = fake:add_pane{ cwd = APP }
  fake.pick_why = "unsupported"
  fake:press("cmd+o", pane)
  check("a server too old for the list falls back to the key mode",
    fake.queued[1] and fake.queued[1][1] == "client.mode.enter")
end

do
  local fake = load()
  check("the mode is exclusive", fake.modes.open and fake.modes.open.exclusive == true)
  check("f picks Finder", fake.bindings["open/f"] == "open_in_finder")
  check("v picks VS Code", fake.bindings["open/v"] == "open_in_vscode")
  check("c picks Cursor", fake.bindings["open/c"] == "open_in_cursor")
  check("g opens GitHub", fake.bindings["open/g"] == "open_github")
  local pane = fake:add_pane{ cwd = APP }
  fake:press("open/c", pane)
  check("a mode key opens the folder",
    show(fake:opened()) == show{ "open -a Cursor " .. APP }, show(fake:opened()))
end

section("Options")
do
  local fake = load{ default_key = "cmd+alt+o", pick_key = "ctrl+o" }
  check("default_key moves cmd+shift+o",
    fake.bindings["cmd+alt+o"] == "open_dir" and fake.bindings["cmd+shift+o"] == nil)
  check("pick_key moves cmd+o", fake.bindings["ctrl+o"] == "open_dir_pick" and fake.bindings["cmd+o"] == nil)
end

do
  local fake = load{ default_key = false, pick_key = false }
  check("false binds no key", fake.bindings["cmd+o"] == nil and fake.bindings["cmd+shift+o"] == nil)
  check("the actions are still there", fake.actions.open_dir ~= nil and fake.actions.open_dir_pick ~= nil)
end

do
  local fake = load{ apps = {
    nova = { title = "Nova", app = "Nova", key = "n" },
    term = { title = "New Terminal", cmd = { "open", "-a", "Terminal", "{dir}" }, key = "t" },
    xcode = false,
    vscode = { app = "Visual Studio Code - Insiders" },
  } }
  fake.apps = { Nova = true, ["Visual Studio Code - Insiders"] = true, Xcode = true }
  local pane = fake:add_pane{ cwd = APP }
  fake:press("cmd+o", pane)
  check("added apps come after the built-in ones, by name",
    ids(fake.picks[1].items) == "finder,vscode,nova,term,__settings", ids(fake.picks[1].items))
  check("a turned-off app has no action", fake.actions.open_in_xcode == nil)
  check("an added app gets an action and a mode key", fake.actions.open_in_nova ~= nil
    and fake.bindings["open/n"] == "open_in_nova")
  fake:run_action("open_in_term", nil, { block_id = pane })
  check("{dir} is replaced in cmd",
    show(fake:opened()) == show{ "open -a Terminal " .. APP }, show(fake:opened()))
  fake.commands = {}
  fake:run_action("open_in_vscode", nil, { block_id = pane })
  check("a built-in app can be changed and keeps its title",
    show(fake:opened()) == show{ "open -a Visual Studio Code - Insiders " .. APP }
      and fake.actions.open_in_vscode.title == "Open: Folder in VS Code", show(fake:opened()))
  check("no warnings", #fake:warnings() == 0, show(fake:warnings()))
end

do
  local fake = load{ default = "nope", colour = "red", default_key = true, pick_key = "cmd+foo+o", apps = {
    ["Bad Name"] = { app = "X" }, empty = {}, both = { app = "X", cmd = { "x" } },
    dup = { app = "Dup", key = "f" }, github = { app = "X" },
  } }
  local w = show(fake:warnings())
  check("an unknown default is reported and Finder is used",
    w:find("default nope", 1, true) and fake.actions.open_dir.title == "Open: Folder in Finder", w)
  check("an unknown option is reported", w:find("unknown option colour", 1, true), w)
  check("default_key = true is reported and the default kept",
    w:find("option default_key", 1, true) and fake.bindings["cmd+shift+o"] == "open_dir", w)
  check("keys from init.lua go to Rex as given, for Rex to check",
    fake.bindings["cmd+foo+o"] == "open_dir_pick", w)
  check("a bad app name is reported", w:find("Bad Name", 1, true), w)
  check("an app with neither app nor cmd is reported", w:find("empty needs app or cmd", 1, true), w)
  check("an app with both is reported", w:find("both: give app or cmd", 1, true), w)
  check("a reused mode key is reported, and the first app keeps it",
    w:find("key f is used by finder and dup", 1, true) and fake.bindings["open/f"] == "open_in_finder", w)
  check("github can't be redefined", w:find("\"github\" is built in", 1, true), w)
end

section("Settings")
do
  local fake = load()
  check("Open: Settings… is in the command palette", fake.actions.open_settings ~= nil)
  local pane = fake:add_pane{ cwd = APP }
  fake.answers = { "__settings" }  -- the last item of the list, then Esc
  local r = fake:press("cmd+o", pane)
  check("Settings… in the list opens the settings", fake.picks[2] and fake.picks[2].title == "Settings",
    fake.picks[2] and fake.picks[2].title)
  check("Esc with no change doesn't reload", #fake.queued == 0 and r.changed == false)
end

do
  local fake = load()
  local pane = fake:add_pane{ cwd = APP }
  -- Swap the keys: the list on cmd+shift+o, the default app on cmd+o.
  fake.answers = { "pick_key", "cmd+shift+o", "default_key", "cmd+o" }
  local r = fake:run_action("open_settings", nil, { block_id = pane })
  check("a change reloads the config once",
    #fake.queued == 1 and fake.queued[1][1] == "client.config.reload" and r.changed, show(fake.queued[1]))
  local p = fake.picks
  check("taking the other key's key says so", p[3] and p[3].placeholder:find("None", 1, true), p[3] and p[3].placeholder)
  check("the settings are saved", read_file(settings_file) ~= nil)

  local fake2 = load(nil, true)
  check("after reload, the list is on cmd+shift+o", fake2.bindings["cmd+shift+o"] == "open_dir_pick")
  check("and the default app on cmd+o", fake2.bindings["cmd+o"] == "open_dir")
  check("no warnings", #fake2:warnings() == 0, show(fake2:warnings()))
end

do
  local fake = load()
  fake.answers = { "pick_key", { text = " Cmd+K " }, "default_key", "__none" }
  fake:run_action("open_settings")
  local fake2 = load(nil, true)
  check("a typed key is used", fake2.bindings["cmd+k"] == "open_dir_pick" and fake2.bindings["cmd+o"] == nil)
  check("None leaves the default app without a key", fake2.bindings["cmd+shift+o"] == nil
    and fake2.actions.open_dir ~= nil)
end

do
  local fake = load()
  fake.answers = { "pick_key", { text = "cmd+banana+o" } }
  fake:run_action("open_settings")
  check("a typed key that isn't one is refused, with a note",
    fake.picks[3] and fake.picks[3].placeholder:find("isn't a key", 1, true),
    fake.picks[3] and fake.picks[3].placeholder)
  check("and nothing changes", read_file(settings_file) == nil and #fake.queued == 0)
end

do
  local fake = load()
  fake.apps = { Cursor = true, ["Visual Studio Code"] = true }
  local pane = fake:add_pane{ cwd = APP }
  fake.answers = { "default", "cursor", "apps", { "finder", "vscode" }, "github" }
  fake:run_action("open_settings", nil, { block_id = pane })

  local fake2 = load(nil, true)
  fake2.apps = { Cursor = true, ["Visual Studio Code"] = true }
  local pane2 = fake2:add_pane{ cwd = APP }
  fake2.remotes[APP] = "git@github.com:me/my-app.git"
  check("the default app is saved", fake2.actions.open_dir.title == "Open: Folder in Cursor")
  fake2:press("cmd+o", pane2)
  check("unchosen apps leave the list, but the default stays, and GitHub is off",
    ids(fake2.picks[1].items) == "cursor,finder,vscode,__settings", ids(fake2.picks[1].items))
  check("an unchosen app leaves the key mode", fake2.bindings["open/x"] == nil
    and fake2.bindings["open/v"] == "open_in_vscode")
  check("GitHub off removes its action", fake2.actions.open_github == nil)
end

do
  local fake = load{ default = "vscode" }
  fake.answers = { "default", "cursor", "reset" }
  fake:run_action("open_settings")
  check("Reset removes the settings file", read_file(settings_file) == nil)
  local fake2 = load({ default = "vscode" }, true)
  check("and init.lua's options apply again", fake2.actions.open_dir.title == "Open: Folder in VS Code")
end

do
  write_file(settings_file, '{"default": "nope", "pick_key": "cmd+what+x", "github": "yes", "hidden": [1, "zed"]}')
  local fake = load(nil, true)
  local w = show(fake:warnings())
  check("a saved default that isn't an app falls back to Finder",
    w:find("default nope", 1, true) and fake.actions.open_dir.title == "Open: Folder in Finder", w)
  check("bad saved values are ignored", fake.bindings["cmd+o"] == "open_dir_pick"
    and fake.actions.open_github ~= nil and fake.bindings["open/z"] == nil)
  write_file(settings_file, "not json")
  fake = load(nil, true)
  check("an unreadable settings file is reported and ignored",
    show(fake:warnings()):find("unreadable settings", 1, true) and fake.bindings["cmd+o"] == "open_dir_pick")
end

do
  local fake = load()
  fake.ui = false
  local ok, err = fake:run_action("open_settings")
  check("on an older Rex, settings say to restart the server",
    ok == false and tostring(err):find("Restart Server", 1, true), err)
  fake.ui = true
  fake.pick_why = "unsupported"
  ok, err = fake:run_action("open_settings")
  check("also when the server can't show the list", ok == false and tostring(err):find("Restart Server", 1, true), err)
end

section("Helpers")
do
  local _, M = load()
  check("normalize_key lowercases and trims", M.normalize_key(" Cmd+Shift+K ") == "cmd+shift+k")
  check("normalize_key takes Rex's other modifier names", M.normalize_key("control+option+k") == "control+option+k")
  check("normalize_key takes a sequence", M.normalize_key("ctrl+b>o") == "ctrl+b>o")
  check("normalize_key checks each key of a sequence", M.normalize_key("ctrl+b>ctrl+o") == "ctrl+b>ctrl+o"
    and M.normalize_key("ctrl+b>hyper+o") == nil and M.normalize_key("ctrl+b>") == nil)
  check("normalize_key refuses a made-up modifier", M.normalize_key("cmd+hyper+k") == nil)
  check("normalize_key refuses modifiers alone", M.normalize_key("cmd+shift") == nil)
  check("normalize_key refuses an empty key", M.normalize_key("cmd+") == nil and M.normalize_key("") == nil)
  check("format_key", M.format_key("cmd+shift+o") == "\226\135\167\226\140\152O")
  check("short_path under home", M.short_path("/Users/me/a", "/Users/me") == "~/a")
  check("short_path at home", M.short_path("/Users/me", "/Users/me") == "~")
  check("short_path doesn't match a longer name", M.short_path("/Users/meg", "/Users/me") == "/Users/meg")
  check("file_url_path", M.file_url_path("file:///tmp/a%2Bb") == "/tmp/a+b")
  check("file_url_path rejects other URLs", M.file_url_path("https://x/y") == nil)
end

os.remove(settings_file)
print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
