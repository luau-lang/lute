--!strict
local json = require("@std/json")

export type Position = { line: number, character: number }
export type Range = { start: Position, ["end"]: Position }
export type Location = { uri: string, range: Range }
export type TextChange = { text: string, range: Range? }
export type RequestId = string | number
export type Request = { id: RequestId?, method: string, params: json.Value }
export type RpcError = { code: number, message: string }
export type Response = { jsonrpc: string, id: RequestId?, result: unknown?, error: RpcError? }
export type Reader = () -> string?
export type Writer = (string) -> ()
export type Diagnostic = {
	range: Range,
	message: string,
	severity: number,
	code: string,
	source: string,
}
export type PublishedDiagnostics = { uri: string, version: number?, diagnostics: { Diagnostic } }
export type DocumentSymbol = { name: string, kind: number, range: Range, selectionRange: Range }
export type CompletionItem = { label: string, kind: number, detail: string, deprecated: boolean }
export type Highlight = { range: Range, kind: number }
export type TextEdit = { range: Range, newText: string }
export type Parameter = { label: string }
export type Signature = { label: string, parameters: { Parameter }, activeParameter: number }

return {}
