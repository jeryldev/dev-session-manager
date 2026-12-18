-- Optional Neovim 0.10+ integration with Snacks. See README for installation.
local function format_lane(row)
  local counts = type(row.ahead) == "number" and ("  +%d/-%d"):format(row.ahead, row.behind) or ""
  local reason = type(row.attention) == "string" and row.attention ~= row.agent and ("  " .. row.attention) or ""
  return ("%s  %s  %s  %s %s%s%s"):format(row.tab, row.label, row.branch, row.tool, row.agent, counts, reason)
end

vim.api.nvim_create_user_command("DevLanes", function(opts)
  local file = vim.api.nvim_buf_get_name(0)
  local cwd = vim.bo.buftype == "" and file ~= "" and vim.fs.dirname(file) or vim.fn.getcwd()
  local cmd = vim.deepcopy(vim.g.dev_lanes_cmd or { "dev" })
  if vim.fn.executable(cmd[1]) == 0 then
    return vim.notify("DevLanes could not find " .. cmd[1], vim.log.levels.ERROR)
  end
  vim.list_extend(cmd, { "agent", "status", "--json", "--lanes" })
  if opts.bang then
    table.insert(cmd, "--attention")
  end

  vim.system(cmd, { cwd = cwd, env = { DEV_GRID = "" }, text = true }, vim.schedule_wrap(function(result)
    if result.code ~= 0 then
      local message = vim.trim(result.stderr .. result.stdout):gsub("\27%[[%d;]*m", "")
      return vim.notify(message, vim.log.levels.ERROR)
    end
    local rows = {}
    for line in result.stdout:gmatch("[^\n]+") do
      local ok, row = pcall(vim.json.decode, line)
      if not ok or type(row) ~= "table" or not row.tool or not row.path then
        return vim.notify("DevLanes needs a dev version with agent status --lanes", vim.log.levels.ERROR)
      end
      table.insert(rows, row)
    end
    if #rows == 0 then
      return vim.notify(opts.bang and "No workspaces need attention" or "No workspaces in this grid")
    end
    vim.ui.select(rows, { prompt = "Workspace", format_item = format_lane }, function(row)
      if not row then
        return
      end
      if vim.fn.isdirectory(row.path) == 0 then
        return vim.notify("Missing workspace " .. row.path, vim.log.levels.WARN)
      end
      require("snacks").picker.files({ cwd = row.path })
    end)
  end))
end, { bang = true, desc = "Browse grid files (! for workspaces needing attention)" })
