--!strict
-- Number formatting for UI: 1234 -> "1,234", 1.5e6 -> "1.5M".

local SUFFIXES = { "K", "M", "B", "T", "Qa", "Qi" }

local Format = {}

function Format.commas(n: number): string
	local whole = tostring(math.floor(n))
	local formatted = whole:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	if formatted:sub(1, 1) == "," then
		formatted = formatted:sub(2)
	end
	return formatted
end

function Format.short(n: number): string
	if n < 100000 then
		return Format.commas(n)
	end
	local tier = math.min(math.floor(math.log10(n) / 3), #SUFFIXES)
	local scaled = n / 10 ^ (tier * 3)
	return string.format("%.1f%s", scaled, SUFFIXES[tier])
end

return table.freeze(Format)
