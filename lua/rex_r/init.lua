local M = {}
local configured = false

local function notify(message, level)
  vim.notify(message, level or vim.log.levels.WARN, { title = "Rex R" })
end

local function log_launch(message)
  -- :silent skips message history too. Disable prompts just for this entry.
  local messagesopt, more = vim.o.messagesopt, vim.o.more
  local options = vim.opt.messagesopt:get()
  options["hit-enter"], options.wait = nil, "0"
  vim.opt.messagesopt = options
  vim.o.more = false
  local ok, err = pcall(function()
    vim.api.nvim_echo({ { message } }, true, {})
    vim.cmd.redraw({ bang = true })
    vim.api.nvim_echo({ { "" } }, false, {})
  end)
  vim.o.more, vim.o.messagesopt = more, messagesopt
  if not ok then error(err) end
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

local shells = {
  sh = true, bash = true, zsh = true, fish = true, dash = true, ksh = true,
  csh = true, tcsh = true, nu = true, pwsh = true,
}

local function parent_shell(info)
  -- On macOS the terminal child can be login. Rex lists ancestors nearest first.
  local parent = type(info.ancestors) == "table" and info.ancestors[1] or info.child
  if type(parent) == "table" and shells[parent.name] and parent.pid then return parent end
end

local function terminal_panes(windows, editor)
  local panes = {}
  for tab, window in ipairs(windows) do
    local index = 0
    for _, layer in ipairs(window.layers or {}) do
      for _, block in ipairs(layer.blocks or {}) do
        index = index + 1
        if block.block_id ~= editor and block.creator_name == "com.superlogical.terminal" then
          local label = ("Tab %d (%s), pane %d (%s)"):format(tab, window.label, index, block.label)
          table.insert(panes, { id = block.block_id, label = label, host = block.host })
        end
      end
    end
  end
  return panes
end

-- Treat quoted strings, backtick names and comments as single tokens.
local literal = [=[\v\C"([^"\\]|\\.)*"?|'([^'\\]|\\.)*'?|`([^`\\]|\\.)*`?|#.*]=]
local token = literal .. [[|[a-zA-Z0-9_.\u0080-\U0010ffff]+]]
local access = { ["$"] = true, ["@"] = true, ["::"] = true, [":::"] = true }

local function cursor_object()
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2]
  local offset, object = 0, nil
  while offset <= col do
    local name, first, last = unpack(vim.fn.matchstrpos(line, token, offset))
    if first < 0 or first > col then return end
    local op = vim.trim(line:sub(offset + 1, first))
    if name:find("^[#'\"_]") or name:find("^%.?%d")
      or (name:sub(1, 1) == "`" and not name:match("^`.+`$")) then
      object = nil
    elseif access[op] then
      object = object and (object .. op .. name)
    elseif op:find("[$@]$") then
      -- An indexed value or a call is not a name. Never send its field alone.
      object = nil
    else
      object = name
    end
    if col < last then return object end
    offset = last
  end
end

