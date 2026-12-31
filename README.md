# Rex R for Neovim

Send R code from Neovim to an interactive R console in a Rex pane.

## Quick start

You need Neovim 0.11+, a Rex CLI with `rex send --submit`, and `R` on your `PATH` for local consoles.

To install from GitHub, add this entry to your [lazy.nvim](https://github.com/folke/lazy.nvim) plugin list.

```lua
{
  "cole-brokamp/rex-r-nvim",
  ft = "r",
  main = "rex_r",
  opts = {},
},
```

1. Restart Neovim inside Rex and open an `.R` file to load the plugin.
2. Run `:rexr restart` to open R on the right, or `:rexr link` to choose an existing console.
3. Put the cursor on `mean(c(2, 4, 6))` and run `:rexr send`. R prints `[1] 4`.

## Commands

In an R buffer, type `:rexr` and a space, then press Tab to see the commands. Neovim expands `rexr` to `RexR`. Use `RexR` directly in mappings and scripts.

R buffers share the console started with `:rexr restart`. Use `:rexr link` to choose a different console for the current buffer. Make sure R is ready for input before sending.

| Command | What runs |
| --- | --- |
| `:rexr send` | Current line or visually selected lines |
| `:10,20 rexr send` | Lines 10–20 |
| `:%rexr send` | Entire file |
| `:rexr send devtools::load_all()` | The expression after `send` |
| `:rexr send tibble::glimpse(<object>)` | A summary of the object under the cursor |

`<object>` expands to the name under the cursor. On `fit$data`, place the cursor on `fit` to inspect the whole object or on `data` to inspect `fit$data`.

## Optional mappings

No keys are bound by default. For R buffer shortcuts, replace `opts = {}` in the lazy.nvim entry with the following.

```lua
opts = {
  mappings = {
    line = ",,",       -- Normal mode
    paragraph = ",e",  -- Normal mode, up to surrounding blank lines
    selection = ",e",  -- Visual mode, including part of a line
  },
},
```

For custom expressions, add mappings to `after/ftplugin/r.lua` in your Neovim config.

```lua
local function map_r(keys, code)
  vim.keymap.set("n", "<localleader>" .. keys, "<Cmd>RexR send " .. code .. "<CR>",
    { buffer = true, desc = code })
end

map_r("dl", "devtools::load_all()")
map_r("dt", "devtools::test()")
map_r("ds", "pkgdown::build_site()")

map_r("hg", "tibble::glimpse(<object>)")
map_r("hs", "summary(<object>)")

map_r("gn", "dev.new()")
map_r("gc", "dev.off()")
map_r("ga", "graphics.off()")
```

With `,` as your local leader, press `,hg` on `iris` to run `tibble::glimpse(iris)`.

## Restarting R

**`:rexr restart` discards the current workspace.** Linked buffers stay connected.

- **Plugin-started R** opens in a replacement pane. Local consoles start in Neovim’s working directory with `R --no-save --no-restore --quiet`.
- **Shell-started R** restarts in the same shell with `R`. Supply any flags you want to keep on the first restart.

A custom command such as `:rexr restart R --vanilla` is reused on subsequent restarts on the same host.

## Other Rex hosts

If your CLI and server support `rex split --host`, `:rexr restart @studio` starts R in the home directory of a configured host named `studio`. You can also start R in a project directory.

```vim
:rexr restart @studio cd ~/projects/analysis && R --no-restore
```

Files and packages must be available on that host. Use `:rexr restart @local` to return to the session server.

## Setup options

Set these in `opts`. lazy.nvim passes them to `require("rex_r").setup()`.

| Option | Purpose | Default |
| --- | --- | --- |
| `command` | R launch command | See [Restarting R](#restarting-r) |
| `host` | Host for new consoles | Session server |
| `rex` | Rex executable | `"rex"` |
| `server` | Rex server | `REX_SERVER` |
| `session` | Session name or ID | Editor pane’s session |
| `editor_block` | Pane to split beside | `REX_BLOCK` |
