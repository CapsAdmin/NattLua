local use_colors = not os.getenv("NO_COLOR")

if jit and jit.os == "Windows" then
	pcall(os.execute, "")

	if not os.getenv("ANSICON") and not os.getenv("ConEmuANSI") then
		use_colors = false
	end
end

local function wrap_color(code--[[#: string]])
	return function(text--[[#: string]])
		if use_colors then
			return string.format("\27[%sm%s\27[0m", code, text)
		else
			return text
		end
	end
end

local colors = {
	reset = wrap_color("0"),
	bold = wrap_color("1"),
	dim = wrap_color("2"),
	italic = wrap_color("3"),
	underline = wrap_color("4"),
	blink = wrap_color("5"),
	reverse = wrap_color("7"),
	-- Foreground colors
	black = wrap_color("30"),
	red = wrap_color("31"),
	green = wrap_color("32"),
	yellow = wrap_color("33"),
	blue = wrap_color("34"),
	magenta = wrap_color("35"),
	cyan = wrap_color("36"),
	white = wrap_color("37"),
	-- Background colors
	bg_black = wrap_color("40"),
	bg_red = wrap_color("41"),
	bg_green = wrap_color("42"),
	bg_yellow = wrap_color("43"),
	bg_blue = wrap_color("44"),
	bg_magenta = wrap_color("45"),
	bg_cyan = wrap_color("46"),
	bg_white = wrap_color("47"),
}

function colors.Disable()
	use_colors = false
end

function colors.set_enabled(b--[[#: boolean]])
	use_colors = b
end

colors.SetEnabled = colors.set_enabled

function colors.IsEnabled()
	return use_colors
end

return colors
