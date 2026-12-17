-- lute-lint-global-ignore(unused_variable)

local items = { 1, 2, 3 }
local index = 0

local function nextItem(): number?
	index += 1
	return items[index]
end

while local item = nextItem() do
	print(item)
end

while const item = nextItem() do
	print(item)
end

while local item: number? = nextItem() do
	print(item)
end
