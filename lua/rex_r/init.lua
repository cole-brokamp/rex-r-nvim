local M = {}
local configured = false
local ssh_prompt = "Rex-R>"

local function notify(message, level)
  vim.notify(message, level or vim.log.levels.WARN, { title = "Rex R" })
end

local function command_error(result)
  local stderr = vim.trim(result.stderr or "")
  return stderr ~= "" and stderr or "Rex command failed."
end

local function decode(result)
  if result.code ~= 0 then return nil, command_error(result) end
  local ok, value = pcall(vim.json.decode, result.stdout or "")
  if ok and type(value) == "table" then return value end
  return nil, "Could not read Rex's reply."
end

local function is_r(process)
  if type(process) ~= "table" then return false end
  local name = (process.name or ""):lower()
  return name == "r" or name == "radian" or name == "rterm"
end

local function paragraph(buf)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local row = vim.api.nvim_win_get_cursor(0)[1]
  while row <= #lines and vim.trim(lines[row]) == "" do row = row + 1 end
  if row > #lines then return {} end

  local first, last = row, row
  while first > 1 and vim.trim(lines[first - 1]) ~= "" do first = first - 1 end
  while last < #lines and vim.trim(lines[last + 1]) ~= "" do last = last + 1 end
  return vim.list_slice(lines, first, last)
end

