-- ~/.config/rex/env.lua
-- 跨平台环境识别、依赖二进制探测与诊断信息收集模块

local M = {
  is_windows = (package.config:sub(1, 1) == "\\"),
  records    = {
    popups  = {},
    layouts = {},
  },
}

M.path_sep = M.is_windows and "\\" or "/"
M.home_dir = os.getenv("HOME") or os.getenv("USERPROFILE") or ""

local function file_exists(path)
  if not path or path == "" then
    return false
  end
  local f = io.open(path, "r")
  if not f then
    return false
  end
  -- Lua 5.1 (GopherLua) 下目录也可被 io.open 打开，read(1) 可区分普通文件与目录
  local ok, err = f:read(1)
  f:close()
  return ok ~= nil or err == nil
end

local function dirname(path)
  if not path or path == "" then
    return nil
  end
  local dir = path:match("^(.*)[/\\][^/\\]+$")
  if dir and dir ~= "" then
    return dir
  end
  return nil
end

local function detect_os_name()
  if M.is_windows then
    return "windows"
  end
  if file_exists("/System/Library/CoreServices/SystemVersion.plist") then
    return "macos"
  end
  return "linux"
end

local function detect_config_dir()
  local info = debug and debug.getinfo and debug.getinfo(1, "S")
  if info and info.source then
    local src = info.source:gsub("^@", "")
    if src:match("[/\\]env%.lua$") then
      local dir = dirname(src)
      if dir then
        return dir
      end
    end
  end

  local rex_cfg = os.getenv("REX_CONFIG")
  if rex_cfg and rex_cfg ~= "" then
    local dir = dirname(rex_cfg)
    if dir then
      return dir
    end
  end

  if M.is_windows then
    local appdata = os.getenv("APPDATA")
    if appdata and appdata ~= "" then
      return appdata .. "\\rex"
    end
    return M.home_dir .. "\\AppData\\Roaming\\rex"
  end

  local xdg = os.getenv("XDG_CONFIG_HOME")
  if xdg and xdg ~= "" then
    return xdg .. "/rex"
  end
  return M.home_dir .. "/.config/rex"
end

M.os_name    = detect_os_name()
M.config_dir = detect_config_dir()

function M.script_path(name)
  return M.config_dir .. M.path_sep .. "scripts" .. M.path_sep .. name
end

local cached_dirs = nil
local cached_bins = {}

local function get_search_dirs()
  if cached_dirs then
    return cached_dirs
  end

  local dirs = {}
  local seen = {}
  local sep = M.is_windows and ";" or ":"

  local function add_dir(d)
    if not d or d == "" then
      return
    end
    d = d:gsub("[/\\]+$", "")
    if d == "" then
      return
    end
    local key = M.is_windows and d:lower() or d
    if not seen[key] then
      seen[key] = true
      table.insert(dirs, d)
    end
  end

  local path_env = os.getenv("PATH") or ""
  for entry in path_env:gmatch("([^" .. sep .. "]+)") do
    add_dir(entry)
  end

  -- macOS 由 App 启动的 rex server 默认 PATH 仅含系统目录，补充常见工具安装路径
  if not M.is_windows then
    add_dir("/opt/homebrew/bin")
    add_dir("/opt/homebrew/sbin")
    add_dir("/usr/local/bin")
    add_dir("/home/linuxbrew/.linuxbrew/bin")
    if M.home_dir ~= "" then
      add_dir(M.home_dir .. "/.local/bin")
      add_dir(M.home_dir .. "/.cargo/bin")
    end
  end

  cached_dirs = dirs
  return dirs
end

local function get_pathext()
  local raw = os.getenv("PATHEXT") or ".COM;.EXE;.BAT;.CMD"
  local exts = {}
  for ext in raw:gmatch("([^;]+)") do
    if ext ~= "" then
      table.insert(exts, ext)
    end
  end
  return exts
end

function M.find_bin(name)
  if not name or name == "" then
    return nil
  end
  if cached_bins[name] ~= nil then
    return cached_bins[name] or nil
  end

  local found = nil
  if name:find("[/\\]") then
    if file_exists(name) then
      found = name
    end
  else
    local dirs = get_search_dirs()
    if M.is_windows then
      local has_ext = name:match("%.[^%.\\/]+$") ~= nil
      local exts = has_ext and { "" } or get_pathext()
      for _, dir in ipairs(dirs) do
        for _, ext in ipairs(exts) do
          local candidate = dir .. "\\" .. name .. ext
          if file_exists(candidate) then
            found = candidate
            break
          end
        end
        if found then
          break
        end
      end
    else
      for _, dir in ipairs(dirs) do
        local candidate = dir .. "/" .. name
        if file_exists(candidate) then
          found = candidate
          break
        end
      end
    end
  end

  cached_bins[name] = found or false
  return found
end

-- requires 支持字符串或候选列表，如 { { "python3", "python" }, "fzf", "fd" }
function M.has_bins(requires)
  local resolved = {}
  local missing = {}

  for _, req in ipairs(requires or {}) do
    if type(req) == "table" then
      local hit_name, hit_path = nil, nil
      for _, cand in ipairs(req) do
        local p = M.find_bin(cand)
        if p then
          hit_name, hit_path = cand, p
          break
        end
      end
      if hit_path then
        resolved[hit_name] = hit_path
      else
        table.insert(missing, table.concat(req, "/"))
      end
    elseif type(req) == "string" and req ~= "" then
      local p = M.find_bin(req)
      if p then
        resolved[req] = p
      else
        table.insert(missing, req)
      end
    end
  end

  return #missing == 0, resolved, missing
end

function M.python_bin()
  local candidates = M.is_windows and { "python", "python3" } or { "python3", "python" }
  for _, cand in ipairs(candidates) do
    if M.find_bin(cand) then
      return cand
    end
  end
  return nil
end

-- 运行期识别当前 Session 所在节点是否为 Windows（兼容跨机遥控场景）
function M.target_is_windows()
  local st, err = rex.call("server.status")
  if not err and st and st.listeners then
    for _, l in ipairs(st.listeners) do
      if l.transport == "named_pipe" then
        return true
      elseif l.transport == "unix" then
        return false
      end
    end
  end
  return M.is_windows
end

function M.record(group, entry)
  if not M.records[group] then
    M.records[group] = {}
  end
  table.insert(M.records[group], entry)
end

rex.action{
  name        = "env_check",
  title       = "Inspect Rex Environment",
  description = "查看当前识别的平台、配置目录与各浮窗/布局的依赖探测结果",
  category    = "Diagnostics",
  run         = function()
    return {
      os         = M.os_name,
      config_dir = M.config_dir,
      python     = M.python_bin(),
      popups     = M.records.popups,
      layouts    = M.records.layouts,
    }
  end,
}

return M
