-- ~/.config/rex/popup.lua
-- 居中浮窗 (Popup) 底层封装与条件快捷键绑定

local env = require("env")

local TERMINAL_PLUGIN = "com.superlogical.terminal"
local TERMINAL_SHELL  = "com.superlogical.terminal.shell"

local function decode_file_uri(uri)
  local p = uri:gsub("^file://[^/]*", "")
  p = p:gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end)
  -- file:///C:/Users/... 剥离前缀后会带前导 '/'
  if p:match("^/[A-Za-z]:") then
    p = p:sub(2)
  end
  return p
end

-- 获取当前聚焦终端的工作目录与目标端家目录
local function get_pane_context(ctx)
  if not ctx or not ctx.block_id then
    return env.home_dir, env.home_dir
  end

  local proc = rex.block.call(TERMINAL_PLUGIN, "process", { block_id = ctx.block_id })
  local proc_home = (proc and proc.home and proc.home ~= "") and proc.home or env.home_dir

  if proc then
    if proc.foreground and proc.foreground.cwd and proc.foreground.cwd ~= "" then
      return proc.foreground.cwd, proc_home
    end
    if proc.ancestors then
      for _, anc in ipairs(proc.ancestors) do
        if anc.cwd and anc.cwd ~= "" then
          return anc.cwd, proc_home
        end
      end
    end
    if proc.child and proc.child.cwd and proc.child.cwd ~= "" then
      return proc.child.cwd, proc_home
    end
  end

  local pwd_res = rex.block.call(TERMINAL_PLUGIN, "pwd", { block_id = ctx.block_id })
  if pwd_res and pwd_res.pwd and pwd_res.pwd ~= "" then
    local p = decode_file_uri(pwd_res.pwd)
    if p ~= "" then
      return p, proc_home
    end
  end

  return proc_home, proc_home
end

local function get_pane_cwd(ctx)
  local cwd = get_pane_context(ctx)
  return cwd
end

local function is_same_host(target_win, proc_home)
  if target_win ~= env.is_windows then
    return false
  end
  if not proc_home or proc_home == "" or env.home_dir == "" then
    return true
  end
  if env.is_windows then
    return proc_home:lower() == env.home_dir:lower()
  end
  return proc_home == env.home_dir
end

local function resolve_script_command(script_name, script_args, target_win, proc_home)
  local script_path
  local py

  if is_same_host(target_win, proc_home) then
    script_path = env.script_path(script_name)
    py = env.python_bin() or (target_win and "python" or "python3")
  elseif target_win then
    local home = (proc_home and proc_home ~= "") and proc_home or ""
    script_path = home .. "\\AppData\\Roaming\\rex\\scripts\\" .. script_name
    py = "python"
  else
    local home = (proc_home and proc_home ~= "") and proc_home or ""
    script_path = home .. "/.config/rex/scripts/" .. script_name
    py = "python3"
  end

  local cmd = { py, script_path }
  for _, a in ipairs(script_args or {}) do
    table.insert(cmd, a)
  end
  return cmd
end

rex.action{
  name        = "popup_run",
  title       = "Open Popup Terminal",
  description = "在居中浮窗中运行指定命令，退出后自动关闭浮窗",
  category    = "Popup",
  args        = {
    command         = "array?",
    windows_command = "array?",
    script          = "string?",
    script_args     = "array?",
    label           = "string?",
    use_cwd         = "boolean?",
    width           = "number?",
    height          = "number?",
  },
  run = function(ctx, args)
    local w = args.width or 0.8
    local h = args.height or 0.8
    local x = (1.0 - w) / 2.0
    local y = (1.0 - h) / 2.0

    local opts = {
      exit = {
        on_completion = true,
      },
    }

    local cwd, proc_home = get_pane_context(ctx)
    if args.use_cwd ~= false and cwd and cwd ~= "" then
      opts.cwd = cwd
    end

    local target_win = env.target_is_windows()
    if args.script and args.script ~= "" then
      opts.command = resolve_script_command(args.script, args.script_args, target_win, proc_home)
    else
      local cmd = (target_win and args.windows_command and #args.windows_command > 0)
        and args.windows_command
        or args.command
      if cmd and #cmd > 0 then
        opts.command = cmd
      end
    end

    local label = args.label or (opts.command and opts.command[1]) or "popup"
    local res, err = rex.session.new_layer{
      bounds = { x, y, w, h },
      focus  = true,
      layout = rex.layout.block{
        flavor  = TERMINAL_SHELL,
        label   = label,
        options = opts,
      },
    }
    if err ~= nil then
      error(err, 0)
    end
    return res
  end,
}

local M = {
  get_pane_cwd     = get_pane_cwd,
  get_pane_context = get_pane_context,
}

-- 条件绑定浮窗快捷键：仅当当前环境满足全部依赖应用时才启用
function M.bind(key, spec)
  spec = spec or {}
  local active_cmd = (env.is_windows and spec.windows_command) or spec.command
  local label = spec.label or (active_cmd and active_cmd[1]) or spec.script or "popup"

  local requires = spec.requires
  if not requires then
    if spec.script then
      requires = { { "python3", "python" } }
    elseif active_cmd and active_cmd[1] then
      requires = { active_cmd[1] }
    else
      requires = {}
    end
  end

  local ok, resolved, missing = env.has_bins(requires)
  if not ok then
    env.record("popups", {
      key     = key,
      label   = label,
      enabled = false,
      missing = missing,
    })
    return false
  end

  local use_cwd = spec.use_cwd
  if use_cwd == nil then
    use_cwd = true
  end

  rex.bind(key, "popup_run", {
    command         = spec.command,
    windows_command = spec.windows_command,
    script          = spec.script,
    script_args     = spec.script_args,
    label           = label,
    use_cwd         = use_cwd,
    width           = spec.width,
    height          = spec.height,
  })

  env.record("popups", {
    key      = key,
    label    = label,
    enabled  = true,
    resolved = resolved,
  })
  return true
end

-- ============================================================================
-- 浮窗快捷键声明（按依赖应用自动探测启用）
-- ============================================================================

M.bind("ctrl+b>t", { command = { "tmx" }, label = "tmx" })
M.bind("ctrl+b>g", { command = { "lazygit" }, label = "lazygit" })
M.bind("ctrl+b>v", { command = { "nvim" }, label = "nvim" })
M.bind("ctrl+b>b", {
  command         = { "btop" },
  windows_command = { "btop4win" },
  label           = "btop",
  use_cwd         = false,
})
M.bind("ctrl+b>y", {
  script      = "fzf-copy.py",
  script_args = { "-ag" },
  label       = "fzf-copy",
  requires    = { { "python3", "python" }, "fzf", "fd" },
})
M.bind("ctrl+b>shift+y", { command = { "yazi" }, label = "yazi" })

return M
