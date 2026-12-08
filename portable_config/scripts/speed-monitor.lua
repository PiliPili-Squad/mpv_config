-- speed-monitor.lua
-- 独立于 uosc 控制栏的右下角无框透明网络流测速与缓冲监控
-- 样式：风格 A（全白克制、无背景无框、与 uosc 同款干净细描边、数值与单位分级），定位在右下角控制栏正上方右对齐
-- 显隐：严格跟随 uosc 底栏 proximity 显隐逻辑（仅光标靠近底部控制栏时同步浮现，画面中央/顶部晃动不孤立出现；缓存至片尾自动隐藏）
-- 交互：悬停速率在正上方显示深色详情 tooltip；单击速率或按快捷键（script-message toggle_net_speed）切换右下角深色 Sparkline 详情卡

local mp      = require("mp")
local assdraw = require("mp.assdraw")
local options = require("mp.options")

local opts = {
    refresh_interval   = 0.5,
    ema_alpha          = 0.35,
    complete_badge     = "已缓存",
    hide_when_complete = true,
    show_tooltip       = true,
    osd_duration       = 2,
    detail_toggle_mode = true,
    margin_right       = 14,
    bottom_gap         = 10,
    font_size          = 18,
    card_scale         = 1.35,
}
options.read_options(opts, "speed-monitor")

-- 读取 uosc.conf 关键底栏排版与动画参数（只读，零侵入）
local uosc_cfg = {
    timeline_size      = 40,
    timeline_border    = 1,
    controls_size      = 26,
    controls_margin    = 8,
    window_border_size = 1,
    text_border        = 1.2,
    animation_duration = 100,
    proximity_in       = 40,
    proximity_out      = 120,
    scale              = 1.0,
    scale_fullscreen   = 1.12,
    font               = "",
}
local has_uosc_conf = false
local uosc_detected = false

local function load_uosc_config()
    local path = mp.find_config_file("script-opts/uosc.conf")
    if not path then return end
    local f = io.open(path, "r")
    if not f then return end
    has_uosc_conf = true
    for line in f:lines() do
        local trimmed = line:match("^%s*(.-)%s*$")
        if trimmed ~= "" and trimmed:sub(1, 1) ~= "#" then
            local k, v = trimmed:match("^([%w_%-]+)%s*=%s*(.-)$")
            if k and v then
                if k == "font" then
                    uosc_cfg[k] = v
                elseif uosc_cfg[k] ~= nil then
                    local num = tonumber(v)
                    if num then uosc_cfg[k] = num end
                end
            end
        end
    end
    f:close()
end
load_uosc_config()

-- 采样与状态
local sample_timer       = nil
local seek_refresh_timer = nil
local smooth_bps         = nil
local zero_streak        = 0
local is_complete        = false
local last_stats         = nil

-- 右下角无框速率 + 悬停 tooltip 状态（z=1900：高于弹幕 z=0..1 与位图 z=1000，低于 uosc 菜单 z=2000）
local badge_overlay      = mp.create_osd_overlay("ass-events")
badge_overlay.z          = 1900
local badge_opacity      = 0
local mouse_hover        = false
local mouse_x, mouse_y   = -1, -1
local is_hovered         = false
local click_bound        = false
local hit_rect           = nil -- { x0, y0, x1, y1 }

-- Sparkline 折线详情卡状态
local HISTORY_MAX        = 60
local FADE_IN_SEC        = 0.12
local FADE_OUT_SEC       = 0.16
local history            = {}
local detail_overlay     = mp.create_osd_overlay("ass-events")
detail_overlay.z         = 1900
local detail_fade_timer  = nil
local detail_hide_timer  = nil
local detail_visible     = false
local detail_phase       = "hidden"
local detail_anim_start  = 0
local detail_last_stats  = nil

local render_badge
local render_detail_card
local show_detail_osd
local update_badge_visibility

local function ass_escape(s)
    return (tostring(s or ""):gsub("\\", "\\\\"):gsub("{", "\\{"):gsub("}", "\\}"))
end

