# Rex R for Neovim

Send R code from Neovim to a regular Rex terminal split. You can type directly in the R console, use its history and line editing, and see the code Neovim submits. The plugin also works with an R prompt you open over SSH.

## Setup

You need Neovim 0.11 or newer and a Rex CLI with terminal process inspection and `rex send --submit`. The prototype was tested with Rex `1.1.0-preview.2`. Local starts also need `R` on Neovim's `PATH`.

Add this to `init.lua`, or put the repo on your runtime path with your plugin manager and call `setup()`:

```lua
vim.opt.runtimepath:prepend(vim.fn.expand("~/code/rex-r-nvim"))
require("rex_r").setup()
```

Open an `.R` file in Neovim inside a Rex terminal, then run `:RRestart` to open the R split beside it. Move the cursor onto a line and press `,,` to send it. Other R buffers in that Neovim instance can use the same console.

## Commands

| Command | Behavior |
| --- | --- |
| `:RRestart` | Start or replace the local R console. R starts from Neovim's `:pwd`, so `:lcd` and `:tcd` work too. |
| `:RRestart {shell command}` | Start R through your interactive login shell. Future restarts of that console reuse the command. |
| `:RLink {pane-id}` | Link this buffer to an existing pane with R in the foreground. |
| `:RLink! {pane-id}` | Link this buffer to an SSH pane. See the prompt setup below. |
| `:RSend` | Send the current line or an Ex range such as `:10,20RSend` or `:%RSend`. |
| `,,` | Send the current line in Normal mode. |
| `,e` | Send the paragraph in Normal mode or the selection in Visual mode. |

The default launch runs the `R` executable directly with `--no-save --no-restore --quiet`. A restart replaces the R process and its in-memory workspace. If you linked to a shell that runs R, the plugin opens a separate console and leaves that shell open.

For a shell alias or setup commands, use either of these forms:

```vim
:RRestart R --no-restore
:RRestart export TZ=UTC && R --no-restore
```

## SSH consoles

1. In the Rex pane you plan to use for SSH, run `echo "$REX_BLOCK"` and copy the full `block:…` ID.
2. Connect over SSH and start R. At the R prompt, run `options(prompt = "Rex-R> ")`.
3. In the Neovim buffer, run `:RLink! {pane-id}` and use the regular send commands.

The plugin checks that SSH is in the foreground and that `Rex-R>` is the last visible line before sending. Restart remote R in the SSH pane and set the prompt again. The remote R working directory comes from the remote session.

## Configuration

By default the plugin gets the editor pane from `REX_BLOCK` and the server from `REX_SERVER`. The editor pane's ID also identifies its session. For a separate Rex install or when Neovim is outside Rex, pass these options as needed:

```lua
require("rex_r").setup({
  rex = "rex",                  -- CLI name on PATH or an absolute path
  server = "rex-dev",           -- Rex server name or address
  session = "my-session",       -- session ID or name
  editor_block = "block:…",     -- pane to split when opening the first console
  mappings = false,             -- keep the commands and set your own maps
})
```

Run `:command R` in an R buffer to list its R commands. If Neovim uses an older Rex executable on `PATH`, set `rex` to the preview CLI that supports the commands above.