function M.setup(opts)
  if configured then return end
  configured = true
  opts = opts or {}

  local editor = opts.editor_block or vim.env.REX_BLOCK
  local session = opts.session or editor
  local server = opts.server or vim.env.REX_SERVER
  local rex = { opts.rex or "rex", "--autostart=false" }
  if server and server ~= "" then vim.list_extend(rex, { "-S", server }) end

  local console
  local buffer_links = {}
  local pending = {}
  local restarting = false

  local function run(args, stdin, callback)
    local command = vim.list_extend(vim.deepcopy(rex), args)
    local done = vim.schedule_wrap(callback)
    local ok, err = pcall(vim.system, command, { text = true, stdin = stdin }, done)
    if not ok then done({ code = 1, stderr = tostring(err) }) end
  end

  local function process(block, callback)
    run({ "block", "call", "-s", session, "-b", block, "process" }, nil, function(result)
      callback(decode(result))
    end)
  end

  local function close_pane(block, callback)
    run({ "block", "close", "-s", session, block }, nil, callback)
  end

  local function dispatch()
    local request = pending[1]
    if not request then return end
    local target = request.target

    local function finish(err)
      if err then notify(err) end
      table.remove(pending, 1)
      dispatch()
    end

    local function submit()
      run({ "send", "-s", session, "-b", target.block, "--submit" }, request.code, function(result)
        finish(result.code ~= 0 and command_error(result) or nil)
      end)
    end

    process(target.block, function(info, err)
      if not info then return finish(err) end
      local foreground = info.foreground
      if is_r(foreground) then return submit() end
      if not target.remote or type(foreground) ~= "table" or foreground.name ~= "ssh" then
        return finish("The linked Rex pane is not running R.")
      end

      run({ "capture", "-s", session, "-b", target.block, "--trim" }, nil, function(result)
        if result.code ~= 0 then return finish(command_error(result)) end
        local prompt = vim.trim(result.stdout or ""):match("([^\n]*)$")
        if prompt == ssh_prompt then return submit() end
        finish('Wait for the remote R prompt. In remote R, set options(prompt = "Rex-R> ").')
      end)
    end)
  end

  local function send(buf, lines)
    local code = table.concat(lines, "\n")
    if vim.trim(code) == "" then return end
    if restarting then return notify("Wait for R to finish restarting.") end
    if not session then return notify("Start Neovim in Rex or configure the Rex session.") end
    local target = buffer_links[buf] or console
    if not target then return notify("Run :RRestart to open R, or :RLink to select a pane.") end
    pending[#pending + 1] = { target = target, code = code }
    if #pending == 1 then dispatch() end
  end

  local function start_r(anchor, directory, argv, callback)
    local args = {
      "split", "-s", session, "-b", anchor, "-c", directory, "--split=right", "--shell=none",
      "--label", "R Console", "--focus=false", "--json", "--",
      "/bin/sh", "-c", [[printf '\033[?12h\033[1 q'; exec "$@"]], "rex-r",
    }
    vim.list_extend(args, argv)
    run(args, nil, function(result)
      local created, err = decode(result)
      local block = created and created.block_ids and created.block_ids[1]
      if not block then return callback(nil, err or "Rex did not return the new pane ID.") end

      local deadline = vim.uv.hrtime() + 15e9
      local function wait_for_r(bootstrap)
        process(block, function(info, process_error)
          if info and is_r(info.foreground) then return callback(block) end
          if not info or type(info.last_exit) == "table" or vim.uv.hrtime() >= deadline then
            return close_pane(block, function()
              callback(nil, process_error or "The replacement R process did not start.")
            end)
          end
          if bootstrap and type(info.child) ~= "table" then
            -- An undisplayed terminal needs a size before Rex starts its child.
            run({ "block", "call", "-s", session, "-b", block, "resize", '{"columns":80,"rows":24}' },
              nil, function() wait_for_r(false) end)
          else
            vim.defer_fn(function() wait_for_r(false) end, 125)
          end
        end)
      end
      wait_for_r(true)
    end)
  end

  local function restart(buf, command)
    if restarting or #pending > 0 then return notify("Wait for the current R operation to finish.") end
    if not session then return notify("Start Neovim in Rex or configure the Rex session.") end
    local linked = buffer_links[buf]
    local previous = linked or console
    if previous and previous.remote and command == "" then
      return notify('Restart R in the SSH pane and set options(prompt = "Rex-R> ") again.')
    end

    local directory = vim.fn.getcwd()
    local launch = command ~= "" and command or (previous and previous.command)
    local argv
    if launch then
      local shell = vim.env.SHELL
      if not shell or vim.fn.executable(shell) ~= 1 then
        return notify("Set SHELL to the executable for your login shell.")
      end
      argv = { shell, "-l", "-i", "-c", launch }
    else
      local executable = vim.fn.exepath("R")
      if executable == "" then return notify("R was not found on Neovim's PATH.") end
      argv = { executable, "--no-save", "--no-restore", "--quiet" }
    end
    restarting = true

    local function finish(err)
      restarting = false
      if err then return notify(err) end
      local how = launch and "your login shell" or argv[1]
      notify("R launched from " .. directory .. " using " .. how, vim.log.levels.INFO)
    end

    local function replace(anchor, old)
      start_r(anchor, directory, argv, function(block, err)
        if not block then return finish(err) end
        local replacement = { block = block, command = launch, owned = true }
        if linked and vim.api.nvim_buf_is_valid(buf) then buffer_links[buf] = replacement end
        if not linked or (old and console and console.block == old) then console = replacement end
        if not old then return finish() end
        for linked_buf, target in pairs(buffer_links) do
          if target.block == old then buffer_links[linked_buf] = replacement end
        end
        close_pane(old, function(closed)
          finish(closed.code ~= 0 and ("R restarted. " .. command_error(closed)) or nil)
        end)
      end)
    end

    run({ "block", "ls", "-s", session, "--json" }, nil, function(result)
      local info, err = decode(result)
      if not info then return finish(err) end
      local current, anchor
      for _, block in ipairs(info.blocks) do
        if previous and block.block_id == previous.block then current = block end
        if block.block_id == editor and block.placement == "placed" then anchor = editor end
      end
      if current and current.placement == "placed" then anchor = current.block_id end
      if not anchor then return finish("No visible Rex editor or linked pane to split.") end
      if not current or previous.remote then return replace(anchor) end
      if previous.owned then return replace(anchor, previous.block) end

      process(previous.block, function(prior, process_error)
        if not prior then return finish(process_error) end
        -- A shell with R in its foreground belongs to the user.
        replace(anchor, is_r(prior.child) and previous.block or nil)
      end)
    end)
  end

  local function attach(buf)
    vim.api.nvim_buf_create_user_command(buf, "RLink", function(args)
      if restarting then return notify("Wait for R to finish restarting.") end
      if not args.args:match("^block:[%w%-]+$") then return notify("Pass the full Rex pane ID, starting with block:.") end
      buffer_links[buf] = { block = args.args, remote = args.bang }
    end, { nargs = 1, bang = true, desc = "Link this buffer to a Rex R pane (use ! for SSH)" })

    vim.api.nvim_buf_create_user_command(buf, "RRestart", function(args)
      restart(buf, args.args)
    end, { nargs = "?", desc = "Start fresh R in Neovim's cwd, optionally using a shell command" })

    vim.api.nvim_buf_create_user_command(buf, "RSend", function(args)
      send(buf, vim.api.nvim_buf_get_lines(buf, args.line1 - 1, args.line2, false))
    end, { range = true, desc = "Send the current line or range to Rex R" })

    if opts.mappings == false then return end
    vim.keymap.set("n", ",,", "<Cmd>RSend<CR>", { buffer = buf, desc = "Send line to Rex R" })
    vim.keymap.set("n", ",e", function() send(buf, paragraph(buf)) end,
      { buffer = buf, desc = "Send paragraph to Rex R" })
    vim.keymap.set("x", ",e", function()
      send(buf, vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), {
        type = vim.fn.mode(), exclusive = vim.o.selection == "exclusive",
      }))
    end, { buffer = buf, desc = "Send selection to Rex R" })
  end

  local group = vim.api.nvim_create_augroup("RexR", { clear = true })
  vim.api.nvim_create_autocmd("FileType", {
    group = group, pattern = "r", callback = function(event) attach(event.buf) end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group, callback = function(event) buffer_links[event.buf] = nil end,
  })
  if vim.bo.filetype == "r" then attach(vim.api.nvim_get_current_buf()) end
end

return M
