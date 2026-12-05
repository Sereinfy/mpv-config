-- thumbfast.lua —— thumbfast 协议 <-> thumb_engine 桥接层
--
-- 背景：ModernZ / uosc 的缩略图只认 thumbfast 协议
--   * 请求：script-message-to thumbfast thumb <time> <x> <y>
--   * 清除：script-message-to thumbfast clear
--   * 状态：监听 thumbfast-info（JSON：width, height, disabled, available）
-- 而 thumb_engine 提供了自己的接口，需要一个名为 thumbfast 的脚本做转发。
--
-- 本桥接层按引擎作者文档实现：
--   https://github.com/hooke007/mpv_PlayKit/discussions/668
--   * 监听 thumb_engine-info 广播，转成 thumbfast-info 广播
--   * 用官方推荐的 thumbnail_gen / thumbnail_clr 发送请求
--   * 请求前检查 disabled；清除前检查 available（引擎已加载就必须清 overlay）
--
-- 安装：放入 portable_config/scripts/thumbfast.lua（替代原版 thumbfast，
--       原版请移到 scripts/.ignore/ 或删除）。

local mp = require("mp")
local utils = require("mp.utils")

-- 最近一次引擎状态；available 表示引擎已加载，与 disabled 分开判断
local info = {
	width     = 0,
	height    = 0,
	disabled  = true,
	available = false,
	data      = nil,  -- 上一次的完整 JSON，用于透传 socket / tnpath / overlay_id 等字段
}

local function broadcast_info()
	-- 原样保留引擎的额外字段（upstream thumbfast 也会广播 socket/overlay_id 等），
	-- 只把 UI 依赖的四个字段规范化后覆盖上去
	local payload = {}
	if type(info.data) == "table" then
		for key, value in pairs(info.data) do
			payload[key] = value
		end
	end
	payload.width     = info.width
	payload.height    = info.height
	payload.disabled  = info.disabled
	payload.available = info.available

	mp.commandv("script-message", "thumbfast-info", utils.format_json(payload))
end

-- 1) 接收引擎状态广播 -> 转成 UI 脚本期待的 thumbfast-info
mp.register_script_message("thumb_engine-info", function(json)
	-- 能收到广播就说明引擎已加载，overlay 需要被清理
	info.available = true

	local data = utils.parse_json(json)
	if type(data) ~= "table" then
		-- 官方示例：数据不可用即置为禁用，避免 UI 继续请求
		info.data = nil
		info.width, info.height, info.disabled = 0, 0, true
		broadcast_info()
		return
	end

	info.data = data
	info.width  = tonumber(data.width)  or 0
	info.height = tonumber(data.height) or 0
	-- 官方示例：width/height 缺失或为 0 即视为禁用
	info.disabled = data.disabled == true or info.width == 0 or info.height == 0

	broadcast_info()
end)

-- 2) 转交缩略图请求（引擎内部自带节流，可逐帧调用）
mp.register_script_message("thumb", function(time, x, y, script)
	if info.disabled then
		return
	end
	if script and script ~= "" then
		-- 自定义渲染：第 4 个参数为请求方脚本名，空坐标需原样保留
		mp.commandv("script-message-to", "thumb_engine", "thumbnail_gen", time, x, y, script)
	else
		-- 普通请求：坐标统一转成数字，避免非数字参数让引擎的算术运算报错
		mp.commandv("script-message-to", "thumb_engine", "thumbnail_gen",
			tonumber(time) or 0,
			tonumber(x) or 0,
			tonumber(y) or 0)
	end
end)

-- 3) 清除覆盖层（引擎已加载就要清，不能因为 disabled 跳过）
mp.register_script_message("clear", function()
	if not info.available then
		return
	end
	mp.commandv("script-message-to", "thumb_engine", "thumbnail_clr")
end)
