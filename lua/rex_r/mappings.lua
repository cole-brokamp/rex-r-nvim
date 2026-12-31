local M = {}

local defaults = {
  start = "ss", link = "sl", restart = "sr", quit = "sq",
  line = ",", paragraph = "e", selection = "e",
  hover = "h", help = "H", print = "o", glimpse = "O",
  check = "dc", document = "dd", run_examples = "de", load_all = "dl",
  build_manual = "dm", build_readme = "dr", build_site = "ds", test = "dt",
  graphics_open = "gg", graphics_close = "gx",
}

local expressions = {
  { "check", "devtools::check()", "Check package" },
  { "document", "devtools::document()", "Document package" },
  { "run_examples", "devtools::run_examples()", "Run examples" },
  { "load_all", "devtools::load_all()", "Load all" },
  { "build_manual", "devtools::build_manual()", "Build manual" },
  { "build_readme", "devtools::build_readme()", "Build README" },
  { "build_site", "devtools::build_site()", "Build site" },
  { "test", "devtools::test()", "Test package" },
  { "graphics_open", "if (!names(grDevices::dev.cur()) %in% c('unigd', 'httpgd')) httpgd::hgd(); httpgd::hgd_browse()",
    "Open HTTP graphics viewer" },
  { "graphics_close", "httpgd::hgd_close()", "Close HTTP graphics device" },
  { "quit", "q()", "Quit R session" },
  { "help", "help(<object>, help_type = 'html')", "HTML help" },
  { "print", "print(<object>)", "Print object" },
  { "glimpse", "tibble::glimpse(<object>)", "Glimpse object" },
}

function M.resolve(opts)
  if opts == false then return { prefix = "", custom = {} } end
  opts = opts or {}
  local keys = vim.tbl_extend("keep", opts, { prefix = "<localleader>", custom = {} },
    opts.defaults == false and {} or defaults)
  if type(keys.prefix) ~= "string" or type(keys.custom) ~= "table" or not vim.islist(keys.custom) then
    error("rex_r: mappings.prefix must be a string and mappings.custom must be a list")
  end
  for name in pairs(defaults) do
    if keys[name] and type(keys[name]) ~= "string" then
      error("rex_r: mappings." .. name .. " must be a string or false")
    end
    -- A remap wins over the previous default for that Normal mode key.
    if name ~= "selection" and opts[name] then
      for other, suffix in pairs(defaults) do
        if other ~= "selection" and suffix == opts[name] and opts[other] == nil then keys[other] = nil end
      end
    end
  end
  for i, entry in ipairs(keys.custom) do
    if type(entry) ~= "table" or type(entry[1]) ~= "string" or entry[1] == ""
      or not (type(entry[2]) == "function" or (type(entry[2]) == "string" and vim.trim(entry[2]) ~= ""))
      or (entry.desc ~= nil and type(entry.desc) ~= "string") then
      error(("rex_r: mappings.custom[%d] needs { keys, R code or Lua function, desc = ... }"):format(i))
    end
  end
  return keys
end

function M.attach(buf, keys, is_r, actions)
  local maps, groups = {}, {}
  local function map(mode, suffix, rhs, desc)
    if not suffix or suffix == "" then return end
    local lhs = keys.prefix .. suffix
    -- Outside R, leave existing shortcuts alone, including global mappings.
    if not is_r and vim.fn.maparg(lhs, mode, false, true).lhs then return end
    vim.keymap.set(mode, lhs, rhs, { buffer = buf, desc = desc })
    table.insert(maps, { mode = mode, lhs = lhs, rhs = rhs })
    if #suffix > 1 then groups[suffix:sub(1, 1)] = true end
  end

  local function expression(suffix, code, desc)
    if not is_r and code:find("<object>", 1, true) then return end
    -- Pass source directly so Neovim never interprets it as key notation.
    map("n", suffix, function() actions.expression(code) end, desc or code)
  end

  if is_r then
    map("n", keys.start, "<Cmd>RexR<CR>", "Start R console")
    map("n", keys.link, "<Cmd>RexR link<CR>", "Link R console")
    map("n", keys.restart, "<Cmd>RexR restart<CR>", "Restart R console")
    map("n", keys.line, "<Cmd>RexR send<CR>", "Send line to Rex R")
    map("n", keys.paragraph, actions.paragraph, "Send paragraph to Rex R")
    map("x", keys.selection, actions.selection, "Send selection to Rex R")
    map("n", keys.hover, vim.lsp.buf.hover, "Hover")
  end

  local custom = {}
  for _, entry in ipairs(keys.custom) do
    local suffix, action = entry[1], entry[2]
    custom[suffix] = true
    if type(action) == "function" then
      if is_r then map("n", suffix, action, entry.desc) end
    else
      expression(suffix, action, entry.desc)
    end
  end
  for _, entry in ipairs(expressions) do
    local name, code, desc = unpack(entry)
    if not custom[keys[name]] and (is_r or name ~= "quit") then
      expression(keys[name], code, desc)
    end
  end

  if #maps > 0 and keys.prefix ~= "" and keys.which_key ~= false then
    local ok, wk = pcall(require, "which-key")
    if ok and wk.add then
      local spec = { buffer = buf, { keys.prefix, group = "R", icon = { cat = "filetype", name = "r" } } }
      for key, group in pairs({ d = "devtools", g = "graphics", s = "session" }) do
        if groups[key] then table.insert(spec, { keys.prefix .. key, group = group }) end
      end
      wk.add(spec)
    end
  end
  return maps
end

return M
