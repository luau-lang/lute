--!strict
local json = require("@std/json")
local types = require("./types")

local protocol = {}

function protocol.fail(code: number, message: string): never
	error({ code = code, message = message } :: types.RpcError, 0)
end

function protocol.object(value: json.Value, name: string): json.Object
	local object = json.asObject(value)
	if not object then
		return protocol.fail(-32602, `{name} must be an object`)
	end
	return object
end

function protocol.array(value: json.Value, name: string): json.Array
	local array = json.asArray(value)
	if not array then
		return protocol.fail(-32602, `{name} must be an array`)
	end
	return array
end

function protocol.string(value: json.Value, name: string): string
	if type(value) ~= "string" then
		return protocol.fail(-32602, `{name} must be a string`)
	end
	return value
end

function protocol.integer(value: json.Value, name: string, minimum: number?): number
	if type(value) ~= "number" or value % 1 ~= 0 or value < (minimum or -2147483648) or value > 2147483647 then
		return protocol.fail(-32602, `{name} must be an integer`)
	end
	return value
end

function protocol.position(value: json.Value): types.Position
	local object = protocol.object(value, "position")
	return {
		line = protocol.integer(object.line, "position.line", 0),
		character = protocol.integer(object.character, "position.character", 0),
	}
end

function protocol.range(value: json.Value): types.Range
	local object = protocol.object(value, "range")
	return { start = protocol.position(object.start), ["end"] = protocol.position(object["end"]) }
end

function protocol.request(value: json.Value): types.Request
	local object = json.asObject(value)
	if not object or object.jsonrpc ~= "2.0" or type(object.method) ~= "string" then
		return protocol.fail(-32600, "Invalid JSON-RPC request")
	end
	local id = object.id
	if
		id ~= nil
		and type(id) ~= "string"
		and (type(id) ~= "number" or id % 1 ~= 0 or math.abs(id) > 9007199254740991)
	then
		return protocol.fail(-32600, "Invalid request id")
	end
	-- Validate params in the handler so invalid notification parameters never
	-- generate responses, and errors for requests retain their original id.
	return { id = id :: types.RequestId?, method = object.method, params = object.params }
end

function protocol.errorResponse(id: types.RequestId?, code: number, message: string): types.Response
	return { jsonrpc = "2.0", id = if id == nil then json.null else id, error = { code = code, message = message } }
end

function protocol.asError(value: unknown): types.RpcError
	if type(value) == "table" then
		local fields = value :: { code: unknown, message: unknown }
		if type(fields.code) == "number" and type(fields.message) == "string" then
			return { code = fields.code, message = fields.message }
		end
	end
	return { code = -32603, message = tostring(value) }
end

return table.freeze(protocol)
