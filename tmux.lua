-- ~/.config/rex/tmux.lua
-- tmux 风格前缀快捷键绑定（ctrl+b 为前缀）

-- Prefix + Ctrl+b : 向终端透传 Ctrl+b
rex.bind("ctrl+b>ctrl+b", "pane.send_key", { key = "ctrl+b" })

-- Prefix + c / , / $ : 新建 Tab / 重命名 Tab / 重命名 Session
rex.bind("ctrl+b>c", "client.tab.new")
rex.bind("ctrl+b>,", "client.tab.rename")
rex.bind("ctrl+b>shift+4", "session.rename")

-- Prefix + " / % : 上下分屏 / 左右分屏
rex.bind("ctrl+b>shift+'", "pane.split", { direction = "down" })
rex.bind("ctrl+b>shift+5", "pane.split", { direction = "right" })

-- Prefix + x / z : 关闭面板 / 最大化面板
rex.bind("ctrl+b>x", "pane.close")
rex.bind("ctrl+b>z", "pane.zoom")

-- Prefix + 方向键 : 按方向切换面板
rex.bind("ctrl+b>left", "pane.focus", { direction = "left" })
rex.bind("ctrl+b>down", "pane.focus", { direction = "down" })
rex.bind("ctrl+b>up", "pane.focus", { direction = "up" })
rex.bind("ctrl+b>right", "pane.focus", { direction = "right" })

-- Prefix + o / ; : 切换到下一个 / 上一个面板
rex.bind("ctrl+b>o", "pane.focus_next")
rex.bind("ctrl+b>;", "pane.focus_previous")

-- Prefix + 空格 : 打开 Session 选择器；保留 App 原有的 Cmd+K
rex.bind("ctrl+b>space", "session.switch")

-- Prefix + 大写 Q : 关闭当前 Session，不占用 tmux 的小写 q
rex.bind("ctrl+b>shift+q", "session.close")
