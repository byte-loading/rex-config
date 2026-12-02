-- ~/.config/rex/layout.lua
-- 工作区布局预设、无损重建与快捷键触发模块

local env   = require("env")
local popup = require("popup")

local TERMINAL_PLUGIN = "com.superlogical.terminal"
local TERMINAL_SHELL  = "com.superlogical.terminal.shell"

local M = {
  default_preset = nil,
  presets        = {},
  order          = {},
}

function M.shell_block(label, cwd, command, extra_opts)
  local opts = {
    cwd  = cwd,
    exit = { on_completion = true },
  }
  if command and #command > 0 then
    opts.command = command
  end
  if extra_opts then
    for k, v in pairs(extra_opts) do
      opts[k] = v
    end
  end
  return rex.layout.block{
    flavor  = TERMINAL_SHELL,
    label   = label,
    options = opts,
  }
end

-- 条件注册布局预设：仅当依赖工具在本机存在时启用
function M.register(name, spec)
  local ok, resolved, missing = env.has_bins(spec.requires or {})
  if not ok then
    env.record("layouts", {
      name    = name,
      title   = spec.title,
      enabled = false,
      missing = missing,
    })
    return false
  end

  if not M.presets[name] then
    table.insert(M.order, name)
  end
  M.presets[name] = spec
  if not M.default_preset then
    M.default_preset = name
  end

  env.record("layouts", {
    name     = name,
    title    = spec.title,
    enabled  = true,
    resolved = resolved,
  })
  return true
end

-- ============================================================================
-- 预设布局定义区（新增布局只需在此追加 M.register）
-- ============================================================================

-- 预设 1（默认）：左 75% agy + 右 25% lazygit
M.register("agy_lazygit", {
  title    = "75% agy + 25% lazygit",
  requires = { "agy", "lazygit" },
  build    = function(cwd)
    return rex.layout.horizontal(0.75,
      M.shell_block("agy", cwd, { "agy" }),
      M.shell_block("lazygit", cwd, { "lazygit" })
    )
  end,
})

-- 扩展示例（取消注释即可启用多布局，按 ctrl+b>l 会自动弹出选择菜单）：
-- M.register("agy_shell_git", {
--   title    = "70% agy + 右侧上下 (lazygit / shell)",
--   requires = { "agy", "lazygit" },
--   build    = function(cwd)
--     return rex.layout.horizontal(0.70,
--       M.shell_block("agy", cwd, { "agy" }),
--       rex.layout.vertical(0.60,
--         M.shell_block("lazygit", cwd, { "lazygit" }),
--         M.shell_block("shell", cwd)
--       )
--     )
--   end,
-- })

-- ============================================================================
-- 内部辅助函数
-- ============================================================================

local function get_preset(name)
  local key = (name and name ~= "") and name or M.default_preset
  local spec = key and M.presets[key]
  if not spec then
    error("未知或未启用的布局预设: " .. tostring(key), 0)
  end
  return key, spec
end

local function normalize_proc_name(s)
  if not s or s == "" then
    return nil
  end
  local base = s:match("([^/\\]+)$") or s
  base = base:lower()
  base = base:gsub("%.exe$", ""):gsub("%.cmd$", ""):gsub("%.bat$", "")
  return base
end

local function get_block_fg_name(session_id, block_id)
  local res, err = rex.call("block.method", {
    session_id = session_id,
    block_id   = block_id,
    method     = TERMINAL_PLUGIN .. ".process",
    args       = {},
  })
  if err or not res or not res.foreground then
    return nil
  end
  return normalize_proc_name(res.foreground.name or res.foreground.argv0)
end

local function resolve_target_window(view, target_window_id, target_block_id)
  if not view or not view.windows then
    return nil
  end
  if target_window_id and target_window_id ~= "" then
    for _, w in ipairs(view.windows) do
      if w.window_id == target_window_id then
        return w
      end
    end
  end
  if target_block_id and target_block_id ~= "" then
    for _, w in ipairs(view.windows) do
      for _, layer in ipairs(w.layers or {}) do
        if layer.kind == "tiled" then
          for _, b in ipairs(layer.blocks or {}) do
            if b.block_id == target_block_id then
              return w
            end
          end
        end
      end
    end
  end
  for _, w in ipairs(view.windows) do
    if w.window_id == view.active_window_id then
      return w
    end
  end
  return view.windows[1]
end

