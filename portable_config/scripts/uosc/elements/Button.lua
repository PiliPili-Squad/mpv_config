local Element = require('elements/Element')

---@alias ButtonProps {icon: string; on_click?: function; is_clickable?: boolean; anchor_id?: string; active?: boolean; badge?: string|number; foreground?: string; background?: string; tooltip?: string}

---@class Button : Element
local Button = class(Element)

---@param id string
---@param props ButtonProps
function Button:new(id, props) return Class.new(self, id, props) --[[@as Button]] end
---@param id string
---@param props ButtonProps
function Button:init(id, props)
	self.icon = props.icon
	self.active = props.active
	self.tooltip = props.tooltip
	self.badge = props.badge
	self.foreground = props.foreground or fg
	self.background = props.background or bg
	self.is_clickable = true
	---@type fun()|nil
	self.on_click = props.on_click
	Element.init(self, id, props)
end

function Button:on_coordinates() self.font_size = round((self.by - self.ay) * 0.7) end
function Button:handle_cursor_click()
	if not self.on_click or not self.is_clickable then return end
	-- We delay the callback to next tick, otherwise we are risking race
	-- conditions as we are in the middle of event dispatching.
	-- For example, handler might add a menu to the end of the element stack, and that
	-- than picks up this click event we are in right now, and instantly closes itself.
	mp.add_timeout(0.01, self.on_click)
end

function Button:render()
	local visibility = self:get_visibility()
	if visibility <= 0 then return end
	cursor:zone('primary_click', self, function() self:handle_cursor_click() end)

	local ass = assdraw.ass_new()
	local is_clickable = self.is_clickable and self.on_click ~= nil
	local is_hover = self.proximity_raw <= 0
	local foreground = self.active and self.background or self.foreground
	local background = self.active and self.foreground or self.background
	local background_opacity = self.active and 1 or config.opacity.controls

	if is_hover and is_clickable and background_opacity < 0.3 then background_opacity = 0.3 end

	-- Background
	if background_opacity > 0 then
		ass:rect(self.ax, self.ay, self.bx, self.by, {
			color = (self.active or not is_hover) and background or foreground,
			radius = state.radius,
			opacity = visibility * background_opacity,
		})
	end

	-- Tooltip on hover
	if is_hover and self.tooltip then ass:tooltip(self, self.tooltip) end

	local h, w = self.by - self.ay, self.bx - self.ax
	local cy = round(self.ay + h / 2)

	-- Wide pill mode (e.g. button:net_speed:3.2): icon + text side-by-side, zero overlap
	if self.badge and self.badge ~= '' and w >= h * 1.6 then
		local text = tostring(self.badge)
		local has_icon = self.icon and self.icon ~= ''
		local icon_size = has_icon and round(h * 0.62) or 0
		local gap = has_icon and round(h * 0.16) or 0
		local text_size = round(h * 0.54)
		local text_opts = {
			size = text_size,
			color = foreground,
			border = self.active and 0 or options.text_border * state.scale,
			border_color = background,
			opacity = visibility,
		}
		local txt_w = text_width(text, text_opts)
		local avail_w = math.max(10, w - icon_size - gap - 6)
		if txt_w > avail_w and txt_w > 0 then
			text_size = math.max(9, round(text_size * (avail_w / txt_w)))
			text_opts.size = text_size
			txt_w = text_width(text, text_opts)
		end
		local total_w = icon_size + gap + txt_w
		local start_x = self.ax + (w - total_w) / 2
		if has_icon then
			ass:icon(round(start_x + icon_size / 2), cy, icon_size, self.icon, {
				color = foreground,
				border = self.active and 0 or options.text_border * state.scale,
				border_color = background,
				opacity = visibility,
			})
		end
		ass:txt(round(start_x + icon_size + gap), cy, 4, text, text_opts)
		return ass
	end

	-- Badge
	local icon_clip
	if self.badge and self.badge ~= '' then
		local badge_font_size = self.font_size * 0.6
		local badge_opts = {size = badge_font_size, color = background, opacity = visibility}
		local badge_width = text_width(self.badge, badge_opts)
		local width, height = math.ceil(badge_width + (badge_font_size / 7) * 2), math.ceil(badge_font_size * 0.93)
		local bx, by = self.bx - 1, self.by - 1
		ass:rect(bx - width, by - height, bx, by, {
			color = foreground,
			radius = state.radius,
			opacity = visibility,
			border = self.active and 0 or 1,
			border_color = background,
		})
		ass:txt(bx - width / 2, by - height / 2, 5, self.badge, badge_opts)

		local clip_border = math.max(self.font_size / 20, 1)
		local clip_path = assdraw.ass_new()
		clip_path:round_rect_cw(
			math.floor((bx - width) - clip_border), math.floor((by - height) - clip_border), bx, by, 3
		)
		icon_clip = '\\iclip(' .. clip_path.scale .. ', ' .. clip_path.text .. ')'
	end

	-- Icon
	local x, y = round(self.ax + (self.bx - self.ax) / 2), round(self.ay + (self.by - self.ay) / 2)
	ass:icon(x, y, self.font_size, self.icon, {
		color = foreground,
		border = self.active and 0 or options.text_border * state.scale,
		border_color = background,
		opacity = visibility,
		clip = icon_clip,
	})

	return ass
end

return Button
