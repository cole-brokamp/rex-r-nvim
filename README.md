# Rex R for Neovim

Send R code from Neovim to an interactive R console in a Rex pane.

## Quick start

You need Neovim 0.11+, a Rex CLI with `rex send --submit`, and `R` on your `PATH` for local consoles.

The shortcuts below use comma as the local leader. Set `vim.g.maplocalleader = ","` before loading plugins to use them as shown. If you already use a different local leader, keep it and substitute that key for the first comma. Neovim’s default is `\`.

Add this entry to your [lazy.nvim](https://github.com/folke/lazy.nvim) plugin list.

```lua
{
  "cole-brokamp/rex-r-nvim",
  ft = "r",
  main = "rex_r",
  opts = {},
},
```

1. Restart Neovim inside Rex and open an `.R` file to load the plugin.
2. Press `,ss` to start R on the right or `,sl` to choose an existing console.
3. Once R is ready, put the cursor on a line containing `mean(c(2, 4, 6))` and press `,,`. R prints `[1] 4`.

## Default shortcuts

All shortcuts use Normal mode unless marked Visual. With [which-key](https://github.com/folke/which-key.nvim) installed, pause after the local leader to browse the groups.

### In R files

| Group | Keys | Action | Mapping option |
| :--- | :---: | :--- | :--- |
| Session | `,ss` | Start R or keep the current workspace | `start` |
| | `,sl` | Link this buffer to a running console | `link` |
| | `,sr` | Restart R **and discard the workspace** | `restart` |
| | `,sq` | Quit R with `q()` | `quit` |
| Send | `,,` | Run the current line | `line` |
| | `,e` | Run the current paragraph | `paragraph` |
| | `,e` (Visual) | Run the selection, including part of a line | `selection` |
| Inspect | `,o` | Print the object under the cursor | `print` |
| | `,O` | Inspect with `tibble::glimpse()` | `glimpse` |
| Help | `,h` | Show LSP hover information | `hover` |
| | `,H` | Open R help in a browser | `help` |

### In R and other files

Start or link R, then open `_pkgdown.yml` in the same Neovim instance. Save your changes and press **`,ds`** to build the site. You can also run `:RexR send devtools::build_site()` directly.

| Group | Keys | Action | Mapping option |
| :--- | :---: | :--- | :--- |
| devtools | `,dc` | `devtools::check()` | `check` |
| | `,dd` | `devtools::document()` | `document` |
| | `,de` | `devtools::run_examples()` | `run_examples` |
| | `,dl` | `devtools::load_all()` | `load_all` |
| | `,dm` | `devtools::build_manual()` | `build_manual` |
| | `,dr` | `devtools::build_readme()` | `build_readme` |
| | `,ds` | `devtools::build_site()` | `build_site` |
| | `,dt` | `devtools::test()` | `test` |
| Graphics | `,gg` | Start httpgd if needed and open the viewer | `graphics_open` |
| | `,gx` | Close the httpgd device | `graphics_close` |

**Which console receives the code?** R buffers share the console started with `,ss` unless you use `,sl` to link a buffer to a specific pane. Other files follow the most recently visited R buffer with a console. To change the target, visit the desired R buffer and return to your file. The expression runs in that R workspace and working directory.

- Hiding an R buffer keeps its link. Unloading or deleting it switches to the next most recently visited R buffer with a console. If none remain, the shortcuts and command disappear from other files.
- If the selected pane closes or returns to a shell, the send fails. Open an R file and start or link R again. For an SSH pane, Rex can check only that SSH is running. Make sure the remote R prompt is ready.
- Other files keep their existing shortcuts. Only explicit expressions are accepted there. Lines, ranges, selections and `<object>` require an R buffer.

## Commands

Use `:RexR` in the command line, mappings and scripts. In an R buffer, type `:RexR` followed by a space and press Tab for completions.

| Command | What runs |
| --- | --- |
| `:RexR` | Start an R console if one is needed |
| `:RexR link` | Choose a pane for this R buffer |
| `:RexR restart` | Start a fresh R workspace |
| `:RexR send` | Current line or visually selected lines |
| `:10,20 RexR send` | Lines 10–20 |
| `:%RexR send` | Entire file |
| `:RexR send devtools::load_all()` | The expression after `send` |
| `:RexR send tibble::glimpse(<object>)` | A summary of the object under the cursor |

`<object>` expands to the name under the cursor. On `fit$data`, place the cursor on `fit` to inspect the whole object or on `data` to inspect `fit$data`.

## Customize shortcuts

Use the option names in the tables to change individual keys. For example, replace `opts = {}` in the plugin entry with this block.

```lua
opts = {
  mappings = {
    prefix = "<localleader>",
    start = "ss",
    build_site = "db",  -- use ,db instead of ,ds
    quit = false,       -- disable ,sq
    custom = {
      { "dt", "testthat::test_local()", desc = "Test locally" },
      { "gn", "dev.new()", desc = "New graphics device" },
      { "i", "str(<object>)", desc = "Inspect structure" },
      { "k", vim.lsp.buf.hover, desc = "Hover" },
    },
  },
},
```

Custom entries bind Normal mode keys to R expressions or Lua functions and take precedence over defaults on the same keys. Plain expressions also work in other files. Lua callbacks and templates containing `<object>` stay in R buffers.

- Set `mappings = false` to use commands only.
- Set `mappings.defaults = false` to keep only the keys you specify. Use `prefix = ""` for literal keys.
- Set `mappings.which_key = false` to skip which-key group labels.
- Set `other_buffers = false` at the top level of `opts` to restrict RexR to R buffers.

## Starting and restarting R

New R panes show the launch directory and command as a prompt, such as `~/analysis ❯ R --vanilla`. With the default launcher, the command includes the executable and flags. In Neovim, the launch command goes to `:messages` without a prompt.

**`:RexR restart` discards the current workspace.** Linked buffers stay connected.

- **Plugin-started R** opens in a replacement pane. Local consoles start in Neovim’s working directory with `R --no-save --no-restore --quiet`. RexR reuses a custom command on subsequent restarts on the same host.
- **Manually launched R** requires an explicit command such as `:RexR restart R --vanilla`. RexR reuses the same shell when it can identify R’s parent shell. A later `:RexR restart` reuses the command if the R process RexR launched is still running.

## Other Rex hosts

If your CLI and server support `rex split --host`, `:RexR restart @studio` starts R in the home directory of a configured host named `studio`. You can also start R in a project directory.

```vim
:RexR restart @studio cd ~/projects/analysis && R --no-restore
```

Files and packages must be available on that host. Use `:RexR restart @local` to return to the session server.

## Setup options

Set these in `opts`. lazy.nvim passes them to `require("rex_r").setup()`.

| Option | Purpose | Default |
| --- | --- | --- |
| `mappings` | [Customize shortcuts](#customize-shortcuts) | [Default shortcuts](#default-shortcuts) |
| `other_buffers` | Enable expressions in other regular file buffers | `true` |
| `on_attach` | Function called with the R buffer number after mappings are set | None |
| `command` | R launch command | See [Starting and restarting R](#starting-and-restarting-r) |
| `host` | Host for new consoles | Session server |
| `rex` | Rex executable | `"rex"` |
| `server` | Rex server | `REX_SERVER` |
| `session` | Session name or ID | Editor pane’s session |
| `editor_block` | Pane to split beside | `REX_BLOCK` |
