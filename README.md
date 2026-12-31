# Rex R for Neovim

Run R code from Neovim in a Rex terminal pane. Start a console beside your script or link to one you already have open. You can still type in the console, browse its history, and see the code Neovim sends.

## Setup

You need Neovim 0.11 or newer and a Rex CLI that supports `rex send --submit`. Check for `--submit` with `rex send --help`. To start a local console, you also need `R` on Neovim’s `PATH`.

Install the plugin with your Neovim plugin manager and call `require("rex_r").setup()`. For a local checkout, add these lines to your `init.lua` and adjust the path to the repository.

```lua
vim.opt.runtimepath:prepend(vim.fn.expand("~/code/rex-r-nvim"))
require("rex_r").setup()
```

Start Neovim in a Rex pane so the plugin can find your session automatically.

## Run your first line

1. Open an `.R` file and add a line such as `mean(c(2, 4, 6))`.
2. Run `:RRestart` to open R in a split to the right. If R is already running in another pane in the same Rex session, run `:RLink` and choose that pane.
3. Put the cursor on the line and run `:RSend`. You should see `[1] 4` in the console.

## Commands

These commands are available in buffers with the `r` filetype.

| Command | Action |
| --- | --- |
| `:RSend` | Run the current line. |
| `:10,20RSend` | Run lines 10 through 20. |
| `:%RSend` | Run the entire file. |
| `:RLink` | Choose an existing console for this buffer by tab, pane label, and program. |
| `:RRestart` | Start R or restart the linked console. |
| `:RRestart {command}` | Use a custom launch command for this console. |
| `:RRestart @host` | Start R on a Rex host in the same tab. |
| `:RRestart @local` | Start R on the server that owns the session. |

To run selected lines, select them in Visual mode and type `:RSend`. Neovim fills in the line range. Rex pastes the entire range and presses Enter once.

R buffers share the console you start with `:RRestart` unless you link them to another pane. When linking, choose a pane where R is ready for input. The plugin does not check the prompt.

## Optional key mappings

The plugin leaves all keys unbound by default. To add shortcuts, customize your `setup()` call. Include only the actions you want to map.

```lua
require("rex_r").setup({
  mappings = {
    line = ",,",       -- Normal mode: run the current line
    paragraph = ",e",  -- Normal mode: run the paragraph around the cursor
    selection = ",e",  -- Visual mode: run the selected text
  },
})
```

These mappings apply only in R buffers. A paragraph is a group of lines separated from the surrounding code by blank lines. The selection mapping also works with part of a line.

## Restarting R

**Restarting R discards the current in-memory workspace.** Save anything you need first. Buffers sharing the console stay linked after a restart.

- **If the plugin started R**, `:RRestart` opens a replacement on the same host and closes the old pane once R starts. Local consoles start in Neovim’s current directory (`:pwd`). The default command is `R --no-save --no-restore --quiet`.
- **If you started R in a shell**, use `:RLink` to choose its pane. When R is ready for input, `:RRestart` quits R without saving, waits for the original shell, then runs `R` in that same pane. The shell keeps its working directory, aliases, and environment.

To set a default launch command for both cases, add `command` to your `setup()` call.

```lua
require("rex_r").setup({
  command = "R --no-restore",
})
```

To override the default for one console, pass a command directly.

```vim
:RRestart export TZ=UTC && R --no-restore
```

Future restarts on the same host reuse the last successful command, including when you restart from a different linked buffer. For a manually started session, specify any extra flags you want to keep on the first restart.

## Run R on another machine

If your Rex CLI and session server support `rex split --host`, you can keep Neovim on your machine and run R on a different Rex host. Choose a host configured on the session server. For example, to use a host named `studio`, run `:RRestart @studio`. The R pane opens beside Neovim and you send code with `:RSend` as usual.

R starts in the host’s home directory using its own `PATH`. To work in a project, give the host a command that changes directories before starting R.

```vim
:RRestart @studio cd ~/projects/analysis && R --no-restore
```

Only the code you send goes to the host. Files and packages need to be available there. To use that host by default for new consoles, set `host` in your configuration.

```lua
require("rex_r").setup({ host = "studio" })
```

Use `:RRestart` to stay on the current host or `:RRestart @local` to switch back. Switching hosts uses the configured default command unless you specify a new one. If the launch fails, the existing console stays linked.

## Rex configuration

If you run Neovim outside Rex or have multiple Rex installations, you can pass these options to `setup()`.

| Option | Default | Purpose |
| --- | --- | --- |
| `rex` | `"rex"` | Choose the Rex executable by name or absolute path. |
| `server` | `REX_SERVER` | Choose the Rex server that owns the session. |
| `host` | Session server | Choose where new R consoles run by host label or ID. |
| `session` | The editor pane’s session | Choose a Rex session by name or ID. |
| `editor_block` | `REX_BLOCK` | Set the pane beside which to open the first R console. |