local function mix_alpha(base_alpha, opacity)
    local op = math.max(0, math.min(1, opacity or 0))
    local a = math.floor(255 - (255 - base_alpha) * op + 0.5)
    if a < 0 then a = 0 elseif a > 255 then a = 255 end
    return string.format("%02X", a)
end

local function get_font_name()
    if uosc_cfg.font and uosc_cfg.font ~= "" then
        return uosc_cfg.font
    end
    local f = mp.get_property("osd-font", "")
    return (f and f ~= "") and f or "sans-serif"
end

local function is_network_stream()
    return mp.get_property_bool("demuxer-via-network", false)
        and not mp.get_property_bool("idle-active", true)
end

local function push_history(bps)
    local v = (type(bps) == "number" and bps == bps and bps > 0) and bps or 0
    history[#history + 1] = v
    if #history > HISTORY_MAX then
        table.remove(history, 1)
    end
end

local function format_speed_parts(bps)
    if not bps or bps <= 0 then
        return "0", "KB/s"
    end
    if bps >= 1024 * 1024 then
        return string.format("%.1f", bps / (1024 * 1024)), "MB/s"
    elseif bps >= 1024 then
        return string.format("%.0f", bps / 1024), "KB/s"
    else
        return string.format("%.0f", bps), "B/s"
    end
end

local function format_speed_full(bps)
    local n, u = format_speed_parts(bps)
    return n .. " " .. u
end

local function get_layout_metrics()
    local dims = mp.get_property_native("osd-dimensions")
    local res_w = (dims and dims.w and dims.w > 0) and dims.w or 1280
    local res_h = (dims and dims.h and dims.h > 0) and dims.h or 720
    local s = math.max(0.85, math.min(3.0, res_h / 720))

    local fullscreen = mp.get_property_bool("fullscreen", false)
    local maximized = mp.get_property_bool("window-maximized", false)
    local fullormaxed = fullscreen or maximized
    local hidpi = mp.get_property_number("display-hidpi-scale", 1) or 1

    -- 1:1 对齐 uosc/main.lua:458 的 state.scale 公式
    local uosc_active = uosc_detected or has_uosc_conf
    local uosc_scale = uosc_active
        and (hidpi * (fullormaxed and uosc_cfg.scale_fullscreen or uosc_cfg.scale))
        or (hidpi * s)
    uosc_scale = math.max(0.75, math.min(4.0, uosc_scale))

    local win_border = (uosc_active and not fullormaxed and uosc_cfg.window_border_size > 0)
        and math.floor(uosc_cfg.window_border_size * uosc_scale + 0.5)
        or 0

    -- 1:1 对齐 Timeline.lua:63 与 Controls.lua:325-326 计算底栏顶边 controls_ay
    local controls_ay
    if uosc_active then
        local timeline_h = math.floor(uosc_cfg.timeline_size * uosc_scale + 0.5)
            + math.floor(uosc_cfg.timeline_border * uosc_scale + 0.5)
        local controls_margin = math.floor(uosc_cfg.controls_margin * uosc_scale + 0.5)
        local controls_h = math.floor(uosc_cfg.controls_size * uosc_scale + 0.5)
        controls_ay = res_h - win_border - timeline_h - controls_margin - controls_h
    else
        -- 非 uosc（其他 OSC）时预留常规底栏安全高度
        controls_ay = res_h - math.floor(68 * uosc_scale + 0.5)
    end

    local right_margin = win_border + math.floor(opts.margin_right * uosc_scale + 0.5)
    local badge_bottom_y = controls_ay - math.floor(opts.bottom_gap * uosc_scale + 0.5)

    -- 1:1 对齐 uosc/elements/Element.lua:78-80：proximity_in / proximity_out 为原始像素，不乘 scale
    local prox_in = uosc_cfg.proximity_in
    local prox_out = uosc_cfg.proximity_out

    return {
        res_w          = res_w,
        res_h          = res_h,
        s              = s,
        uosc_scale     = uosc_scale,
        controls_ay    = controls_ay,
        right_margin   = right_margin,
        badge_bottom_y = badge_bottom_y,
        prox_in        = prox_in,
        prox_out       = prox_out,
    }
end

local function unbind_click()
    if click_bound then
        mp.remove_key_binding("speed_monitor_click")
        click_bound = false
    end
end

local function sync_click_binding()
    local hidden_by_complete = is_complete and opts.hide_when_complete
    local should_bind = is_hovered and badge_opacity > 0.15 and not hidden_by_complete and is_network_stream()
    if should_bind and not click_bound then
        mp.add_forced_key_binding("MBTN_LEFT", "speed_monitor_click", show_detail_osd)
        click_bound = true
    elseif not should_bind and click_bound then
        unbind_click()
    end
end

local function is_cached_to_eof(cache_state, raw_bps, paused_buf, cache_dur, time_pos, duration)
    if paused_buf or raw_bps > 0 then
        return false
    end
    if cache_state["eof-cached"] ~= true then
        return false
    end
    if duration > 0 and time_pos >= 0 then
        local remaining = math.max(0, duration - time_pos)
        local ranges = cache_state["seekable-ranges"]
        if type(ranges) == "table" and #ranges > 0 then
            local covered_to_eof = false
            for _, r in ipairs(ranges) do
                local rs = tonumber(r.start)
                local re = tonumber(r["end"])
                if rs and re and rs <= (time_pos + 1.5) and re >= (duration - 2.0) then
                    covered_to_eof = true
                    break
                end
            end
            if not covered_to_eof then
                return false
            end
        elseif remaining > 3 and cache_dur < (remaining - 2.5) then
            return false
        end
    end
    return true
end

local function read_stats()
    local cache_state = mp.get_property_native("demuxer-cache-state") or {}
    local fw_bytes    = tonumber(cache_state["fw-bytes"]) or 0
    local cache_dur   = mp.get_property_number("demuxer-cache-duration", 0) or 0
    local raw_bps     = mp.get_property_number("cache-speed", 0) or 0
    local paused_buf  = mp.get_property_bool("paused-for-cache", false)
    local buf_pct     = mp.get_property_number("cache-buffering-state", 100) or 100
    local time_pos    = mp.get_property_number("time-pos", -1) or -1
    local duration    = mp.get_property_number("duration", 0) or 0
    local clamped_bps = raw_bps > 0 and raw_bps or 0
    local eof_cached  = is_cached_to_eof(cache_state, clamped_bps, paused_buf, cache_dur, time_pos, duration)
    return {
        eof_cached = eof_cached,
        fw_mb      = fw_bytes / (1024 * 1024),
        cache_dur  = cache_dur,
        raw_bps    = clamped_bps,
        paused_buf = paused_buf,
        buf_pct    = buf_pct,
    }
end

local function estimate_text_width(text, font_size)
    local w = 0
    local i = 1
    local len = #text
    while i <= len do
        local b = text:byte(i)
        if b < 128 then
            if b == 32 then
                w = w + 0.28
            elseif b == 46 or b == 47 then
                w = w + 0.30
            else
                w = w + 0.52
            end
            i = i + 1
        elseif b < 224 then
            w = w + 0.60
            i = i + 2
        elseif b < 240 then
            w = w + 0.96
            i = i + 3
        else
            w = w + 1.00
            i = i + 4
        end
    end
    return w * font_size
end

local function clear_badge_overlay()
    hit_rect = nil
    is_hovered = false
    unbind_click()
    if badge_overlay then
        badge_overlay:remove()
    end
end

render_badge = function()
    local hidden_by_complete = is_complete and opts.hide_when_complete
    if badge_opacity <= 0.01 or hidden_by_complete or not is_network_stream() then
        clear_badge_overlay()
        return
    end

    local st = last_stats or read_stats()
    local m = get_layout_metrics()
    local us = m.uosc_scale
    local font = ass_escape(get_font_name())
    local num_str, unit_str
    if is_complete then
        num_str, unit_str = opts.complete_badge, ""
    else
        num_str, unit_str = format_speed_parts(smooth_bps or st.raw_bps)
    end

    local num_fs = opts.font_size * us
    local unit_fs = num_fs * 0.84
    local x_right = m.res_w - m.right_margin
    local y_bottom = m.badge_bottom_y

    local est_w = estimate_text_width(num_str, num_fs)
        + (unit_str ~= "" and estimate_text_width(" " .. unit_str, unit_fs) or 0)
    local est_h = math.ceil(num_fs * 1.25)
    local y_top = y_bottom - est_h
    local pad_hit = math.floor(6 * us + 0.5)
    hit_rect = {
        x0 = x_right - est_w - pad_hit,
        y0 = y_top - pad_hit,
        x1 = x_right + pad_hit,
        y1 = y_bottom + pad_hit,
    }

    -- 基于当前光标位置与最新 hit_rect 同步命中态
    if mouse_hover and badge_opacity > 0.15 and not hidden_by_complete then
        is_hovered = mouse_x >= hit_rect.x0 and mouse_x <= hit_rect.x1
            and mouse_y >= hit_rect.y0 and mouse_y <= hit_rect.y1
    else
        is_hovered = false
    end

    local a = assdraw.ass_new()
    -- 风格 A：与 uosc 100% 一致的干净锐利细描边（\blur0\shad0\bord = text_border * uosc_scale），底对齐贴控制栏上方
    local bord = string.format("%.2f", (uosc_cfg.text_border or 1.2) * us)

    a:new_event()
    if unit_str ~= "" then
        a:append(string.format(
            "{\\an3\\pos(%.1f,%.1f)\\q2\\fn%s\\fs%.1f\\b0\\bord%s\\shad0\\blur0\\1c&HFFFFFF&\\1a&H%s&\\3c&H000000&\\3a&H%s&}%s{\\fs%.1f\\1a&H%s&} %s",
            x_right, y_bottom, font, num_fs, bord,
            mix_alpha(0x06, badge_opacity),
            mix_alpha(0x00, badge_opacity),
            ass_escape(num_str),
            unit_fs,
            mix_alpha(0x28, badge_opacity),
            ass_escape(unit_str)
        ))
    else
        a:append(string.format(
            "{\\an3\\pos(%.1f,%.1f)\\q2\\fn%s\\fs%.1f\\b0\\bord%s\\shad0\\blur0\\1c&HFFFFFF&\\1a&H%s&\\3c&H000000&\\3a&H%s&}%s",
            x_right, y_bottom, font, unit_fs, bord,
            mix_alpha(0x18, badge_opacity),
            mix_alpha(0x00, badge_opacity),
            ass_escape(num_str)
        ))
    end

    -- 悬停时在速率正上方展示 uosc 同款深色紧凑详情 tooltip（详情卡未展开时）
    if opts.show_tooltip and is_hovered and not detail_visible then
        local tip_text
        if is_complete then
            tip_text = string.format("已缓存完成 · 已缓存 %.1f MB", st.fw_mb)
        else
            local status_str
            if st.paused_buf and st.buf_pct < 100 then
                status_str = string.format("缓冲 %d%%", math.floor(st.buf_pct + 0.5))
            else
                status_str = "缓存中"
            end
            tip_text = string.format(
                "%s · %s · 缓冲 %.0fs · %.1f MB",
                status_str, format_speed_full(smooth_bps or st.raw_bps), st.cache_dur, st.fw_mb
            )
        end
        local tip_fs = 16 * us
        local pad_x = math.floor(tip_fs * 0.55 + 0.5)
        local pad_y = math.floor(tip_fs * 0.28 + 0.5)
        local tip_w = math.ceil(estimate_text_width(tip_text, tip_fs)) + pad_x * 2
        local tip_h = math.ceil(tip_fs * 1.15) + pad_y * 2
        local tx1 = x_right
        local tx0 = tx1 - tip_w
        local ty1 = y_top - math.floor(8 * us + 0.5)
        local ty0 = ty1 - tip_h
        local radius = math.max(2, math.floor(4 * us + 0.5))

        a:new_event()
        a:append(string.format(
            "{\\an7\\pos(0,0)\\bord1\\shad0\\1c&H161414&\\1a&H%s&\\3c&HFEFBFF&\\3a&H%s&}",
            mix_alpha(0x1E, badge_opacity), mix_alpha(0xDF, badge_opacity)
        ))
        a:draw_start()
        a:round_rect_cw(tx0, ty0, tx1, ty1, radius)
        a:draw_stop()

        a:new_event()
        a:append(string.format(
            "{\\an5\\pos(%.1f,%.1f)\\q2\\fn%s\\fs%.1f\\b0\\bord0\\shad0\\1c&HFEFBFF&\\1a&H%s&}%s",
            (tx0 + tx1) / 2, (ty0 + ty1) / 2, font, tip_fs,
            mix_alpha(0x0A, badge_opacity), ass_escape(tip_text)
        ))
    end

    badge_overlay.res_x = m.res_w
    badge_overlay.res_y = m.res_h
    badge_overlay.data = a.text
    badge_overlay:update()
    sync_click_binding()
end

-- 1:1 对齐 uosc/elements/Element.lua:74-82 的底栏 proximity 实时可见度（0..1，无拖尾延迟）
local function compute_bottom_bar_visibility()
    if not is_network_stream() or (is_complete and opts.hide_when_complete) then
        return 0
    end
    if not mouse_hover or mouse_x < 0 or mouse_y < 0 then
        return 0
    end
    local m = get_layout_metrics()
    local dist = math.max(0, m.controls_ay - mouse_y)
    if dist <= m.prox_in then
        return 1
    end
    local range = m.prox_out - m.prox_in
    if dist >= m.prox_out or range <= 0 then
        return 0
    end
    return 1 - (dist - m.prox_in) / range
end

update_badge_visibility = function()
    local vis = compute_bottom_bar_visibility()
    badge_opacity = vis
    if badge_opacity <= 0.01 then
        badge_opacity = 0
        clear_badge_overlay()
    else
        render_badge()
    end
end

local function stop_detail_timers()
    if detail_fade_timer then
        detail_fade_timer:kill()
        detail_fade_timer = nil
    end
    if detail_hide_timer then
        detail_hide_timer:kill()
        detail_hide_timer = nil
    end
end

local function destroy_detail_card()
    stop_detail_timers()
    detail_visible = false
    detail_phase = "hidden"
    detail_last_stats = nil
    if detail_overlay then
        detail_overlay:remove()
    end
    if badge_opacity > 0.01 then
        render_badge()
    end
end

-- 沿用深色高对比度 Sparkline 折线详情卡，锚定在右下角速率正上方，统一按 uosc_scale 缩放
render_detail_card = function(opacity, st)
    st = st or detail_last_stats or read_stats()
    detail_last_stats = st

    local m = get_layout_metrics()
    local res_w, res_h = m.res_w, m.res_h
    local us = m.uosc_scale
    local cs = us * (tonumber(opts.card_scale) or 1.35)
    local font = ass_escape(get_font_name())

    local card_w   = math.floor(264 * cs + 0.5)
    local pad_x    = math.floor(15 * cs + 0.5)
    local pad_y    = math.floor(12 * cs + 0.5)
    local header_h = math.floor(24 * cs + 0.5)
    local chart_h  = math.floor(42 * cs + 0.5)
    local footer_h = math.floor(18 * cs + 0.5)
    local gap      = math.floor(8 * cs + 0.5)
    local card_h   = pad_y * 2 + header_h + gap + chart_h + gap + footer_h

    local x1 = res_w - m.right_margin
    local x0 = x1 - card_w
    local speed_line_h = math.ceil(opts.font_size * us * 1.25)
    local hidden_by_complete = is_complete and opts.hide_when_complete
    local y1 = (not hidden_by_complete)
        and (m.badge_bottom_y - speed_line_h - math.floor(10 * us + 0.5))
        or m.badge_bottom_y
    local y0 = y1 - card_h
    local radius = math.max(2, math.floor(4.5 * cs + 0.5))

    local cx0 = x0 + pad_x
    local cx1 = x1 - pad_x
    local chart_w = cx1 - cx0
    local cy0 = y0 + pad_y + header_h + gap
    local cy1 = cy0 + chart_h

    local a = assdraw.ass_new()

    -- 背景圆角卡片（#1C1B1F 底色 alpha 24 + 1px #FFFBFE 细边框 alpha DA）
    a:new_event()
    a:append(string.format(
        "{\\an7\\pos(0,0)\\bord1\\shad0\\1c&H1F1B1C&\\1a&H%s&\\3c&HFEFBFF&\\3a&H%s&}",
        mix_alpha(0x24, opacity), mix_alpha(0xDA, opacity)
    ))
    a:draw_start()
    a:round_rect_cw(x0, y0, x1, y1, radius)
    a:draw_stop()

    -- 折线图底基线
    a:new_event()
    a:append(string.format(
        "{\\an7\\pos(0,0)\\bord0\\shad0\\1c&HFEFBFF&\\1a&H%s&}",
        mix_alpha(0xE6, opacity)
    ))
    a:draw_start()
    a:rect_cw(cx0, cy1 - 0.5, cx1, cy1 + 0.5)
    a:draw_stop()

    -- 计算 30s Sparkline 顶点（Y 轴最大值 math.max(1024, peak) 防除零 NaN）
    local n = #history
    local peak = 0
    for i = 1, n do
        local v = history[i]
        if type(v) == "number" and v == v and v > peak then
            peak = v
        end
    end
    local max_bps = math.max(1024, peak)
    local usable_h = math.max(2, chart_h - 2)

    local pts = {}
    if n == 0 then
        pts[1] = { x = cx0, y = cy1 }
        pts[2] = { x = cx1, y = cy1 }
    elseif n == 1 then
        local py = cy1 - (history[1] / max_bps) * usable_h
        local seg_w = math.max(4, chart_w / (HISTORY_MAX - 1))
        pts[1] = { x = cx1 - seg_w, y = py }
        pts[2] = { x = cx1, y = py }
    else
        for i = 1, n do
            local slot = HISTORY_MAX - n + i
            local px = cx0 + ((slot - 1) / (HISTORY_MAX - 1)) * chart_w
            local py = cy1 - (history[i] / max_bps) * usable_h
            pts[i] = { x = px, y = py }
        end
    end

    -- 折线下方柔和半透明填充底面
    a:new_event()
    a:append(string.format(
        "{\\an7\\pos(0,0)\\bord0\\shad0\\1c&HFEFBFF&\\1a&H%s&}",
        mix_alpha(0xDC, opacity)
    ))
    a:draw_start()
    a:move_to(pts[1].x, cy1)
    for i = 1, #pts do
        a:line_to(pts[i].x, pts[i].y)
    end
    a:line_to(pts[#pts].x, cy1)
    a:draw_stop()

    -- 纯白 #FFFBFE 矢量折线（双边闭合带，规避 libass 自动封口弦线）
    local hw = math.max(0.7, 0.9 * cs)
    a:new_event()
    a:append(string.format(
        "{\\an7\\pos(0,0)\\bord0\\shad0\\1c&HFEFBFF&\\1a&H%s&}",
        mix_alpha(0x10, opacity)
    ))
    a:draw_start()
    a:move_to(pts[1].x, pts[1].y - hw)
    for i = 2, #pts do
        a:line_to(pts[i].x, pts[i].y - hw)
    end
    for i = #pts, 1, -1 do
        a:line_to(pts[i].x, pts[i].y + hw)
    end
    a:draw_stop()

    -- 顶部行：左粗体实时速率 + 右柔和状态字
    local speed_label = st.eof_cached and opts.complete_badge or format_speed_full(smooth_bps or st.raw_bps)
    local status_label
    if st.eof_cached then
        status_label = "已缓存至片尾"
    elseif st.paused_buf and st.buf_pct < 100 then
        status_label = string.format("缓冲 %d%%", math.floor(st.buf_pct + 0.5))
    else
        status_label = "缓存中"
    end

    a:new_event()
    a:append(string.format(
        "{\\an7\\pos(%.1f,%.1f)\\q2\\fn%s\\fs%.1f\\b1\\bord0\\shad0\\1c&HFEFBFF&\\1a&H%s&}%s",
        x0 + pad_x, y0 + pad_y, font, 17.5 * cs, mix_alpha(0x08, opacity), ass_escape(speed_label)
    ))

    a:new_event()
    a:append(string.format(
        "{\\an9\\pos(%.1f,%.1f)\\q2\\fn%s\\fs%.1f\\b0\\bord0\\shad0\\1c&HFEFBFF&\\1a&H%s&}%s",
        x1 - pad_x, y0 + pad_y + 2 * cs, font, 13 * cs, mix_alpha(0x5A, opacity), ass_escape(status_label)
    ))

    -- 底部行：剩余缓冲 + 已缓存
    local footer_text = string.format("剩余缓冲 %.0fs  ·  已缓存 %.1f MB", st.cache_dur, st.fw_mb)
    a:new_event()
    a:append(string.format(
        "{\\an7\\pos(%.1f,%.1f)\\q2\\fn%s\\fs%.1f\\b0\\bord0\\shad0\\1c&HFEFBFF&\\1a&H%s&}%s",
        x0 + pad_x, cy1 + gap, font, 12.5 * cs, mix_alpha(0x48, opacity), ass_escape(footer_text)
    ))

    detail_overlay.res_x = res_w
    detail_overlay.res_y = res_h
    detail_overlay.data = a.text
    detail_overlay:update()
end

local function start_fade_out()
    stop_detail_timers()
    if not detail_visible then return end
    detail_phase = "fade_out"
    detail_anim_start = mp.get_time()
    detail_fade_timer = mp.add_periodic_timer(0.016, function()
        local elapsed = mp.get_time() - detail_anim_start
        local t = elapsed / FADE_OUT_SEC
        if t >= 1 then
            destroy_detail_card()
            return
        end
        render_detail_card(1 - t, detail_last_stats)
    end)
end

show_detail_osd = function()
    if not is_network_stream() then
        destroy_detail_card()
        mp.osd_message("当前为本地媒体，无网络流监控", 1.5)
        return
    end
    if detail_visible then
        if detail_phase == "fade_out" then
            destroy_detail_card()
        else
            start_fade_out()
        end
        return
    end

    local st = read_stats()
    last_stats = st
    stop_detail_timers()
    detail_visible = true
    detail_phase = "fade_in"
    detail_anim_start = mp.get_time()
    detail_last_stats = st
    if badge_opacity > 0.01 then
        render_badge()
    end
    render_detail_card(0.05, st)

    detail_fade_timer = mp.add_periodic_timer(0.016, function()
        local elapsed = mp.get_time() - detail_anim_start
        local t = elapsed / FADE_IN_SEC
        if t >= 1 then
            if detail_fade_timer then
                detail_fade_timer:kill()
                detail_fade_timer = nil
            end
            detail_phase = "shown"
            render_detail_card(1, detail_last_stats)
            if not opts.detail_toggle_mode then
                detail_hide_timer = mp.add_timeout(opts.osd_duration, start_fade_out)
            end
            return
        end
        render_detail_card(t, detail_last_stats)
    end)
end

local function hide_all()
    if sample_timer then
        sample_timer:kill()
        sample_timer = nil
    end
    if seek_refresh_timer then
        seek_refresh_timer:kill()
        seek_refresh_timer = nil
    end
    destroy_detail_card()
    badge_opacity = 0
    history = {}
    smooth_bps = nil
    zero_streak = 0
    is_complete = false
    last_stats = nil
    clear_badge_overlay()
end

local function sample_and_update()
    if not is_network_stream() then
        hide_all()
        return
    end

    local st = read_stats()
    last_stats = st

    if st.eof_cached then
        local newly_complete = not is_complete
        is_complete = true
        smooth_bps = 0
        zero_streak = 0
        push_history(0)
        if newly_complete then
            update_badge_visibility()
        end
        if detail_visible and detail_phase == "shown" then
            detail_last_stats = st
            render_detail_card(1, st)
        end
        return
    end

    local left_complete = is_complete
    is_complete = false
    if st.raw_bps == 0 then
        zero_streak = zero_streak + 1
        if zero_streak >= 2 or not smooth_bps then
            smooth_bps = 0
        end
    else
        zero_streak = 0
        if not smooth_bps then
            smooth_bps = st.raw_bps
        else
            smooth_bps = opts.ema_alpha * st.raw_bps + (1 - opts.ema_alpha) * smooth_bps
        end
    end
    push_history(smooth_bps or 0)

    if left_complete then
        update_badge_visibility()
    elseif badge_opacity > 0.01 then
        render_badge()
    end

    if detail_visible and detail_phase == "shown" then
        detail_last_stats = st
        render_detail_card(1, st)
    end
end

local function start_monitoring()
    if not is_network_stream() then
        hide_all()
        return
    end
    destroy_detail_card()
    history = {}
    smooth_bps = nil
    zero_streak = 0
    is_complete = false
    last_stats = nil
    if sample_timer then sample_timer:kill() end
    if seek_refresh_timer then seek_refresh_timer:kill(); seek_refresh_timer = nil end
    sample_timer = mp.add_periodic_timer(opts.refresh_interval, sample_and_update)
    sample_and_update()
    update_badge_visibility()
end

local function on_seek_or_restart()
    if not is_network_stream() then return end
    if not sample_timer then
        start_monitoring()
        return
    end
    sample_and_update()
    if seek_refresh_timer then seek_refresh_timer:kill() end
    seek_refresh_timer = mp.add_timeout(0.35, function()
        seek_refresh_timer = nil
        if is_network_stream() then
            sample_and_update()
        end
    end)
end

mp.observe_property("mouse-pos", "native", function(_, pos)
    if not pos then return end
    mouse_x = tonumber(pos.x) or -1
    mouse_y = tonumber(pos.y) or -1
    mouse_hover = (pos.hover == true)

    if not is_network_stream() then
        return
    end

    if not mouse_hover then
        local had_hover = is_hovered
        is_hovered = false
        sync_click_binding()
        if had_hover or badge_opacity > 0.01 then
            update_badge_visibility()
        end
        return
    end

    local now_hovered = false
    local hidden_by_complete = is_complete and opts.hide_when_complete
    if hit_rect and badge_opacity > 0.15 and not hidden_by_complete then
        now_hovered = mouse_x >= hit_rect.x0 and mouse_x <= hit_rect.x1
            and mouse_y >= hit_rect.y0 and mouse_y <= hit_rect.y1
    end
    local hover_changed = (now_hovered ~= is_hovered)
    is_hovered = now_hovered
    sync_click_binding()

    update_badge_visibility()
    if hover_changed and badge_opacity > 0.01 then
        render_badge()
    end
end)

local function rerender_on_layout_change()
    if badge_opacity > 0.01 then
        render_badge()
    end
    if detail_visible and detail_phase == "shown" then
        render_detail_card(1, detail_last_stats)
    end
end

mp.observe_property("osd-dimensions", "native", rerender_on_layout_change)
mp.observe_property("fullscreen", "bool", rerender_on_layout_change)
mp.observe_property("window-maximized", "bool", rerender_on_layout_change)
mp.observe_property("display-hidpi-scale", "native", rerender_on_layout_change)

mp.register_script_message("uosc-version", function()
    uosc_detected = true
    rerender_on_layout_change()
end)
mp.register_script_message("toggle_net_speed", show_detail_osd)
mp.register_event("file-loaded", start_monitoring)
mp.register_event("end-file", hide_all)
mp.register_event("seek", on_seek_or_restart)
mp.register_event("playback-restart", on_seek_or_restart)

hide_all()
