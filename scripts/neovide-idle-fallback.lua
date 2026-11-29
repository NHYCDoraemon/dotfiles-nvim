-- neovide-idle-fallback.lua
--
-- 用途：在没有打「背景缓存」补丁的官方 Neovide 上降低空闲 CPU。
-- 官方版只要开着呼吸光标（g:neovide_cursor_smooth_blink），就会以显示器刷新率
-- 连续整窗重绘：120Hz Retina 窗口下实测 20-55% 单核。
--
-- 策略：呼吸只在"活跃"时开启；静止 N 秒后自动关闭（回到硬闪，空闲降到 <1%）。
-- 一旦有光标移动 / 输入，立刻恢复呼吸。运行时切换 vim.g 立即生效，无需重启。
--
-- 放到 lua/config/ 下并在 init.lua 里 require，或直接粘到你的 options 里。
-- 只在 Neovide 里生效；终端 nvim 无副作用。

if not vim.g.neovide then
  return
end

local IDLE_MS = 5000

local group = vim.api.nvim_create_augroup("NeovideIdleBlink", { clear = true })
local timer = vim.uv.new_timer()

local function sleep_blink()
  vim.g.neovide_cursor_smooth_blink = false
end

local function wake_blink()
  vim.g.neovide_cursor_smooth_blink = true
  timer:stop()
  timer:start(IDLE_MS, 0, vim.schedule_wrap(sleep_blink))
end

vim.api.nvim_create_autocmd(
  { "CursorMoved", "CursorMovedI", "InsertEnter", "InsertLeave", "TextChanged", "TextChangedI", "ModeChanged", "WinEnter" },
  { group = group, callback = wake_blink }
)

-- 启动时先给一次呼吸，静止后自然进入省电状态
wake_blink()
