-- Run from the repository root with nvim --headless -u NONE -i NONE -l tests/run.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.env.SHELL = "/bin/sh"
vim.g.maplocalleader = ","

local panes = { ["block:editor"] = "nvim" }
local launches, closed, sent, messages = {}, {}, {}, {}
local splits, hosts = {}, {}
local process_steps, inputs = {}, {}
local pending, payload = 0, nil
local notify = vim.notify
vim.notify = function(message, level, opts)
  if opts and opts.title == "Rex R" then
    table.insert(messages, message)
  else
    notify(message, level, opts)
  end
end
local echo = vim.api.nvim_echo
vim.api.nvim_echo = function(chunks, history, opts)
  if history then table.insert(messages, chunks[1][1]) end
  return echo(chunks, history, opts)
end

-- Keep Neovim's scheduled callbacks and buffer events real. Only replace the CLI.
local system = vim.system
vim.system = function(cmd, opts, done)
  if cmd[1] ~= "rex" then return system(cmd, opts, done) end
  local action = cmd[3]
  local result = { code = 0 }
  if action == "window" and cmd[4] == "ls" then
    local blocks = { { block_id = "block:other", creator_name = "other" } }
    for id in pairs(panes) do
      table.insert(blocks, { block_id = id, label = "shell", host = hosts[id], creator_name = "com.superlogical.terminal" })
    end
    result.stdout = vim.json.encode({ windows = { { label = "Project", layers = { { blocks = blocks } } } } })
  elseif action == "block" and cmd[4] == "ls" then
    local blocks = {}
    for id in pairs(panes) do
      table.insert(blocks, { block_id = id, placement = "placed", host = hosts[id] })
    end
    result.stdout = vim.json.encode({ blocks = blocks })
  elseif action == "block" and cmd[4] == "call" then
    local name = panes[cmd[8]]
    if name then
      local info = table.remove(process_steps, 1) or { child = { name = "sh" }, foreground = { name = name } }
      result.stdout = vim.json.encode(info)
    else
      result = { code = 1, stderr = "Missing pane " .. cmd[8] }
    end
  elseif action == "block" and cmd[4] == "close" then
    table.insert(closed, cmd[7])
    panes[cmd[7]] = nil
  elseif action == "split" then
    table.insert(splits, cmd)
    local host
    for i, flag in ipairs(cmd) do
      if flag == "--host" then host = cmd[i + 1] end
    end
    if host == "missing" then
      result = { code = 1, stderr = "Unknown host" }
    else
      table.insert(launches, cmd[#cmd])
      local id = "block:" .. #launches
      panes[id], hosts[id] = "R", host
      result.stdout = vim.json.encode({ block_ids = { id } })
    end
  elseif action == "send" then
    assert(cmd[8] == "--submit")
    payload = opts.stdin
    table.insert(sent, cmd[7])
    table.insert(inputs, payload)
  else
    error(vim.inspect(cmd))
  end
  pending = pending + 1
  done(result)
  vim.schedule(function() pending = pending - 1 end)
end

local function run(command, warning)
  local before = #messages
  vim.cmd(command)
  assert(vim.wait(1500, function()
    return pending == 0 and (not command:match("^RexR restart") or #messages > before)
  end, 1), command)
  if warning then
    assert(#messages == before + 1 and messages[#messages]:find(warning, 1, true), vim.inspect(messages))
  elseif #messages > before then
    assert(messages[#messages]:match("^R launched"), messages[#messages])
  end
end

local function r_buffer()
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(buf)
  vim.bo.filetype = "r"
  vim.api.nvim_set_current_line("1 + 1")
  return buf
end

require("rex_r").setup({ server = "", editor_block = "block:editor" })
local default = r_buffer()
local launch = "export TZ=UTC && R --no-restore"
local messagesopt, more = vim.o.messagesopt, vim.o.more
run("RexR restart " .. launch)
assert(messages[#messages]:find("R command: " .. launch, 1, true))
assert(vim.api.nvim_exec2("messages", { output = true }).output:find("R command: " .. launch, 1, true))
assert(vim.o.messagesopt == messagesopt and vim.o.more == more)
local linked = r_buffer()
run("RexR link block:1")
run("RexR restart")
assert(launches[2] == launch and vim.deep_equal(closed, { "block:1" }))

local other = r_buffer()
run("RexR link block:2")
panes["block:2"] = nil
run("RexR restart")
assert(launches[3] == launch and #closed == 1)
for _, buf in ipairs({ default, linked, other }) do
  vim.api.nvim_set_current_buf(buf)
  run("RexR send")
end
assert(vim.deep_equal(sent, { "block:3", "block:3", "block:3" }))

-- An SSH link must stay remote even if the same ID is a managed local console.
run("RexR link! block:3")
run("RexR send", "not running SSH")
assert(#sent == 3)
panes["block:3"] = "ssh"
run("RexR send")
assert(#sent == 4)
panes["block:3"] = "R"
run("RexR send", "not running SSH")
assert(#sent == 4)

local function check_commands(enabled)
  assert(vim.fn.exists(":RexLink") == 0 and vim.fn.exists(":RexSend") == 0)
  for _, name in ipairs({ "RSend", "RLink", "RRestart" }) do
    assert(vim.fn.exists(":" .. name) == 0, name)
  end
  assert((vim.fn.exists(":RexR") == 2) == enabled)
  assert(vim.fn.maparg("rexr", "c", true) == "")
  for _, map in ipairs({ { "n", ",," }, { "n", ",e" }, { "x", ",e" } }) do
    assert((vim.fn.maparg(map[2], map[1], false, true).buffer == 1) == enabled, map[2])
  end
end
check_commands(true)
vim.bo.filetype = "python"
assert(vim.fn.exists(":RexR") == 2 and vim.fn.maparg(",,", "n") == "")
assert(vim.fn.maparg(",ds", "n", false, true).buffer == 1)
vim.bo.filetype = "r"
check_commands(true)
run("RexR send", "not running SSH")
assert(#sent == 4)

vim.keymap.set("n", ",e", "<Nop>", { buffer = true })
vim.cmd('command! -buffer RexR echo "replacement"')
vim.bo.filetype = "python"
assert(vim.fn.maparg(",e", "n") == "<Nop>")
assert(vim.fn.maparg(",,", "n") == "")
assert(vim.fn.exists(":RexR") == 2)

-- Discover local and SSH terminals without copying IDs or reading terminal history.
local picked, items
vim.ui.select = function(choices, opts, choose)
  items = {}
  local selected
  for _, item in ipairs(choices) do
    items[item.id] = opts.format_item(item)
    if item.id == picked then selected = item end
  end
  choose(selected)
end
r_buffer()
run("RexR link!", "No SSH panes")
panes["block:python"] = "python3"
panes["block:remote"] = "ssh"
picked = "block:remote"
run("RexR link")
assert(vim.tbl_count(items) == 2 and items[picked]:find("Project") and items[picked]:find("ssh"))
assert(items["block:3"] and not items["block:python"])
run("RexR send")
assert(sent[5] == picked)
run("RexR link!")
assert(vim.tbl_count(items) == 1 and items[picked])
panes[picked] = "bash"
run("RexR send", "not running SSH")
assert(#sent == 5)
picked = "block:3"
run("RexR link")
run("RexR restart")
assert(launches[4] == launch and closed[2] == "block:3")

picked = nil
run("RexR link")
run("RexR send")
assert(sent[6] == "block:4")
run("RexR link block:python")
run("RexR send", "not running R")
assert(#sent == 6)
panes["block:manual"] = "radian"
picked = "block:manual"
run("RexR link")
run("RexR send")
assert(sent[7] == picked)
panes[picked] = "bash"
run("RexR send", "not running R")
assert(#sent == 7)

-- Load a fresh setup with user-chosen keys, including an existing R buffer.
vim.api.nvim_clear_autocmds({ group = "RexR" })
r_buffer()
package.loaded.rex_r = nil
require("rex_r").setup({
  server = "", editor_block = "block:editor",
  mappings = { defaults = false, prefix = "", line = ",l", paragraph = ",p", selection = ",s" },
})
assert(vim.fn.exists(":RexR") == 2 and vim.fn.maparg(",ss", "n") == "")
run("RexR link block:4")
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "x <- 5", "print(x)", "", "y <- 3" })
run("normal gg0,l")
assert(sent[8] == "block:4" and payload == "x <- 5")
run("normal ,p")
assert(sent[9] == "block:4" and payload == "x <- 5\nprint(x)")
run("normal 0v3l,s")
assert(sent[10] == "block:4" and payload == "x <-")
vim.cmd("normal! \27")
-- Direct expressions use this buffer's link without touching its contents.
local tick = vim.api.nvim_buf_get_changedtick(0)
vim.keymap.set("n", ",dl", "<Cmd>RexR send devtools::load_all()<CR>", { buffer = true })
run("normal ,dl")
assert(sent[11] == "block:4" and payload == "devtools::load_all()")
local expression = [[iris |> plot(main = "A  |  B", xlab = 'x')]]
run("RexR send " .. expression)
assert(sent[12] == "block:4" and payload == expression)
assert(vim.api.nvim_buf_get_changedtick(0) == tick)
local active_splits, active_closes = #splits, #closed
run("RexR", "R is already running")
assert(#splits == active_splits and #closed == active_closes and #sent == 12)
run("1,2RexR send print(x)", "either a line range or an R expression")
run("RexR sendx 1", "Use :RexR to start R")
panes["block:4"] = "bash"
run("RexR send grDevices::dev.new()", "not running R")
panes["block:4"] = "R"
assert(#sent == 12)

-- Without an expression, send the current line or the entire Ex range.
vim.api.nvim_win_set_cursor(0, { 2, 0 })
run("RexR send")
assert(payload == "print(x)")
run("1,2RexR send")
assert(payload == "x <- 5\nprint(x)")
vim.cmd("normal! 2GV2j\27")
run("'<,'>RexR send")
assert(payload == "print(x)\n\ny <- 3")
run("%RexR send")
assert(payload == "x <- 5\nprint(x)\n\ny <- 3")
assert(#sent == 16)

vim.keymap.del("n", ",dl", { buffer = true })
vim.keymap.set("n", ",p", "<Nop>", { buffer = true })
vim.bo.filetype = "python"
check_commands(false)
assert(vim.fn.maparg(",l", "n") == "" and vim.fn.maparg(",s", "x") == "")
assert(vim.fn.maparg(",p", "n") == "<Nop>")

-- A shell-started R stays in the same pane. Wait for the exact parent, including
-- the macOS case where login is the terminal child and bash is an ancestor.
local bash = { name = "bash", pid = 22 }
local running = {
  child = { name = "login", pid = 10 }, ancestors = { bash }, foreground = { name = "R", pid = 44 },
}
local function shell_restart(command, expected)
  local before, splits, closes = #sent, #launches, #closed
  local replacement = vim.deepcopy(running)
  replacement.foreground.pid = running.foreground.pid + 1
  process_steps = { running, running, { foreground = bash }, { foreground = bash }, replacement }
  run(command)
  assert(#process_steps == 0 and #sent == before + 2)
  assert(sent[before + 1] == "block:manual" and sent[before + 2] == "block:manual")
  assert(inputs[before + 1] == 'base::quit(save = "no")' and inputs[before + 2] == expected)
  assert(#launches == splits and #closed == closes)
  assert(messages[#messages]:find("R command: " .. expected, 1, true))
  running = replacement
end
local manual = r_buffer()
run("RexR link block:manual")
panes["block:manual"] = "R"
local before_restart = #sent
process_steps = { running }
run("RexR restart", "launch command for this linked R process is unknown")
assert(#sent == before_restart and #launches == 4 and #closed == 2)
shell_restart("RexR restart R", "R")
shell_restart("RexR restart " .. launch, launch)
r_buffer()
run("RexR link block:manual")
shell_restart("RexR restart", launch)
vim.api.nvim_set_current_buf(manual)
shell_restart("RexR restart", launch)
local different_process = vim.deepcopy(running)
different_process.foreground.pid = running.foreground.pid + 1
before_restart = #sent
process_steps = { different_process }
run("RexR restart", "launch command for this linked R process is unknown")
assert(#sent == before_restart and #launches == 4 and #closed == 2)

-- Never send a launch command to a different shell or terminate an unknown parent.
local before = #sent
process_steps = { running, { foreground = { name = "bash", pid = 99 }, last_exit = {} } }
run("RexR restart", "original shell did not return")
assert(#sent == before + 1 and payload == 'base::quit(save = "no")')
process_steps = { { child = { name = "wrapper", pid = 10 }, foreground = running.foreground } }
run("RexR restart", "parent shell")
panes["block:manual"] = "bash"
run("RexR restart", "not running R")
run("RexR link! block:remote")
run("RexR restart", "Restart R in the SSH pane")
assert(#sent == before + 1 and #launches == 4 and #closed == 2)

-- Configuration supplies the default for a new split, without guessing how a
-- manually linked R was launched.
package.loaded.rex_r = nil
local configured = "R --vanilla"
require("rex_r").setup({ server = "", editor_block = "block:editor", command = configured })
run("RexR link block:manual")
panes["block:manual"] = "R"
before_restart = #sent
process_steps = { running }
run("RexR restart", "launch command for this linked R process is unknown")
assert(#sent == before_restart)
shell_restart("RexR restart " .. configured, configured)
shell_restart("RexR restart " .. launch, launch)
shell_restart("RexR restart", launch)
r_buffer()
run("RexR restart")
assert(launches[5] == configured)
run("RexR restart " .. launch)
run("RexR restart")
assert(launches[6] == launch and launches[7] == launch)

-- A native host split stays in the editor's Rex session. Its login environment
-- supplies R, the shell and the working directory, even when absent locally.
package.loaded.rex_r = nil
require("rex_r").setup({ server = "", editor_block = "block:editor", host = "studio" })
local host_buf = r_buffer()
local path, shell = vim.env.PATH, vim.env.SHELL
vim.env.PATH, vim.env.SHELL = "/no-local-r", "/no-local-shell"
run("RexR restart")
local first = splits[#splits]
assert(hosts["block:8"] == "studio" and vim.tbl_contains(first, "R"))
assert(not vim.tbl_contains(first, vim.fn.getcwd()) and not vim.tbl_contains(first, "--shell=none"))
assert(first[4] == "-s" and first[5] == "block:editor" and first[6] == "-b" and first[7] == "block:editor")
run("RexR restart @other " .. launch)
assert(hosts["block:9"] == "other" and launches[9] == launch)
assert(not vim.tbl_contains(splits[#splits], vim.env.SHELL))
r_buffer()
picked = "block:9"
run("RexR link")
run("RexR restart")
assert(hosts["block:10"] == "other" and launches[10] == launch)
vim.api.nvim_set_current_buf(host_buf)
run("RexR send")
assert(sent[#sent] == "block:10")
local closes = #closed
run("RexR restart @missing", "Unknown host")
run("RexR restart @", "Use :RexR restart @host")
run("RexR send")
assert(#closed == closes and #launches == 10 and sent[#sent] == "block:10")
panes["block:10"] = nil
run("RexR restart")
assert(hosts["block:11"] == "other" and launches[11] == launch)
vim.env.PATH, vim.env.SHELL = path, shell
run("RexR restart @local R --quiet")
assert(not hosts["block:12"] and launches[12] == "R --quiet")
run("RexR restart")
assert(not hosts["block:13"] and launches[13] == "R --quiet")
run("RexR restart @studio")
assert(hosts["block:14"] == "studio" and launches[14] ~= "R --quiet")

-- A linked native pane carries its own host even if it disappears after linking.
panes["block:external"], hosts["block:external"] = "R", "host:external"
picked = "block:external"
run("RexR link")
panes[picked] = nil
run("RexR restart")
assert(hosts["block:15"] == "host:external")
panes["block:manual"] = "R"
run("RexR link block:manual")
local submits = #sent
run("RexR restart @studio")
assert(hosts["block:16"] == "studio" and #sent == submits and panes["block:manual"] == "R")
-- Exercise commands and ranges through Neovim’s command line.
local function type_keys(keys)
  vim.api.nvim_feedkeys(keys .. "\r", "xt", false)
  assert(vim.wait(1500, function() return pending == 0 end, 1))
end
r_buffer()
type_keys(":RexR restart @local")
assert(panes["block:17"] == "R" and not hosts["block:17"])
type_keys(":RexR link block:manual")
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "iris", "mtcars", "cars" })
type_keys(":1,2 RexR send")
assert(sent[#sent] == "block:manual" and payload == "iris\nmtcars")
type_keys("2GVj:RexR send")
assert(payload == "mtcars\ncars")
type_keys("gg:RexR send tibble::glimpse(<object>)")
assert(payload == "tibble::glimpse(iris)")
assert(vim.deep_equal(vim.fn.getcompletion("RexR re", "cmdline"), { "restart" }))
run("1,2RexR restart", "accepts a range")
assert(#launches == 17)

-- Substitute names at the cursor only for explicit expressions.
vim.keymap.set("n", ",hg", "<Cmd>RexR send tibble::glimpse(<object>)<CR>", { buffer = true })
local function cursor(line, at)
  vim.api.nvim_set_current_line(line)
  vim.api.nvim_win_set_cursor(0, { 1, assert(line:find(at, 1, true)) - 1 })
end
cursor("print(my.data$col)", "data")
run("normal ,hg")
assert(payload == "tibble::glimpse(my.data)")
cursor("print(my.data$col)", "col")
run("RexR send list(<object>, class(<object>))")
assert(payload == "list(my.data$col, class(my.data$col))")
cursor("x <- datasets::iris", "iris")
run("normal ,hg")
assert(payload == "tibble::glimpse(datasets::iris)")
cursor("df$`a % b`", "%")
run("normal ,hg")
assert(payload == "tibble::glimpse(df$`a % b`)")
cursor("df <- 42", "df")
run([[RexR send cat("<object>", <object>) # <object>]])
assert(payload == [[cat("<object>", df) # <object>]])
local before_object = #sent
for _, at in ipairs({ " ", "<-", "42", "text", "comment" }) do
  cursor('df <- 42 + "text" # comment', at)
  run("RexR send str(<object>)", "cursor on an R object")
end
cursor("models[[1]]$data", "data")
run("RexR send str(<object>)", "cursor on an R object")
assert(#sent == before_object)
cursor('print("<object>")', "print")
run("RexR send")
assert(payload == 'print("<object>")')
vim.bo.filetype = "python"

-- User-defined mappings share the command's send path and filetype lifetime.
package.loaded.rex_r = nil
local attached, hovered = {}, nil
local literal = [[cat("<CR> | 100%")]]
local plugin = require("rex_r")
local valid, err = pcall(plugin.setup, { mappings = { custom = { { "oops" } } } })
assert(not valid and err:find("mappings.custom[1]", 1, true))
plugin.setup({
  server = "", editor_block = "block:editor",
  mappings = {
    prefix = "<localleader>", line = ",", paragraph = "e", selection = "e",
    link = "sl", restart = "sr",
    custom = {
      { "dl", "devtools::load_all()", desc = "load all" },
      { "O", "tibble::glimpse(<object>)" },
      { "p", literal },
      { "h", function() hovered = vim.api.nvim_get_current_buf() end, desc = "hover" },
    },
  },
  on_attach = function(buf)
    assert(vim.fn.maparg(",dl", "n", false, true).desc == "load all")
    table.insert(attached, buf)
  end,
})
local first_buf = r_buffer()
run("normal ,sr")
local launched = "block:" .. #launches
run("normal ,dl")
assert(sent[#sent] == launched and payload == "devtools::load_all()")
local second_buf = r_buffer()
assert(vim.deep_equal(attached, { first_buf, second_buf }))
picked = "block:manual"
run("normal ,sl")
cursor("my.data$col", "col")
run("normal ,O")
assert(sent[#sent] == picked and payload == "tibble::glimpse(my.data$col)")
run("normal ,,")
assert(payload == "my.data$col")
run("normal ,p")
assert(payload == literal)
local sends = #sent
run("normal ,h")
assert(hovered == second_buf and #sent == sends)
cursor("df <- 1", " ")
run("normal ,O", "cursor on an R object")
assert(#sent == sends)
vim.keymap.set("n", ",p", "<Nop>", { buffer = true })
vim.bo.filetype = "python"
assert(vim.fn.maparg(",dl", "n", false, true).desc == "load all")
for _, lhs in ipairs({ ",sl", ",sr", ",O", ",h" }) do
  assert(vim.fn.maparg(lhs, "n") == "", lhs)
end
assert(vim.fn.maparg(",p", "n") == "<Nop>")
vim.api.nvim_set_current_buf(first_buf)
run("normal ,dl")
assert(sent[#sent] == launched)

-- Bare :RexR starts after a console exits and leaves existing processes alone.
package.loaded.rex_r = nil
require("rex_r").setup({ server = "", editor_block = "block:editor" })
r_buffer()
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "1 + 1", "2 + 2" })
local exe = vim.fn.exepath
vim.fn.exepath = function(name)
  return name == "R" and "/test R/bin/R" or exe(name)
end
local starts, stops = #launches, #closed
run("1,2RexR", "accepts a range")
assert(#launches == starts)
run("normal ,ss")
assert(#launches == starts + 1)
local default_command = "'/test R/bin/R' --no-save --no-restore --quiet"
assert(messages[#messages]:find("R command: " .. default_command, 1, true))
assert(vim.tbl_contains(splits[#splits], default_command))
run("RexR", "R is already running")
assert(#launches == starts + 1)
panes["block:" .. #launches] = nil
run("RexR")
assert(#launches == starts + 2 and #closed == stops)
local previous_pane = "block:" .. #launches
panes[previous_pane] = "bash"
run("RexR")
assert(#launches == starts + 3 and #closed == stops and panes[previous_pane] == "bash")
vim.fn.exepath = exe

package.loaded.rex_r = nil
require("rex_r").setup({ server = "", editor_block = "block:editor", command = launch })
r_buffer()
run("RexR")
assert(launches[#launches] == launch and messages[#messages]:find("R command: " .. launch, 1, true))

-- Default keys and which-key groups work with no mapping configuration.
local groups = {}
package.loaded["which-key"] = { add = function(spec)
  groups[spec.buffer] = {}
  for _, entry in ipairs(spec) do groups[spec.buffer][entry[1]] = entry.group end
end }
local function fresh(opts)
  vim.api.nvim_clear_autocmds({ group = "RexR" })
  vim.api.nvim_set_current_buf(vim.api.nvim_create_buf(true, false))
  package.loaded.rex_r = nil
  require("rex_r").setup(vim.tbl_extend("force", { server = "", editor_block = "block:editor" }, opts or {}))
end
fresh({ command = launch })
local yaml = vim.api.nvim_get_current_buf()
vim.api.nvim_buf_set_name(yaml, "_pkgdown.yml")
vim.bo.filetype = "yaml"
vim.api.nvim_set_current_line("template: bootstrap")
vim.keymap.set("n", ",dc", "<Nop>", { buffer = true })
local yaml_tick = vim.api.nvim_buf_get_changedtick(yaml)
local r1 = r_buffer()
for _, suffix in ipairs({ "ss", "sl", "sr", "sq", ",", "e", "h", "H", "o", "O",
  "dc", "dd", "de", "dl", "dm", "dr", "ds", "dt", "gg", "gx" }) do
  assert(vim.fn.maparg("," .. suffix, "n", false, true).buffer == 1, suffix)
end
assert(vim.fn.maparg(",e", "x", false, true).buffer == 1)
assert(groups[r1]["<localleader>s"] == "session" and groups[r1]["<localleader>g"] == "graphics")
vim.api.nvim_set_current_buf(yaml)
assert(vim.fn.exists(":RexR") == 0 and vim.fn.maparg(",ds", "n") == "")
vim.api.nvim_set_current_buf(r1)
run("RexR link block:manual")
vim.api.nvim_set_current_buf(yaml)
assert(groups[yaml]["<localleader>d"] == "devtools" and not groups[yaml]["<localleader>s"])
assert(vim.fn.maparg(",dc", "n") == "<Nop>")
for _, suffix in ipairs({ "ss", "sl", "sr", "sq", ",", "e", "h", "H", "o", "O" }) do
  assert(vim.fn.maparg("," .. suffix, "n") == "", suffix)
end
assert(vim.fn.maparg(",e", "x") == "")
run("normal ,ds")
assert(sent[#sent] == "block:manual" and payload == "devtools::build_site()")
run("RexR send getwd()")
assert(payload == "getwd()" and vim.api.nvim_buf_get_changedtick(yaml) == yaml_tick)
local count = #sent
for _, command in ipairs({ "RexR", "RexR send", "%RexR send", "RexR restart", "RexR link" }) do
  run(command, "Outside R buffers")
end
run("RexR send print(<object>)", "Use <object> in an R buffer")
assert(#sent == count)

-- A launched console and an explicit link coexist. Returning to the same YAML
-- buffer follows the last R buffer visited, even after a restart.
local r2 = r_buffer()
vim.cmd("normal ,ss")
vim.api.nvim_set_current_buf(yaml)
assert(vim.wait(1500, function() return pending == 0 end, 1))
run("normal ,dt")
assert(sent[#sent] == "block:" .. #launches and payload == "devtools::test()")
vim.api.nvim_set_current_buf(r2)
run("normal ,sr")
vim.api.nvim_set_current_buf(yaml)
run("normal ,ds")
assert(sent[#sent] == "block:" .. #launches)
vim.api.nvim_set_current_buf(r1)
vim.api.nvim_set_current_buf(yaml)
run("normal ,ds")
assert(sent[#sent] == "block:manual")
panes["block:manual"] = "bash"
count = #sent
run("normal ,ds", "not running R")
panes["block:manual"] = nil
run("normal ,ds", "Check the pane or use :RexR link")
assert(#sent == count)
vim.api.nvim_buf_delete(r1, { force = true })
run("normal ,ds")
assert(sent[#sent] == "block:" .. #launches)
vim.cmd("bdelete! " .. r2)
assert(vim.fn.exists(":RexR") == 0 and vim.fn.maparg(",ds", "n") == "")
assert(vim.fn.maparg(",dc", "n") == "<Nop>")

fresh()
local unloaded = r_buffer()
run("RexR link block:16")
vim.api.nvim_set_current_buf(vim.api.nvim_create_buf(true, false))
assert(vim.fn.maparg(",ds", "n", false, true).buffer == 1)
vim.cmd("bunload! " .. unloaded)
assert(vim.fn.exists(":RexR") == 0 and vim.fn.maparg(",ds", "n") == "")

fresh({ command = launch, mappings = {
  start = "go", quit = false, build_site = "dl", which_key = false,
  custom = { { "dt", "testthat::test_local()" }, { "f", "str(<object>)" } },
} })
local remapped = r_buffer()
assert(not groups[remapped] and vim.fn.maparg(",ss", "n") == "" and vim.fn.maparg(",sq", "n") == "")
run("normal ,go")
vim.api.nvim_set_current_buf(vim.api.nvim_create_buf(true, false))
vim.bo.filetype = "markdown"
assert(vim.fn.maparg(",ds", "n") == "" and vim.fn.maparg(",f", "n") == "")
run("normal ,dl")
assert(payload == "devtools::build_site()")
run("normal ,dt")
assert(payload == "testthat::test_local()")
vim.api.nvim_set_current_buf(vim.api.nvim_create_buf(false, true))
assert(vim.fn.exists(":RexR") == 0)

fresh({ mappings = false, other_buffers = false })
r_buffer()
assert(vim.fn.maparg(",ss", "n") == "" and vim.fn.maparg(",ds", "n") == "")
run("RexR link block:16")
vim.api.nvim_set_current_buf(vim.api.nvim_create_buf(true, false))
assert(vim.fn.exists(":RexR") == 0)
print("Rex R regression tests passed")
