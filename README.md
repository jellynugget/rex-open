# rex-open

[![test](https://github.com/jellynugget/rex-open/actions/workflows/test.yml/badge.svg)](https://github.com/jellynugget/rex-open/actions/workflows/test.yml)

Open the folder of the focused pane in the [Rex](https://www.superlogical.com/rex)
terminal in Finder, VS Code, Cursor, or another app. If the folder is in a
GitHub repository, you can also open the repository in your web browser. It
is a Rex config module in Lua.

![The cmd+o list in Rex, with VS Code, Open on GitHub, Finder and Settings](docs/picker.png)

## Use

- Press `cmd+o` to choose an app from a list. The list shows your default app
  first. It shows **Open on GitHub** next if the origin of the folder's git
  repository is on GitHub. Then it shows the other apps that are installed,
  and **Settings…** at the end.
- Press `cmd+shift+o` to open the folder in your default app without the
  list. The default app is Finder.
- The command palette has **Open: Folder in …** for each app,
  **Open: Folder With…**, **Open: Repository on GitHub** and
  **Open: Settings…**.

The folder is where the pane's foreground program is. If Rex can't tell, it
uses the folder that the shell last reported.

The built-in apps are Finder, VS Code, Cursor, Windsurf, Zed, Sublime Text,
Xcode, IntelliJ IDEA, WebStorm and PhpStorm.

## Settings

Choose **Settings…** at the end of the list, or **Open: Settings…** in the
command palette. You can change:

- The key for the list, and the key for the default app. Choose a key, type
  one such as `cmd+k`, or choose **None**. If you give one action the other's
  key, the other action gets no key.
- The default app, or GitHub.
- The apps in the list.
- **Open on GitHub**, on or off.

Press `escape` when you are done. Rex then reloads its config, so new keys
take effect. **Reset** goes back to the options in `init.lua`.

Settings are saved in `~/.config/rex/.open-settings.json`. They take the
place of the same options in `init.lua`.

## Install

Requires Rex for macOS.

```sh
git clone https://github.com/jellynugget/rex-open ~/github/rex-open
cd ~/github/rex-open
./install.sh              # ./install.sh --uninstall to remove
```

`install.sh` links `open.lua` into `~/.config/rex`, adds
`require("open").setup()` to `init.lua`, and reloads Rex. To update, run
`git pull`, then `rex config reload`.

## Options

You can also set options in `init.lua`. Settings that you change in Rex take
their place.

```lua
require("open").setup{
  pick_key = "cmd+o",           -- the list; false for no key
  default_key = "cmd+shift+o",  -- the default app; false for no key
  default = "cursor",           -- an app name, or "github"
  github = true,                -- false hides Open on GitHub
  apps = {
    xcode = false,                                   -- remove a built-in app
    vscode = { app = "Visual Studio Code - Insiders" }, -- change one
    nova = { title = "Nova", app = "Nova", key = "n" }, -- add one
    term = { title = "Terminal", cmd = { "open", "-a", "Terminal", "{dir}" } },
  },
}
```

An app has a `title` and one of these:

- `app`: the macOS app name. Rex runs `open -a APP FOLDER`.
- `cmd`: a command, as a list. Rex adds the folder at the end, or puts it in
  place of `"{dir}"`. Rex doesn't use a shell, so give the full path of a
  program that isn't on Rex's `PATH`.

`key` is the letter that chooses the app in the key-mode pop-up (see Limits).
You can add apps only in `init.lua`.

To bind more keys, use the actions:

```lua
rex.bind("cmd+alt+o", "open_dir", { app = "vscode" })
rex.bind("cmd+ctrl+o", "open_github")
```

## Limits

- **The list and Settings need a Rex server with control API revision 17 or
  later**, such as 0.1.0-preview.25. Run `rex api call server.version` to see
  the server's version and `api_revision`. If your Rex app was updated but
  the server is older, choose **Restart Server…** in the command palette.
- On an older server, `cmd+o` shows a key-mode pop-up instead: press `f` for
  Finder, `v` for VS Code, `c` for Cursor, `g` for GitHub, or `escape` to
  cancel. The pop-up has a key for every app in the list, installed or not,
  and always has `g`. Settings don't work on an older server. Use the options
  in `init.lua` instead.
- Apps open on the machine that runs the Rex server. For a pane on a remote
  host, this does not work.
- Only an `origin` remote on github.com gets **Open on GitHub**.
- Rex looks for installed apps once. After you install an app, run
  `rex config reload`.

## Development

```sh
bash test/run.sh   # unit tests with a fake rex, and shellcheck (CI)
bash test/e2e.sh   # end-to-end, against your running Rex
```

## License

[MIT](LICENSE)
