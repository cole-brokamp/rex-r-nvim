-- Run from the repository root with nvim --headless -u NONE -i NONE -l tests/run.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.env.SHELL = "/bin/sh"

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
    local name = assert(panes[cmd[8]], "Missing pane " .. cmd[8])
    local info = table.remove(process_steps, 1) or { child = { name = "sh" }, foreground = { name = name } }
    result.stdout = vim.json.encode(info)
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
    return pending == 0 and (not command:match("^RRestart") or #messages > before)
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
run("RRestart " .. launch)
local linked = r_buffer()
run("RLink block:1")
run("RRestart")
assert(launches[2] == launch and vim.deep_equal(closed, { "block:1" }))

local other = r_buffer()
run("RLink block:2")
panes["block:2"] = nil
run("RRestart")
assert(launches[3] == launch and #closed == 1)
for _, buf in ipairs({ default, linked, other }) do
  vim.api.nvim_set_current_buf(buf)
  run("RexR send")
end
assert(vim.deep_equal(sent, { "block:3", "block:3", "block:3" }))

-- An SSH link must stay remote even if the same ID is a managed local console.
run("RLink! block:3")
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
  assert(vim.fn.exists(":RSend") == 0)
  for _, name in ipairs({ "RLink", "RRestart", "RexR" }) do
    assert((vim.fn.exists(":" .. name) == 2) == enabled, name)
  end
  for _, map in ipairs({ { "n", ",," }, { "n", ",e" }, { "x", ",e" } }) do
    assert(vim.fn.maparg(map[2], map[1], false, true).buffer ~= 1, map[2])
  end
end
check_commands(true)
vim.bo.filetype = "python"
check_commands(false)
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
run("RLink!", "No SSH panes")
panes["block:python"] = "python3"
panes["block:remote"] = "ssh"
picked = "block:remote"
run("RLink")
assert(vim.tbl_count(items) == 2 and items[picked]:find("Project") and items[picked]:find("ssh"))
assert(items["block:3"] and not items["block:python"])
run("RexR send")
assert(sent[5] == picked)
run("RLink!")
assert(vim.tbl_count(items) == 1 and items[picked])
panes[picked] = "bash"
run("RexR send", "not running SSH")
assert(#sent == 5)
picked = "block:3"
run("RLink")
run("RRestart")
assert(launches[4] == launch and closed[2] == "block:3")

picked = nil
run("RLink")
run("RexR send")
assert(sent[6] == "block:4")
run("RLink block:python")
run("RexR send", "not running R")
assert(#sent == 6)
panes["block:manual"] = "radian"
picked = "block:manual"
run("RLink")
run("RexR send")
assert(sent[7] == picked)
panes[picked] = "bash"
run("RexR send", "not running R")
assert(#sent == 7)

-- Load a fresh setup with user-chosen keys, including an existing R buffer.
package.loaded.rex_r = nil
require("rex_r").setup({
  server = "", editor_block = "block:editor",
  mappings = { line = ",l", paragraph = ",p", selection = ",s" },
})
check_commands(true)
run("RLink block:4")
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
run("RexR", "Use :RexR send")
run("1,2RexR send print(x)", "either a line range or an R expression")
run("RexR sendx 1", "Use :RexR send")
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
  process_steps = { running, running, { foreground = bash }, { foreground = bash }, running }
  run(command)
  assert(#process_steps == 0 and #sent == before + 2)
  assert(sent[before + 1] == "block:manual" and sent[before + 2] == "block:manual")
  assert(inputs[before + 1] == 'base::quit(save = "no")' and inputs[before + 2] == expected)
  assert(#launches == splits and #closed == closes)
end
local manual = r_buffer()
run("RLink block:manual")
panes["block:manual"] = "R"
shell_restart("RRestart", "R")
shell_restart("RRestart " .. launch, launch)
r_buffer()
run("RLink block:manual")
shell_restart("RRestart", launch)
vim.api.nvim_set_current_buf(manual)
shell_restart("RRestart", launch)

-- Never send a launch command to a different shell or terminate an unknown parent.
local before = #sent
process_steps = { running, { foreground = { name = "bash", pid = 99 }, last_exit = {} } }
run("RRestart", "original shell did not return")
assert(#sent == before + 1 and payload == 'base::quit(save = "no")')
process_steps = { { child = { name = "wrapper", pid = 10 }, foreground = running.foreground } }
run("RRestart", "parent shell")
panes["block:manual"] = "bash"
run("RRestart", "not running R")
run("RLink! block:remote")
run("RRestart", "Restart R in the SSH pane")
assert(#sent == before + 1 and #launches == 4 and #closed == 2)

-- A configured command applies to both launch paths. An explicit override wins.
package.loaded.rex_r = nil
local configured = "R --vanilla"
require("rex_r").setup({ server = "", editor_block = "block:editor", command = configured })
run("RLink block:manual")
panes["block:manual"] = "R"
shell_restart("RRestart", configured)
shell_restart("RRestart " .. launch, launch)
shell_restart("RRestart", launch)
r_buffer()
run("RRestart")
assert(launches[5] == configured)
run("RRestart " .. launch)
run("RRestart")
assert(launches[6] == launch and launches[7] == launch)

-- A native host split stays in the editor's Rex session. Its login environment
-- supplies R, the shell and the working directory, even when absent locally.
package.loaded.rex_r = nil
require("rex_r").setup({ server = "", editor_block = "block:editor", host = "studio" })
local host_buf = r_buffer()
local path, shell = vim.env.PATH, vim.env.SHELL
vim.env.PATH, vim.env.SHELL = "/no-local-r", "/no-local-shell"
run("RRestart")
local first = splits[#splits]
assert(hosts["block:8"] == "studio" and vim.tbl_contains(first, "R"))
assert(not vim.tbl_contains(first, vim.fn.getcwd()) and not vim.tbl_contains(first, "--shell=none"))
assert(first[4] == "-s" and first[5] == "block:editor" and first[6] == "-b" and first[7] == "block:editor")
run("RRestart @other " .. launch)
assert(hosts["block:9"] == "other" and launches[9] == launch)
assert(not vim.tbl_contains(splits[#splits], vim.env.SHELL))
r_buffer()
picked = "block:9"
run("RLink")
run("RRestart")
assert(hosts["block:10"] == "other" and launches[10] == launch)
vim.api.nvim_set_current_buf(host_buf)
run("RexR send")
assert(sent[#sent] == "block:10")
local closes = #closed
run("RRestart @missing", "Unknown host")
run("RRestart @", "Use :RRestart @host")
run("RexR send")
assert(#closed == closes and #launches == 10 and sent[#sent] == "block:10")
panes["block:10"] = nil
run("RRestart")
assert(hosts["block:11"] == "other" and launches[11] == launch)
vim.env.PATH, vim.env.SHELL = path, shell
run("RRestart @local R --quiet")
assert(not hosts["block:12"] and launches[12] == "R --quiet")
run("RRestart")
assert(not hosts["block:13"] and launches[13] == "R --quiet")
run("RRestart @studio")
assert(hosts["block:14"] == "studio" and launches[14] ~= "R --quiet")

-- A linked native pane carries its own host even if it disappears after linking.
panes["block:external"], hosts["block:external"] = "R", "host:external"
picked = "block:external"
run("RLink")
panes[picked] = nil
run("RRestart")
assert(hosts["block:15"] == "host:external")
panes["block:manual"] = "R"
run("RLink block:manual")
local submits = #sent
run("RRestart @studio")
assert(hosts["block:16"] == "studio" and #sent == submits and panes["block:manual"] == "R")
print("Rex R regression tests passed")
