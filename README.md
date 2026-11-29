# rex-open

[![test](https://github.com/jellynugget/rex-open/actions/workflows/test.yml/badge.svg)](https://github.com/jellynugget/rex-open/actions/workflows/test.yml)

Open the folder of the focused [Rex](https://www.superlogical.com/rex) pane in
Finder, VS Code, Cursor, another app, or on GitHub.

![The cmd+o list in Rex](docs/picker.png)

## Install

Requires Rex for macOS.

```sh
git clone https://github.com/jellynugget/rex-open ~/github/rex-open
cd ~/github/rex-open
./install.sh              # ./install.sh --uninstall to remove
```

To update, run `git pull`, then `rex config reload`.

## Use

- `cmd+o`: choose an app from a list.
- `cmd+shift+o`: open in the default app (Finder).
- Command palette: type **Open:**.

Choose **Settings…** in the list to change the keys, the default app and the
apps in the list.

## Options

Settings in Rex replace these options.

```lua
require("open").setup{
  pick_key = "cmd+o",           -- false for no key
  default_key = "cmd+shift+o",  -- false for no key
  default = "cursor",           -- an app name, or "github"
  github = true,                -- false hides Open on GitHub
  apps = {
    xcode = false,                                      -- remove an app
    nova = { title = "Nova", app = "Nova", key = "n" }, -- add an app
    term = { title = "Terminal", cmd = { "open", "-a", "Terminal", "{dir}" } },
  },
}
```

## Limits

- The list needs a Rex server with API revision 17 or later. Older servers
  show a key pop-up instead.
- Apps open on the machine that runs the Rex server, so remote panes do not
  work.

## Development

```sh
bash test/run.sh   # unit tests and shellcheck
bash test/e2e.sh   # against your running Rex
```

## License

[MIT](LICENSE)
