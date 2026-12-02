-- ~/.config/rex/init.lua
-- Rex 跨平台配置入口（macOS / Linux / Windows）

require("env")
require("tmux")
require("popup")
require("layout")

-- 可选的本机私有覆盖配置（已列入 .gitignore）
pcall(require, "local")