-- 原地重建当前 Tab 的布局（智能保留运行中的进程，不杀活跃会话）
local function rebuild_tab_layout(ctx, args)
  args = args or {}
  local sid = args.session_id or (ctx and ctx.session_id)
  if not sid then
    error("无法获取当前 session_id", 0)
  end

  local cwd = args.cwd or popup.get_pane_cwd(ctx)
  local preset_name, preset_spec = get_preset(args.preset)
  local tree = preset_spec.build(cwd)

  local view, err = rex.call("session.view", { session_id = sid })
  if err then
    error(err, 0)
  end

  local win = resolve_target_window(view, args.window_id, ctx and ctx.block_id)
  if not win then
    error("未找到目标 Tab 窗口", 0)
  end

  -- 二元分栏优先无损复用运行中的目标进程（如 agy / lazygit）
  if tree.split and tree.split.before and tree.split.before.block and tree.split.after and tree.split.after.block then
    local dir        = tree.split.direction or "horizontal"
    local ratio      = tree.split.ratio or 0.5
    local before_cmd = normalize_proc_name(
      tree.split.before.block.options and tree.split.before.block.options.command and tree.split.before.block.options.command[1]
    )
    local after_cmd  = normalize_proc_name(
      tree.split.after.block.options and tree.split.after.block.options.command and tree.split.after.block.options.command[1]
    )

    local tiled_blocks = {}
    for _, layer in ipairs(win.layers or {}) do
      if layer.kind == "tiled" then
        tiled_blocks = layer.blocks or {}
        break
      end
    end

    local alive_before = nil
    local alive_after  = nil
    local extra_blocks = {}

    for _, b in ipairs(tiled_blocks) do
      local fg = get_block_fg_name(sid, b.block_id)
      if before_cmd and not alive_before and fg == before_cmd then
        alive_before = b.block_id
      elseif after_cmd and not alive_after and fg == after_cmd then
        alive_after = b.block_id
      else
        table.insert(extra_blocks, b.block_id)
      end
    end

    if alive_before or alive_after then
      for _, bid in ipairs(extra_blocks) do
        rex.call("block.close", { session_id = sid, block_id = bid })
      end

      if alive_before and alive_after then
        rex.call("session.move_block", {
          session_id      = sid,
          block_id        = alive_after,
          anchor_block_id = alive_before,
          direction       = dir,
          side            = "after",
          ratio           = ratio,
        })
        rex.call("session.focus_block", { session_id = sid, block_id = alive_before })
      elseif alive_before then
        rex.call("session.new_split", {
          session_id = sid,
          anchor_id  = alive_before,
          direction  = dir,
          side       = "after",
          ratio      = ratio,
          layout     = tree.split.after,
          focus      = false,
        })
        rex.call("session.focus_block", { session_id = sid, block_id = alive_before })
      elseif alive_after then
        rex.call("session.new_split", {
          session_id = sid,
          anchor_id  = alive_after,
          direction  = dir,
          side       = "before",
          ratio      = ratio,
          layout     = tree.split.before,
          focus      = true,
        })
      end

      return { status = "rebuilt_in_place", preset = preset_name, window_id = win.window_id }
    end
  end

  -- 无运行中目标进程或为多层复合布局：保持原 Tab 名称与位置整体重建
  local created, create_err = rex.call("session.new_window", {
    session_id   = sid,
    window_label = win.label,
    focus        = true,
    layout       = tree,
  })
  if create_err then
    error(create_err, 0)
  end

  rex.call("session.move_window", {
    session_id       = sid,
    window_id        = created.window_id,
    before_window_id = win.window_id,
  })
  rex.call("session.close_window", {
    session_id = sid,
    window_id  = win.window_id,
  })

  return { status = "rebuilt_window", preset = preset_name, window_id = created.window_id }
end

-- ============================================================================
-- Actions 与快捷键绑定（仅当至少有一个可用布局时启用）
-- ============================================================================

function M.bind(key, preset_name)
  if #M.order == 0 then
    return false
  end
  if preset_name and not M.presets[preset_name] then
    return false
  end
  rex.bind(key, "layout_trigger", {
    preset = preset_name,
  })
  return true
end

if #M.order > 0 then
  rex.action{
    name        = "layout_rebuild",
    title       = "Rebuild Current Tab Layout",
    description = "将当前 Tab 重建为指定预设布局（若目标进程已在运行则无损恢复分栏与比例）",
    category    = "Layout",
    args        = {
      preset     = "string?",
      session_id = "string?",
      window_id  = "string?",
      cwd        = "string?",
    },
    run = rebuild_tab_layout,
  }

  rex.action{
    name        = "layout_trigger",
    title       = "Trigger or Pick Tab Layout",
    description = "触发当前 Tab 布局重建（单个预设直接执行，多个预设弹出原生选择器）",
    category    = "Layout",
    args        = {
      preset = "string?",
    },
    run = function(ctx, args)
      args = args or {}
      if (args.preset and args.preset ~= "") or #M.order <= 1 then
        return rebuild_tab_layout(ctx, { preset = args.preset })
      end

      local items = {}
      for _, name in ipairs(M.order) do
        local spec = M.presets[name]
        table.insert(items, {
          id       = name,
          title    = name,
          subtitle = spec.title or "",
        })
      end

      local picked, pick_err = rex.ui.pick({
        title = "选择布局",
        items = items,
      })
      if pick_err or not picked then
        return nil
      end

      local chosen = type(picked) == "table"
        and (picked.id or (picked.ids and picked.ids[1]))
        or picked
      if chosen and chosen ~= "" then
        return rebuild_tab_layout(ctx, { preset = chosen })
      end
      return nil
    end,
  }

  M.bind("ctrl+b>l")
end

return M