local function expand_object(code)
  if not code:find("<object>", 1, true) then return code end
  local object = cursor_object()
  local missing = false
  local expanded = vim.fn.substitute(code, literal .. [[|\<object\>]], function(match)
    if match[1] ~= "<object>" then return match[1] end
    if not object then missing = true end
    return object or ""
  end, "g")
  if not missing then return expanded end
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
  opts = opts or {}
  if opts.command ~= nil and (type(opts.command) ~= "string" or vim.trim(opts.command) == "") then
    error("rex_r: command must be a nonempty shell command")
  end
  if opts.host ~= nil and (type(opts.host) ~= "string" or vim.trim(opts.host) == "") then
    error("rex_r: host must be a Rex host label or ID")
  end
  local mappings = type(opts.mappings) == "table" and opts.mappings or {}
  local prefix = mappings.prefix or ""
  local custom = mappings.custom or {}
  if type(prefix) ~= "string" or type(custom) ~= "table" or not vim.islist(custom) then
    error("rex_r: mappings.prefix must be a string and mappings.custom must be a list")
  end
  for i, entry in ipairs(custom) do
    if type(entry) ~= "table" or type(entry[1]) ~= "string" or entry[1] == ""
      or not (type(entry[2]) == "function" or (type(entry[2]) == "string" and vim.trim(entry[2]) ~= ""))
      or (entry.desc ~= nil and type(entry.desc) ~= "string") then
      error(("rex_r: mappings.custom[%d] needs { keys, R code or Lua function, desc = ... }"):format(i))
    end
  end
  if opts.on_attach ~= nil and type(opts.on_attach) ~= "function" then
    error("rex_r: on_attach must be a function")
  end
  configured = true

  local editor = opts.editor_block or vim.env.REX_BLOCK
  local session = opts.session or editor
  local server = opts.server or vim.env.REX_SERVER
  local rex = { opts.rex or "rex", "--autostart=false" }
  if server and server ~= "" then vim.list_extend(rex, { "-S", server }) end

  local console
  local consoles = {}
  local buffer_links = {}
  local linking = {}
  local attached = {}
  local pending = {}
  local launching = false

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

  local function submit(block, input, callback)
    run({ "send", "-s", session, "-b", block, "--submit" }, input, function(result)
      callback(result.code ~= 0 and command_error(result) or nil)
    end)
  end

  local function link(buf, id, ssh_only)
    if launching then return notify("Wait for R to finish starting or restarting.") end
    if linking[buf] then return notify("Finish choosing a Rex pane first.") end
    if not session then return notify("Start Neovim in Rex or configure the Rex session.") end
    local function select_pane(id, ssh, host)
      if ssh then
        buffer_links[buf] = { block = id, ssh = true }
      else
        consoles[id] = consoles[id] or { block = id, host = host }
        buffer_links[buf] = consoles[id]
      end
    end
    if id ~= "" then
      if not id:match("^block:[%w%-]+$") then return notify("Run :rexr link without an ID to choose a pane.") end
      if id == editor then return notify("Choose a pane other than this editor.") end
      return select_pane(id, ssh_only)
    end

    linking[buf] = true
    run({ "window", "ls", "-s", session, "--json" }, nil, function(result)
      local info, err = decode(result)
      if not linking[buf] then return end
      if not info then
        linking[buf] = nil
        return notify(err)
      end
      local panes, choices = terminal_panes(info.windows or {}, editor), {}

      local function choose(choice)
        if not linking[buf] then return end
        linking[buf] = nil
        if choice then select_pane(choice.id, choice.ssh, choice.host) end
      end

      -- Inspect one pane at a time so a large session doesn't spawn a burst of CLI processes.
      local function inspect(i)
        if not linking[buf] then return end
        local pane = panes[i]
        if not pane then
          if #choices == 0 then
            choose(nil)
            return notify(ssh_only and "No SSH panes found." or "No R console found. Run :rexr to open one.")
          end
          return vim.ui.select(choices, {
            prompt = "Choose a pane running R",
            format_item = function(item) return item.label end,
          }, choose)
        end
        process(pane.id, function(state)
          local fg = state and state.foreground
          pane.ssh = type(fg) == "table" and fg.name == "ssh"
          if pane.ssh or (not ssh_only and is_r(fg)) then
            pane.label = pane.label .. " — " .. fg.name
            table.insert(choices, pane)
          end
          inspect(i + 1)
        end)
      end
      inspect(1)
    end)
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

    process(target.block, function(info, err)
      if not info then return finish(err) end
      local foreground = info.foreground
      if target.ssh then
        if type(foreground) ~= "table" or foreground.name ~= "ssh" then
          return finish("The linked Rex pane is not running SSH.")
        end
      elseif not is_r(foreground) then
        return finish("The linked Rex pane is not running R.")
      end
      submit(target.block, request.code, finish)
    end)
  end

  local function send(buf, lines)
    local code = table.concat(lines, "\n")
    if vim.trim(code) == "" then return end
    if linking[buf] then return notify("Finish choosing a Rex pane first.") end
    if launching then return notify("Wait for R to finish starting or restarting.") end
    if not session then return notify("Start Neovim in Rex or configure the Rex session.") end
    local target = buffer_links[buf] or console
    if not target then return notify("Run :rexr to open R, or :rexr link to select a pane.") end
    pending[#pending + 1] = { target = target, code = code }
    if #pending == 1 then dispatch() end
  end

  local function wait_for(block, ready, failure, callback, bootstrap)
    local deadline = vim.uv.hrtime() + 15e9
    local function poll()
      process(block, function(info, err)
        if not info then return callback(err) end
        if ready(info.foreground) then return callback(nil, info.foreground) end
        if type(info.last_exit) == "table" or vim.uv.hrtime() >= deadline then
          return callback(failure)
        end
        if bootstrap and type(info.child) ~= "table" then
          -- An undisplayed terminal needs a size before Rex starts its child.
          bootstrap = false
          run({ "block", "call", "-s", session, "-b", block, "resize", '{"columns":80,"rows":24}' },
            nil, poll)
        else
          vim.defer_fn(poll, 125)
        end
      end)
    end
    poll()
  end

  local function restart_in_shell(block, shell, launch, callback)
    local function shell_ready(fg)
      return type(fg) == "table" and fg.pid == shell.pid and fg.name == shell.name
    end
    submit(block, 'base::quit(save = "no")', function(err)
      if err then return callback(err) end
      wait_for(block, shell_ready, "The original shell did not return. Check the linked pane.", function(wait_err)
        if wait_err then return callback(wait_err) end
        submit(block, launch, function(start_err)
          if start_err then return callback(start_err) end
          wait_for(block, is_r, "R did not start. Check the linked pane.", callback)
        end)
      end)
    end)
  end

  local function start_r(anchor, host, directory, launch, callback)
    local args = { "split", "-s", session, "-b", anchor, "--split=right", "--focus=false", "--json" }
    local label = "󰟔 R Console"
    local argv = { "R", "--no-save", "--no-restore", "--quiet" }
    if host then
      -- Keep the editor's session. Let Rex use the host's home and login environment.
      vim.list_extend(args, { "--host", host })
      label = label .. " @" .. host
      if launch then
        argv = { "/bin/sh", "-c", [[exec "${SHELL:-/bin/sh}" -l -i -c "$1"]], "rex-r", launch }
      end
    elseif launch then
      local shell = vim.env.SHELL
      if not shell or vim.fn.executable(shell) ~= 1 then
        return callback(nil, "Set SHELL to the executable for your login shell.")
      end
      argv = { shell, "-l", "-i", "-c", launch }
    else
      argv[1] = vim.fn.exepath("R")
      if argv[1] == "" then return callback(nil, "R was not found on Neovim's PATH.") end
    end
    local launched_command = launch or (vim.fn.shellescape(argv[1]) .. " " .. table.concat(argv, " ", 2))
    if not host then vim.list_extend(args, { "-c", directory, "--shell=none" }) end
    vim.list_extend(args, {
      "--label", label, "--",
      "/bin/sh", "-c", [[
        printf '\033[?12h\033[1 q'
        cwd=$(pwd -P)
        if [ -n "${HOME:-}" ]; then
          case "$cwd" in
            "$HOME" | "$HOME"/*) cwd="~${cwd#"$HOME"}" ;;
          esac
        fi
        printf '%s ❯ %s\n' "$cwd" "$1"
        shift
        exec "$@"
      ]],
      "rex-r", launched_command,
    })
    vim.list_extend(args, argv)
    run(args, nil, function(result)
      local created, err = decode(result)
      local block = created and created.block_ids and created.block_ids[1]
      if not block then return callback(nil, err or "Rex did not return the new pane ID.") end

      wait_for(block, is_r, "R did not start in the new split.", function(start_err)
        if not start_err then return callback(block, nil, launched_command) end
        close_pane(block, function() callback(nil, start_err .. "\nR command: " .. launched_command) end)
      end, true)
    end)
  end

  local function launch_console(buf, command, replace_existing)
    if launching or next(linking) or #pending > 0 then return notify("Wait for the current R operation to finish.") end
    if not session then return notify("Start Neovim in Rex or configure the Rex session.") end
    local linked = buffer_links[buf]
    local previous = linked or console
    local requested
    if command:sub(1, 1) == "@" then
      requested, command = command:match("^@(%S+)%s*(.*)$")
      if not requested then return notify("Use :rexr restart @host or :rexr restart @local.") end
    end
    if previous and previous.ssh and not requested then
      return notify(replace_existing and "Restart R in the SSH pane." or "Start R in the SSH pane.")
    end

    local directory = vim.fn.getcwd()
    local host = requested
    if not requested then
      if previous then host = previous.host else host = opts.host end
    elseif requested == "local" then
      host = nil
    end
    -- Never replay a console's shell command on a different host.
    local remembered = previous and previous.host == host and previous.command
    local launch = command ~= "" and command or remembered or opts.command
    -- An explicit destination opens a new split alongside a user-owned shell.
    local old = previous and (previous.owned or not requested) and previous.block
    launching = true

    local function finish(err, message)
      launching = false
      if err then return notify(err) end
      if message then log_launch(message) end
    end

    local function open_split(anchor, close_old)
      start_r(anchor, host, directory, launch, function(block, err, launched_command)
        if not block then return finish(err) end
        -- All links share the same object, even after its pane disappears.
        local target = old and previous or {}
        if old then consoles[old] = nil end
        target.block, target.host, target.command, target.owned = block, host, launch, true
        consoles[block] = target
        if not linked then
          console = target
        elseif buffer_links[buf] == linked then
          buffer_links[buf] = target
        end
        local message = host and ("R launched on " .. host) or ("R launched from " .. directory)
        message = message .. "\nR command: " .. launched_command
        if not close_old then return finish(nil, message) end
        close_pane(old, function(closed)
          if closed.code ~= 0 then
            return finish("R restarted. " .. command_error(closed) .. "\nR command: " .. launched_command)
          end
          finish(nil, message)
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
      if not old or not current then return open_split(anchor, false) end
      if replace_existing and previous.owned then return open_split(anchor, true) end
      if current.host and not previous.owned then
        host = current.host
      end

      process(old, function(prior, process_error)
        if not prior then return finish(process_error) end
        if not replace_existing then
          if is_r(prior.foreground) then
            finish()
            return notify("R is already running.", vim.log.levels.INFO)
          end
          return open_split(anchor, false)
        end
        if not is_r(prior.foreground) then return finish("The linked Rex pane is not running R.") end
        local known_launch = remembered and previous.host == host and previous.started_pid
          and previous.started_pid == prior.foreground.pid
        if command == "" and not known_launch then
          return finish("The launch command for this linked R process is unknown. Use :rexr restart <command>.")
        end
        if is_r(prior.child) then return open_split(anchor, true) end
        local shell = parent_shell(prior)
        if not shell then return finish("Could not identify R's parent shell. Restart R in the linked pane.") end
        restart_in_shell(old, shell, launch, function(start_err, foreground)
          if not start_err then
            previous.command, previous.host, previous.started_pid = launch, host, foreground.pid
          end
          finish(start_err, "R launched in the linked shell.\nR command: " .. launch)
        end)
      end)
    end)
  end

  local function send_expression(buf, expression)
    local code = expand_object(expression)
    if not code then return notify("Place the cursor on an R object name.") end
    send(buf, { code })
  end

  local description = "Rex R console commands"
  local function attach(buf)
    if attached[buf] then return end
    local bindings = { maps = {} }
    attached[buf] = bindings
    vim.api.nvim_buf_create_user_command(buf, "RexR", function(args)
      -- Keep expressions and launch commands intact, including quotes and pipes.
      local action, rest = args.args:match("^(%S+)%s*(.*)$")
      if args.range > 0 and action ~= "send" then return notify("Only :rexr send accepts a range.") end
      if not action then return launch_console(buf, "", false) end
      if action == "restart" then return launch_console(buf, rest, true) end
      if action == "link" or action == "link!" then return link(buf, vim.trim(rest), action == "link!") end
      if action ~= "send" then return notify("Use :rexr to start R, or :rexr send, :rexr restart, or :rexr link.") end
      if rest == "" then
        return send(buf, vim.api.nvim_buf_get_lines(buf, args.line1 - 1, args.line2, false))
      end
      if args.range > 0 then return notify("Choose either a line range or an R expression.") end
      send_expression(buf, rest)
    end, {
      nargs = "*", range = true, desc = description,
      complete = function(lead, line, pos)
        if not line:sub(1, pos):match("RexR%s+%S*$") then return {} end
        return vim.tbl_filter(function(name) return vim.startswith(name, lead) end,
          { "send", "restart", "link" })
      end,
    })

    -- Neovim requires uppercase user commands. Only expand in command position.
    local existing = vim.fn.maparg("rexr", "c", true, true)
    if not existing.lhs or existing.desc == description then
      bindings.abbrev = function()
        local prefix = vim.fn.getcmdline():sub(1, vim.fn.getcmdpos() - 1)
        if vim.fn.getcmdtype() == ":" and prefix:match("^%s*[%d%%.,$'<>+%-]*%s*rexr$") then
          return "RexR"
        end
        return "rexr"
      end
      vim.keymap.set("ca", "rexr", bindings.abbrev, { buffer = buf, expr = true, desc = description })
    end

    local function map(mode, keys, rhs, desc)
      if not keys or keys == "" then return end
      local lhs = prefix .. keys
      vim.keymap.set(mode, lhs, rhs, { buffer = buf, desc = desc })
      table.insert(bindings.maps, { mode = mode, lhs = lhs, rhs = rhs })
    end

    map("n", mappings.link, "<Cmd>RexR link<CR>", "Link R console")
    map("n", mappings.restart, "<Cmd>RexR restart<CR>", "Restart R console")
    map("n", mappings.line, "<Cmd>RexR send<CR>", "Send line to Rex R")
    map("n", mappings.paragraph, function() send(buf, paragraph(buf)) end, "Send paragraph to Rex R")
    map("x", mappings.selection, function()
      send(buf, vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), {
        type = vim.fn.mode(), exclusive = vim.o.selection == "exclusive",
      }))
    end, "Send selection to Rex R")

    for _, entry in ipairs(custom) do
      local keys, action = entry[1], entry[2]
      if type(action) == "function" then
        map("n", keys, action, entry.desc)
      else
        -- Pass R source directly so Neovim never interprets it as key notation.
        map("n", keys, function() send_expression(buf, action) end, entry.desc or action)
      end
    end
    if opts.on_attach then opts.on_attach(buf) end
  end

  local function detach(buf)
    local bindings = attached[buf]
    attached[buf], linking[buf] = nil, nil
    -- Another FileType handler may already have replaced a binding.
    local cmd = vim.api.nvim_buf_get_commands(buf, {}).RexR
    if cmd and (cmd.desc or cmd.definition) == description then
      vim.api.nvim_buf_del_user_command(buf, "RexR")
    end
    if bindings.abbrev and vim.fn.maparg("rexr", "c", true, true).callback == bindings.abbrev then
      vim.keymap.del("ca", "rexr", { buffer = buf })
    end
    for _, map in ipairs(bindings.maps) do
      local current = vim.fn.maparg(map.lhs, map.mode, false, true)
      if current.buffer == 1 and (current.callback or current.rhs) == map.rhs then
        vim.keymap.del(map.mode, map.lhs, { buffer = buf })
      end
    end
  end

  local group = vim.api.nvim_create_augroup("RexR", { clear = true })
  vim.api.nvim_create_autocmd("FileType", {
    group = group, callback = function(event)
      if event.match == "r" then
        attach(event.buf)
      elseif attached[event.buf] then
        detach(event.buf)
      end
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group, callback = function(event)
      attached[event.buf], buffer_links[event.buf], linking[event.buf] = nil, nil, nil
    end,
  })
  if vim.bo.filetype == "r" then attach(vim.api.nvim_get_current_buf()) end
end

return M
