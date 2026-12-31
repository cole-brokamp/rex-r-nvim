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
2. Run `:rexr` to open R on the right, or `:rexr link` to choose an existing console.
3. Put the cursor on `mean(c(2, 4, 6))` and run `:rexr send`. R prints `[1] 4`.

## Commands

In an R buffer, type `:rexr` and a space, then press Tab to see the commands. Neovim expands `rexr` to `RexR`. Use `RexR` directly in mappings and scripts.

R buffers share the console started with `:rexr`. Running it again preserves a running console and its workspace. Use `:rexr link` to choose a different console for the current buffer. Make sure R is ready for input before sending.

| Command | What runs |
| --- | --- |
| `:rexr` | Start an R console if one is needed |
| `:rexr restart` | Start a fresh R workspace |
| `:rexr send` | Current line or visually selected lines |
| `:10,20 rexr send` | Lines 10–20 |
| `:%rexr send` | Entire file |
| `:rexr send devtools::load_all()` | The expression after `send` |
| `:rexr send tibble::glimpse(<object>)` | A summary of the object under the cursor |

`<object>` expands to the name under the cursor. On `fit$data`, place the cursor on `fit` to inspect the whole object or on `data` to inspect `fit$data`.

## Optional mappings

No keys are bound by default. Keep your shortcuts in the lazy.nvim plugin entry by replacing `opts = {}` with the following.

```lua
opts = {
  mappings = {
    prefix = "<localleader>",
    line = ",",
    paragraph = "e",
    selection = "e",  -- Visual mode, including part of a line
    link = "sl",
    restart = "sr",
    custom = {
      { "dl", "devtools::load_all()", desc = "Load package" },
      { "dt", "devtools::test()", desc = "Test package" },
      { "gn", "dev.new()", desc = "Open graphics device" },
      { "gc", "dev.off()", desc = "Close graphics device" },
      { "o", "print(<object>)", desc = "Print object" },
      { "O", "tibble::glimpse(<object>)", desc = "Glimpse object" },
      { "h", vim.lsp.buf.hover, desc = "Hover" },
    },
  },
},
```

With `,` as your local leader, press `,dl` to load your package or `,O` on `iris` to run `tibble::glimpse(iris)`. Omit `prefix` to use the keys exactly as written.

Each `custom` entry maps a Normal mode shortcut to R code or a Lua function. The description is optional. All mappings are local to R buffers.

## Starting and restarting R

RexR prints the launch command in new R panes and includes it in the Neovim notification. The command shows the resolved executable and flags when using the default, or the exact shell command when you supply one. You can review the notification with `:messages`.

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
| `mappings` | [R buffer shortcuts](#optional-mappings) | None |
| `on_attach` | Function called with the buffer number after mappings are set | None |
| `command` | R launch command | See [Starting and restarting R](#starting-and-restarting-r) |
| `host` | Host for new consoles | Session server |
| `rex` | Rex executable | `"rex"` |
| `server` | Rex server | `REX_SERVER` |
| `session` | Session name or ID | Editor pane’s session |
| `editor_block` | Pane to split beside | `REX_BLOCK` |
