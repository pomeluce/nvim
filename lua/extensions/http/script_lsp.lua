local env = require('extensions.http.env')
local runtime = require('extensions.http.runtime')
local spec = require('extensions.http.spec')

-- NOTE: 兼容 Neovim 0.12 (vim.uri_* 在 0.13 弃用, 0.15 移除); 全面升级至 0.13+ 后可直接改用 vim.uri.*
---@diagnostic disable: deprecated
local uri_from_fname = vim.uri and vim.uri.from_fname or vim.uri_from_fname
local uri_to_fname = vim.uri and vim.uri.to_fname or vim.uri_to_fname
---@diagnostic enable: deprecated

---@class HttpScriptLsp.Member
---@field name string
---@field kind integer LSP CompletionItemKind
---@field type? string
---@field returns? string
---@field sig? string
---@field params? string[]
---@field snippet? string
---@field doc string
---@field post_only? boolean

---@class HttpScriptLsp.LocalVar
---@field name string
---@field row integer 0-indexed buffer row
---@field col integer 0-indexed start col
---@field end_col integer 0-indexed end col
---@field decl_line string
---@field inferred_type? string

---@class HttpScriptLsp.ChainSegment
---@field name string
---@field is_call boolean
---@field col integer 0-indexed
---@field end_col integer 0-indexed

---@class HttpScriptLsp.StringArgContext
---@field call_kind 'env_get'|'global_get'|'global_clear'|'req_var_get'|'req_var_clear'|'res_header'|'req_header'
---@field quote_start_col integer 0-indexed char after quote
---@field quote_end_col integer 0-indexed char before closing quote
---@field text_before string
---@field full_text string

local M = {}

local KIND = {
  Method = 2,
  Function = 3,
  Variable = 6,
  Class = 7,
  Module = 9,
  Property = 10,
  Keyword = 14,
}

---@type table<string, boolean>
local STRICT_TYPES = {
  HttpClient = true,
  Variables = true,
  HttpRequest = true,
  RequestUrl = true,
  RequestBody = true,
  RequestHeaders = true,
  RequestHeader = true,
  RequestEnvironment = true,
  HttpResponse = true,
  ContentType = true,
  ResponseHeaders = true,
  HttpCrypto = true,
  HttpHmac = true,
  HashBuilder = true,
  HmacBuilder = true,
  Digest = true,
}

---@type table<string, HttpScriptLsp.Member[]>
local TYPE_MEMBERS = {
  HttpClient = {
    {
      name = 'global',
      kind = KIND.Property,
      type = 'Variables',
      doc = 'Persistent session global variable store shared across requests.',
    },
    {
      name = 'test',
      kind = KIND.Method,
      returns = 'void',
      sig = 'test(testName: string, func: () => void): void',
      params = { 'testName: string', 'func: () => void' },
      snippet = "test('${1:test name}', function() {\n\t${0}\n});",
      doc = 'Registers and executes a named test case block.',
    },
    {
      name = 'assert',
      kind = KIND.Method,
      returns = 'void',
      sig = 'assert(condition: boolean, message?: string): void',
      params = { 'condition: boolean', 'message?: string' },
      snippet = "assert(${1:condition}, '${2:Assertion failed}');",
      doc = 'Throws an Error with optional message when condition is falsy.',
    },
    {
      name = 'log',
      kind = KIND.Method,
      returns = 'void',
      sig = 'log(...args: any[]): void',
      params = { '...args: any[]' },
      snippet = 'log(${1:value});',
      doc = 'Logs values to the HTTP Scripts output tab.',
    },
    {
      name = 'exit',
      kind = KIND.Method,
      returns = 'never',
      sig = 'exit(): never',
      params = {},
      snippet = 'exit();',
      doc = 'Aborts execution of remaining scripts (and skips sending HTTP request if called in pre-script).',
    },
  },
  Variables = {
    {
      name = 'set',
      kind = KIND.Method,
      returns = 'void',
      sig = 'set(varName: string, varValue: any): void',
      params = { 'varName: string', 'varValue: any' },
      snippet = "set('${1:varName}', ${2:value});",
      doc = 'Assigns a variable value usable in subsequent template substitutions (`{{varName}}`).',
    },
    {
      name = 'get',
      kind = KIND.Method,
      returns = 'any',
      sig = 'get(varName: string): any',
      params = { 'varName: string' },
      snippet = "get('${1:varName}')",
      doc = 'Retrieves the stored variable value, or `undefined` if unset.',
    },
    {
      name = 'isEmpty',
      kind = KIND.Method,
      returns = 'boolean',
      sig = 'isEmpty(): boolean',
      params = {},
      snippet = 'isEmpty()',
      doc = 'Returns `true` if no variables are currently stored in this scope.',
    },
    {
      name = 'clear',
      kind = KIND.Method,
      returns = 'void',
      sig = 'clear(varName: string): void',
      params = { 'varName: string' },
      snippet = "clear('${1:varName}');",
      doc = 'Removes a single variable by name.',
    },
    {
      name = 'clearAll',
      kind = KIND.Method,
      returns = 'void',
      sig = 'clearAll(): void',
      params = {},
      snippet = 'clearAll();',
      doc = 'Removes all variables in this scope.',
    },
  },
  HttpRequest = {
    { name = 'method', kind = KIND.Property, type = 'string', doc = 'HTTP request method (e.g. `"GET"`, `"POST"`).' },
    { name = 'url', kind = KIND.Property, type = 'RequestUrl', doc = 'Accessor for raw and substituted request URL.' },
    { name = 'headers', kind = KIND.Property, type = 'RequestHeaders', doc = 'Collection of outgoing request headers.' },
    { name = 'body', kind = KIND.Property, type = 'RequestBody', doc = 'Accessor for raw and substituted request body.' },
    { name = 'environment', kind = KIND.Property, type = 'RequestEnvironment', doc = 'Read-only accessor for active IntelliJ / `.env` environment variables.' },
    { name = 'variables', kind = KIND.Property, type = 'Variables', doc = 'Per-request variable store (`{{var}}` scoped to the current request).' },
    {
      name = 'iteration',
      kind = KIND.Method,
      returns = 'number',
      sig = 'iteration(): number',
      params = {},
      snippet = 'iteration()',
      doc = 'Returns the 0-based execution iteration index.',
    },
  },
  RequestUrl = {
    {
      name = 'getRaw',
      kind = KIND.Method,
      returns = 'string',
      sig = 'getRaw(): string',
      params = {},
      snippet = 'getRaw()',
      doc = 'Returns the raw URL before template variable substitution.',
    },
    {
      name = 'tryGetSubstituted',
      kind = KIND.Method,
      returns = 'string',
      sig = 'tryGetSubstituted(): string',
      params = {},
      snippet = 'tryGetSubstituted()',
      doc = 'Returns the substituted request URL when available.',
    },
  },
  RequestBody = {
    {
      name = 'getRaw',
      kind = KIND.Method,
      returns = 'string',
      sig = 'getRaw(): string',
      params = {},
      snippet = 'getRaw()',
      doc = 'Returns the raw body text before variable substitution.',
    },
    {
      name = 'tryGetSubstituted',
      kind = KIND.Method,
      returns = 'string',
      sig = 'tryGetSubstituted(): string',
      params = {},
      snippet = 'tryGetSubstituted()',
      doc = 'Returns the substituted request body text when available.',
    },
  },
  RequestHeaders = {
    {
      name = 'findByName',
      kind = KIND.Method,
      returns = 'RequestHeader',
      sig = 'findByName(headerName: string): RequestHeader | null',
      params = { 'headerName: string' },
      snippet = "findByName('${1:Header-Name}')",
      doc = 'Finds the first request header matching `headerName` (case-insensitive).',
    },
    {
      name = 'all',
      kind = KIND.Method,
      returns = 'Array',
      sig = 'all(): RequestHeader[]',
      params = {},
      snippet = 'all()',
      doc = 'Returns all outgoing request headers.',
    },
  },
  RequestHeader = {
    { name = 'name', kind = KIND.Property, type = 'string', doc = 'Header name.' },
    { name = 'value', kind = KIND.Property, type = 'string', doc = 'Header value.' },
    {
      name = 'getRawValue',
      kind = KIND.Method,
      returns = 'string',
      sig = 'getRawValue(): string',
      params = {},
      snippet = 'getRawValue()',
      doc = 'Returns header value.',
    },
    {
      name = 'tryGetSubstituted',
      kind = KIND.Method,
      returns = 'string',
      sig = 'tryGetSubstituted(): string',
      params = {},
      snippet = 'tryGetSubstituted()',
      doc = 'Returns substituted header value.',
    },
    {
      name = 'toString',
      kind = KIND.Method,
      returns = 'string',
      sig = 'toString(): string',
      params = {},
      snippet = 'toString()',
      doc = 'Returns string representation of header value.',
    },
  },
  RequestEnvironment = {
    {
      name = 'get',
      kind = KIND.Method,
      returns = 'string',
      sig = 'get(varName: string): string | null',
      params = { 'varName: string' },
      snippet = "get('${1:varName}')",
      doc = 'Reads a resolved variable from `@var`, `http-client.env.json`, `private.env.json`, or `.env`.',
    },
  },
  HttpResponse = {
    { name = 'status', kind = KIND.Property, type = 'number', doc = 'HTTP status code (e.g. `200`, `404`).' },
    { name = 'statusText', kind = KIND.Property, type = 'string', doc = 'HTTP status reason phrase (e.g. `"OK"`).' },
    { name = 'contentType', kind = KIND.Property, type = 'ContentType', doc = 'Parsed `Content-Type` (`mimeType`, `charset`).' },
    { name = 'headers', kind = KIND.Property, type = 'ResponseHeaders', doc = 'Response headers accessor.' },
    { name = 'body', kind = KIND.Property, type = 'any', doc = 'Parsed JSON object/array (when JSON) or raw string response body.' },
    { name = 'rawBody', kind = KIND.Property, type = 'string', doc = 'Raw unparsed response body string.' },
  },
  ContentType = {
    { name = 'mimeType', kind = KIND.Property, type = 'string', doc = 'MIME media type (e.g. `"application/json"`).' },
    { name = 'charset', kind = KIND.Property, type = 'string', doc = 'Character encoding (defaults to `"utf-8"`).' },
  },
  ResponseHeaders = {
    {
      name = 'valueOf',
      kind = KIND.Method,
      returns = 'string',
      sig = 'valueOf(headerName: string): string | null',
      params = { 'headerName: string' },
      snippet = "valueOf('${1:Content-Type}')",
      doc = 'Returns the value of response header `headerName` (case-insensitive), or `null`.',
    },
    {
      name = 'valuesOf',
      kind = KIND.Method,
      returns = 'Array',
      sig = 'valuesOf(headerName: string): string[]',
      params = { 'headerName: string' },
      snippet = "valuesOf('${1:Set-Cookie}')",
      doc = 'Returns an array of all values matching `headerName`.',
    },
    {
      name = 'all',
      kind = KIND.Method,
      returns = 'Array',
      sig = 'all(): Array<{ name: string, value: string }>',
      params = {},
      snippet = 'all()',
      doc = 'Returns all response headers as `{ name, value }` objects.',
    },
  },
  HttpCrypto = {
    { name = 'sha1', kind = KIND.Method, returns = 'HashBuilder', sig = 'sha1(): HashBuilder', params = {}, snippet = 'sha1()', doc = 'Creates a SHA-1 hash builder.' },
    { name = 'sha256', kind = KIND.Method, returns = 'HashBuilder', sig = 'sha256(): HashBuilder', params = {}, snippet = 'sha256()', doc = 'Creates a SHA-256 hash builder.' },
    { name = 'sha512', kind = KIND.Method, returns = 'HashBuilder', sig = 'sha512(): HashBuilder', params = {}, snippet = 'sha512()', doc = 'Creates a SHA-512 hash builder.' },
    { name = 'md5', kind = KIND.Method, returns = 'HashBuilder', sig = 'md5(): HashBuilder', params = {}, snippet = 'md5()', doc = 'Creates an MD5 hash builder.' },
    { name = 'hmac', kind = KIND.Property, type = 'HttpHmac', doc = 'HMAC builder factory namespace.' },
  },
  HttpHmac = {
    { name = 'sha1', kind = KIND.Method, returns = 'HmacBuilder', sig = 'sha1(): HmacBuilder', params = {}, snippet = 'sha1()', doc = 'Creates an HMAC-SHA1 builder.' },
    { name = 'sha256', kind = KIND.Method, returns = 'HmacBuilder', sig = 'sha256(): HmacBuilder', params = {}, snippet = 'sha256()', doc = 'Creates an HMAC-SHA256 builder.' },
    { name = 'sha512', kind = KIND.Method, returns = 'HmacBuilder', sig = 'sha512(): HmacBuilder', params = {}, snippet = 'sha512()', doc = 'Creates an HMAC-SHA512 builder.' },
    { name = 'md5', kind = KIND.Method, returns = 'HmacBuilder', sig = 'md5(): HmacBuilder', params = {}, snippet = 'md5()', doc = 'Creates an HMAC-MD5 builder.' },
  },
  HashBuilder = {
    {
      name = 'updateWithText',
      kind = KIND.Method,
      returns = 'HashBuilder',
      sig = 'updateWithText(text: string): HashBuilder',
      params = { 'text: string' },
      snippet = "updateWithText('${1:text}')",
      doc = 'Updates hash digest with UTF-8 encoded text.',
    },
    {
      name = 'updateWithHex',
      kind = KIND.Method,
      returns = 'HashBuilder',
      sig = 'updateWithHex(hex: string): HashBuilder',
      params = { 'hex: string' },
      snippet = "updateWithHex('${1:hex}')",
      doc = 'Updates hash digest with hex-decoded bytes.',
    },
    {
      name = 'digest',
      kind = KIND.Method,
      returns = 'Digest',
      sig = 'digest(): Digest',
      params = {},
      snippet = 'digest()',
      doc = 'Finalizes the digest calculation.',
    },
  },
  HmacBuilder = {
    {
      name = 'withTextSecret',
      kind = KIND.Method,
      returns = 'HmacBuilder',
      sig = 'withTextSecret(secret: string): HmacBuilder',
      params = { 'secret: string' },
      snippet = "withTextSecret('${1:secret}')",
      doc = 'Configures UTF-8 HMAC secret key.',
    },
    {
      name = 'withHexSecret',
      kind = KIND.Method,
      returns = 'HmacBuilder',
      sig = 'withHexSecret(hexSecret: string): HmacBuilder',
      params = { 'hexSecret: string' },
      snippet = "withHexSecret('${1:hexSecret}')",
      doc = 'Configures hex-encoded HMAC secret key.',
    },
    {
      name = 'updateWithText',
      kind = KIND.Method,
      returns = 'HmacBuilder',
      sig = 'updateWithText(text: string): HmacBuilder',
      params = { 'text: string' },
      snippet = "updateWithText('${1:text}')",
      doc = 'Updates HMAC calculation with UTF-8 encoded text.',
    },
    {
      name = 'updateWithHex',
      kind = KIND.Method,
      returns = 'HmacBuilder',
      sig = 'updateWithHex(hex: string): HmacBuilder',
      params = { 'hex: string' },
      snippet = "updateWithHex('${1:hex}')",
      doc = 'Updates HMAC calculation with hex-decoded bytes.',
    },
    {
      name = 'digest',
      kind = KIND.Method,
      returns = 'Digest',
      sig = 'digest(): Digest',
      params = {},
      snippet = 'digest()',
      doc = 'Finalizes the HMAC digest calculation.',
    },
  },
  Digest = {
    { name = 'toHex', kind = KIND.Method, returns = 'string', sig = 'toHex(): string', params = {}, snippet = 'toHex()', doc = 'Encodes digest bytes as lowercase hexadecimal.' },
    { name = 'toBase64', kind = KIND.Method, returns = 'string', sig = 'toBase64(): string', params = {}, snippet = 'toBase64()', doc = 'Encodes digest bytes as Base64.' },
  },
  Console = {
    {
      name = 'log',
      kind = KIND.Method,
      returns = 'void',
      sig = 'log(...args: any[]): void',
      params = { '...args: any[]' },
      snippet = 'log(${1:value});',
      doc = 'Logs arguments to the HTTP Scripts tab.',
    },
    {
      name = 'info',
      kind = KIND.Method,
      returns = 'void',
      sig = 'info(...args: any[]): void',
      params = { '...args: any[]' },
      snippet = 'info(${1:value});',
      doc = 'Logs info output to the HTTP Scripts tab.',
    },
    {
      name = 'warn',
      kind = KIND.Method,
      returns = 'void',
      sig = 'warn(...args: any[]): void',
      params = { '...args: any[]' },
      snippet = 'warn(${1:value});',
      doc = 'Logs a `[WARN]` line to the HTTP Scripts tab.',
    },
    {
      name = 'error',
      kind = KIND.Method,
      returns = 'void',
      sig = 'error(...args: any[]): void',
      params = { '...args: any[]' },
      snippet = 'error(${1:value});',
      doc = 'Logs an `[ERROR]` line to the HTTP Scripts tab.',
    },
    {
      name = 'debug',
      kind = KIND.Method,
      returns = 'void',
      sig = 'debug(...args: any[]): void',
      params = { '...args: any[]' },
      snippet = 'debug(${1:value});',
      doc = 'Logs debug output to the HTTP Scripts tab.',
    },
  },
  string = {
    { name = 'length', kind = KIND.Property, type = 'number', doc = 'Length of the string in UTF-16 code units.' },
    {
      name = 'includes',
      kind = KIND.Method,
      returns = 'boolean',
      sig = 'includes(searchString: string, position?: number): boolean',
      params = { 'searchString: string', 'position?: number' },
      snippet = "includes('${1:sub}')",
      doc = 'Determines whether a string contains `searchString`.',
    },
    {
      name = 'startsWith',
      kind = KIND.Method,
      returns = 'boolean',
      sig = 'startsWith(searchString: string): boolean',
      params = { 'searchString: string' },
      snippet = "startsWith('${1:prefix}')",
      doc = 'Checks if string starts with `searchString`.',
    },
    {
      name = 'endsWith',
      kind = KIND.Method,
      returns = 'boolean',
      sig = 'endsWith(searchString: string): boolean',
      params = { 'searchString: string' },
      snippet = "endsWith('${1:suffix}')",
      doc = 'Checks if string ends with `searchString`.',
    },
    { name = 'trim', kind = KIND.Method, returns = 'string', sig = 'trim(): string', params = {}, snippet = 'trim()', doc = 'Removes whitespace from both ends.' },
    {
      name = 'split',
      kind = KIND.Method,
      returns = 'Array',
      sig = 'split(separator: string | RegExp): string[]',
      params = { 'separator: string | RegExp' },
      snippet = "split('${1:,}')",
      doc = 'Splits string into an array of substrings.',
    },
    {
      name = 'replace',
      kind = KIND.Method,
      returns = 'string',
      sig = 'replace(searchValue: string | RegExp, replaceValue: string): string',
      params = { 'searchValue: string | RegExp', 'replaceValue: string' },
      snippet = "replace('${1:from}', '${2:to}')",
      doc = 'Replaces first match.',
    },
    {
      name = 'replaceAll',
      kind = KIND.Method,
      returns = 'string',
      sig = 'replaceAll(searchValue: string | RegExp, replaceValue: string): string',
      params = { 'searchValue: string | RegExp', 'replaceValue: string' },
      snippet = "replaceAll('${1:from}', '${2:to}')",
      doc = 'Replaces all matches.',
    },
    {
      name = 'match',
      kind = KIND.Method,
      returns = 'Array',
      sig = 'match(regexp: RegExp | string): RegExpMatchArray | null',
      params = { 'regexp: RegExp | string' },
      snippet = 'match(${1:/pattern/})',
      doc = 'Matches string against a regular expression.',
    },
    {
      name = 'slice',
      kind = KIND.Method,
      returns = 'string',
      sig = 'slice(start?: number, end?: number): string',
      params = { 'start?: number', 'end?: number' },
      snippet = 'slice(${1:0}, ${2:10})',
      doc = 'Extracts a section of a string.',
    },
    {
      name = 'substring',
      kind = KIND.Method,
      returns = 'string',
      sig = 'substring(start: number, end?: number): string',
      params = { 'start: number', 'end?: number' },
      snippet = 'substring(${1:0}, ${2:10})',
      doc = 'Returns characters between two indices.',
    },
    { name = 'toLowerCase', kind = KIND.Method, returns = 'string', sig = 'toLowerCase(): string', params = {}, snippet = 'toLowerCase()', doc = 'Converts string to lower case.' },
    { name = 'toUpperCase', kind = KIND.Method, returns = 'string', sig = 'toUpperCase(): string', params = {}, snippet = 'toUpperCase()', doc = 'Converts string to upper case.' },
    {
      name = 'indexOf',
      kind = KIND.Method,
      returns = 'number',
      sig = 'indexOf(searchValue: string): number',
      params = { 'searchValue: string' },
      snippet = "indexOf('${1:sub}')",
      doc = 'Returns index of first occurrence, or -1.',
    },
  },
  Array = {
    { name = 'length', kind = KIND.Property, type = 'number', doc = 'Number of elements in the array.' },
    {
      name = 'map',
      kind = KIND.Method,
      returns = 'Array',
      sig = 'map(callbackfn: (value: any, index: number) => any): any[]',
      params = { 'callbackfn: (value, index) => any' },
      snippet = 'map((item) => ${1:item})',
      doc = 'Transforms every element into a new array.',
    },
    {
      name = 'filter',
      kind = KIND.Method,
      returns = 'Array',
      sig = 'filter(predicate: (value: any, index: number) => boolean): any[]',
      params = { 'predicate: (value, index) => boolean' },
      snippet = 'filter((item) => ${1:Boolean(item)})',
      doc = 'Keeps elements matching predicate.',
    },
    {
      name = 'find',
      kind = KIND.Method,
      returns = 'any',
      sig = 'find(predicate: (value: any, index: number) => boolean): any',
      params = { 'predicate: (value, index) => boolean' },
      snippet = 'find((item) => ${1:true})',
      doc = 'Returns first element satisfying predicate.',
    },
    {
      name = 'some',
      kind = KIND.Method,
      returns = 'boolean',
      sig = 'some(predicate: (value: any) => boolean): boolean',
      params = { 'predicate: (value) => boolean' },
      snippet = 'some((item) => ${1:true})',
      doc = 'Tests whether at least one element passes.',
    },
    {
      name = 'every',
      kind = KIND.Method,
      returns = 'boolean',
      sig = 'every(predicate: (value: any) => boolean): boolean',
      params = { 'predicate: (value) => boolean' },
      snippet = 'every((item) => ${1:true})',
      doc = 'Tests whether all elements pass.',
    },
    {
      name = 'forEach',
      kind = KIND.Method,
      returns = 'void',
      sig = 'forEach(callbackfn: (value: any, index: number) => void): void',
      params = { 'callbackfn: (value, index) => void' },
      snippet = 'forEach((item) => {\n\t${0}\n});',
      doc = 'Executes a function for each element.',
    },
    {
      name = 'includes',
      kind = KIND.Method,
      returns = 'boolean',
      sig = 'includes(searchElement: any): boolean',
      params = { 'searchElement: any' },
      snippet = 'includes(${1:value})',
      doc = 'Determines whether array includes element.',
    },
    {
      name = 'join',
      kind = KIND.Method,
      returns = 'string',
      sig = 'join(separator?: string): string',
      params = { 'separator?: string' },
      snippet = "join('${1:,}')",
      doc = 'Joins all elements into a string.',
    },
    {
      name = 'push',
      kind = KIND.Method,
      returns = 'number',
      sig = 'push(...items: any[]): number',
      params = { '...items: any[]' },
      snippet = 'push(${1:item})',
      doc = 'Appends elements to the end of array.',
    },
    {
      name = 'slice',
      kind = KIND.Method,
      returns = 'Array',
      sig = 'slice(start?: number, end?: number): any[]',
      params = { 'start?: number', 'end?: number' },
      snippet = 'slice(${1:0})',
      doc = 'Returns a shallow copy portion of array.',
    },
    {
      name = 'reduce',
      kind = KIND.Method,
      returns = 'any',
      sig = 'reduce(callbackfn: (acc: any, cur: any) => any, initialValue?: any): any',
      params = { 'callbackfn: (acc, cur) => any', 'initialValue?: any' },
      snippet = 'reduce((acc, cur) => ${1:acc}, ${2:0})',
      doc = 'Reduces array elements to a single value.',
    },
    {
      name = 'flat',
      kind = KIND.Method,
      returns = 'Array',
      sig = 'flat(depth?: number): any[]',
      params = { 'depth?: number' },
      snippet = 'flat(${1:1})',
      doc = 'Flattens nested sub-arrays.',
    },
    {
      name = 'indexOf',
      kind = KIND.Method,
      returns = 'number',
      sig = 'indexOf(searchElement: any): number',
      params = { 'searchElement: any' },
      snippet = 'indexOf(${1:value})',
      doc = 'Returns first index at which element is found.',
    },
  },
  JSON = {
    {
      name = 'parse',
      kind = KIND.Method,
      returns = 'any',
      sig = 'parse(text: string): any',
      params = { 'text: string' },
      snippet = 'parse(${1:text})',
      doc = 'Parses a JSON string into a JavaScript value.',
    },
    {
      name = 'stringify',
      kind = KIND.Method,
      returns = 'string',
      sig = 'stringify(value: any, replacer?: any, space?: number): string',
      params = { 'value: any', 'replacer?: any', 'space?: number' },
      snippet = 'stringify(${1:value})',
      doc = 'Converts a JavaScript value to a JSON string.',
    },
  },
  Buffer = {
    {
      name = 'from',
      kind = KIND.Method,
      returns = 'Buffer',
      sig = 'from(value: string | ArrayBuffer | number[], encoding?: string): Buffer',
      params = { 'value: string | ArrayBuffer | number[]', 'encoding?: string' },
      snippet = "from(${1:value}, '${2:utf8}')",
      doc = 'Creates a Buffer from string, array, or buffer.',
    },
    {
      name = 'alloc',
      kind = KIND.Method,
      returns = 'Buffer',
      sig = 'alloc(size: number, fill?: number | string): Buffer',
      params = { 'size: number', 'fill?: number | string' },
      snippet = 'alloc(${1:16})',
      doc = 'Allocates a zero-filled Buffer of `size` bytes.',
    },
    {
      name = 'isBuffer',
      kind = KIND.Method,
      returns = 'boolean',
      sig = 'isBuffer(obj: any): boolean',
      params = { 'obj: any' },
      snippet = 'isBuffer(${1:obj})',
      doc = 'Returns `true` if `obj` is a Buffer.',
    },
    {
      name = 'byteLength',
      kind = KIND.Method,
      returns = 'number',
      sig = 'byteLength(str: string, encoding?: string): number',
      params = { 'str: string', 'encoding?: string' },
      snippet = 'byteLength(${1:str})',
      doc = 'Returns byte length of a string.',
    },
    {
      name = 'concat',
      kind = KIND.Method,
      returns = 'Buffer',
      sig = 'concat(list: Buffer[]): Buffer',
      params = { 'list: Buffer[]' },
      snippet = 'concat([${1}])',
      doc = 'Concatenates an array of Buffers.',
    },
  },
  Object = {
    {
      name = 'keys',
      kind = KIND.Method,
      returns = 'Array',
      sig = 'keys(o: object): string[]',
      params = { 'o: object' },
      snippet = 'keys(${1:obj})',
      doc = 'Returns an array of own enumerable property names.',
    },
    {
      name = 'values',
      kind = KIND.Method,
      returns = 'Array',
      sig = 'values(o: object): any[]',
      params = { 'o: object' },
      snippet = 'values(${1:obj})',
      doc = 'Returns an array of own enumerable property values.',
    },
    {
      name = 'entries',
      kind = KIND.Method,
      returns = 'Array',
      sig = 'entries(o: object): Array<[string, any]>',
      params = { 'o: object' },
      snippet = 'entries(${1:obj})',
      doc = 'Returns an array of `[key, value]` pairs.',
    },
    {
      name = 'assign',
      kind = KIND.Method,
      returns = 'any',
      sig = 'assign(target: object, ...sources: object[]): any',
      params = { 'target: object', '...sources: object[]' },
      snippet = 'assign({}, ${1:obj})',
      doc = 'Copies properties from source objects to target.',
    },
    {
      name = 'hasOwn',
      kind = KIND.Method,
      returns = 'boolean',
      sig = 'hasOwn(o: object, prop: string): boolean',
      params = { 'o: object', 'prop: string' },
      snippet = "hasOwn(${1:obj}, '${2:key}')",
      doc = 'Returns `true` if `o` has own property `prop`.',
    },
  },
  Math = {
    {
      name = 'floor',
      kind = KIND.Method,
      returns = 'number',
      sig = 'floor(x: number): number',
      params = { 'x: number' },
      snippet = 'floor(${1:x})',
      doc = 'Rounds down to nearest integer.',
    },
    {
      name = 'ceil',
      kind = KIND.Method,
      returns = 'number',
      sig = 'ceil(x: number): number',
      params = { 'x: number' },
      snippet = 'ceil(${1:x})',
      doc = 'Rounds up to nearest integer.',
    },
    {
      name = 'round',
      kind = KIND.Method,
      returns = 'number',
      sig = 'round(x: number): number',
      params = { 'x: number' },
      snippet = 'round(${1:x})',
      doc = 'Rounds to nearest integer.',
    },
    { name = 'random', kind = KIND.Method, returns = 'number', sig = 'random(): number', params = {}, snippet = 'random()', doc = 'Returns pseudo-random number in `[0, 1)`.' },
    {
      name = 'min',
      kind = KIND.Method,
      returns = 'number',
      sig = 'min(...values: number[]): number',
      params = { '...values: number[]' },
      snippet = 'min(${1:a}, ${2:b})',
      doc = 'Returns the smallest number.',
    },
    {
      name = 'max',
      kind = KIND.Method,
      returns = 'number',
      sig = 'max(...values: number[]): number',
      params = { '...values: number[]' },
      snippet = 'max(${1:a}, ${2:b})',
      doc = 'Returns the largest number.',
    },
    {
      name = 'abs',
      kind = KIND.Method,
      returns = 'number',
      sig = 'abs(x: number): number',
      params = { 'x: number' },
      snippet = 'abs(${1:x})',
      doc = 'Returns absolute value of `x`.',
    },
  },
  Date = {
    { name = 'now', kind = KIND.Method, returns = 'number', sig = 'now(): number', params = {}, snippet = 'now()', doc = 'Returns milliseconds elapsed since UNIX epoch.' },
    {
      name = 'parse',
      kind = KIND.Method,
      returns = 'number',
      sig = 'parse(s: string): number',
      params = { 's: string' },
      snippet = "parse('${1:2026-01-01T00:00:00Z}')",
      doc = 'Parses a date string and returns epoch milliseconds.',
    },
    {
      name = 'UTC',
      kind = KIND.Method,
      returns = 'number',
      sig = 'UTC(year: number, monthIndex: number, day?: number): number',
      params = { 'year: number', 'monthIndex: number', 'day?: number' },
      snippet = 'UTC(${1:2026}, ${2:0}, ${3:1})',
      doc = 'Returns UTC epoch milliseconds.',
    },
  },
  URL = {
    {
      name = 'canParse',
      kind = KIND.Method,
      returns = 'boolean',
      sig = 'canParse(url: string, base?: string): boolean',
      params = { 'url: string', 'base?: string' },
      snippet = 'canParse(${1:url})',
      doc = 'Returns `true` if the URL string can be parsed.',
    },
  },
}

---@type table<string, table<string, HttpScriptLsp.Member>>
local TYPE_MEMBERS_BY_NAME = {}
for type_name, members in pairs(TYPE_MEMBERS) do
  local map = {} ---@type table<string, HttpScriptLsp.Member>
  for _, m in ipairs(members) do
    map[m.name] = m
  end
  TYPE_MEMBERS_BY_NAME[type_name] = map
end

---@type HttpScriptLsp.Member[]
local GLOBALS_LIST = {
  { name = 'client', kind = KIND.Variable, type = 'HttpClient', doc = 'IntelliJ HTTP Client script object (`global`, `test`, `assert`, `log`, `exit`).' },
  { name = 'request', kind = KIND.Variable, type = 'HttpRequest', doc = 'Current HTTP request metadata, variables, and active environment.' },
  { name = 'response', kind = KIND.Variable, type = 'HttpResponse', post_only = true, doc = 'HTTP response object (only available in post-request `> {% %}` scripts).' },
  { name = 'crypto', kind = KIND.Variable, type = 'HttpCrypto', doc = 'IntelliJ fluent cryptographic hash and HMAC builder API.' },
  { name = 'console', kind = KIND.Variable, type = 'Console', doc = 'Standard JS console captured into the HTTP Scripts output tab.' },
  { name = 'JSON', kind = KIND.Module, type = 'JSON', doc = 'Standard JSON serialization and parsing.' },
  { name = 'Buffer', kind = KIND.Class, type = 'Buffer', doc = 'Node.js binary Buffer utilities.' },
  { name = 'Object', kind = KIND.Class, type = 'Object', doc = 'JavaScript `Object` utilities.' },
  { name = 'Array', kind = KIND.Class, type = 'Array', doc = 'JavaScript `Array` constructor.' },
  { name = 'Math', kind = KIND.Module, type = 'Math', doc = 'JavaScript `Math` utilities.' },
  { name = 'Date', kind = KIND.Class, type = 'Date', doc = 'JavaScript `Date` constructor and timestamp helpers.' },
  { name = 'URL', kind = KIND.Class, type = 'URL', doc = 'WHATWG `URL` parser constructor.' },
  {
    name = 'btoa',
    kind = KIND.Function,
    returns = 'string',
    sig = 'btoa(data: string): string',
    params = { 'data: string' },
    snippet = 'btoa(${1:str})',
    doc = 'Encodes binary string as Base64.',
  },
  {
    name = 'atob',
    kind = KIND.Function,
    returns = 'string',
    sig = 'atob(encodedData: string): string',
    params = { 'encodedData: string' },
    snippet = 'atob(${1:b64})',
    doc = 'Decodes Base64 string.',
  },
  {
    name = 'encodeURIComponent',
    kind = KIND.Function,
    returns = 'string',
    sig = 'encodeURIComponent(uriComponent: string): string',
    params = { 'uriComponent: string' },
    snippet = 'encodeURIComponent(${1:str})',
    doc = 'Percent-encodes a URI component.',
  },
  {
    name = 'decodeURIComponent',
    kind = KIND.Function,
    returns = 'string',
    sig = 'decodeURIComponent(encodedURI: string): string',
    params = { 'encodedURI: string' },
    snippet = 'decodeURIComponent(${1:str})',
    doc = 'Decodes a percent-encoded URI component.',
  },
  {
    name = 'parseInt',
    kind = KIND.Function,
    returns = 'number',
    sig = 'parseInt(string: string, radix?: number): number',
    params = { 'string: string', 'radix?: number' },
    snippet = 'parseInt(${1:str}, 10)',
    doc = 'Parses an integer string.',
  },
  {
    name = 'parseFloat',
    kind = KIND.Function,
    returns = 'number',
    sig = 'parseFloat(string: string): number',
    params = { 'string: string' },
    snippet = 'parseFloat(${1:str})',
    doc = 'Parses a floating-point string.',
  },
  {
    name = 'isNaN',
    kind = KIND.Function,
    returns = 'boolean',
    sig = 'isNaN(number: number): boolean',
    params = { 'number: number' },
    snippet = 'isNaN(${1:val})',
    doc = 'Determines whether a value is `NaN`.',
  },
  { name = 'Number', kind = KIND.Function, returns = 'number', sig = 'Number(value?: any): number', params = { 'value?: any' }, doc = 'Converts value to number.' },
  { name = 'String', kind = KIND.Function, returns = 'string', sig = 'String(value?: any): string', params = { 'value?: any' }, doc = 'Converts value to string.' },
  { name = 'Boolean', kind = KIND.Function, returns = 'boolean', sig = 'Boolean(value?: any): boolean', params = { 'value?: any' }, doc = 'Converts value to boolean.' },
  {
    name = 'RegExp',
    kind = KIND.Class,
    returns = 'any',
    sig = 'RegExp(pattern: string, flags?: string): RegExp',
    params = { 'pattern: string', 'flags?: string' },
    doc = 'Regular expression constructor.',
  },
  { name = 'Error', kind = KIND.Class, returns = 'any', sig = 'Error(message?: string): Error', params = { 'message?: string' }, doc = 'JavaScript Error constructor.' },
  {
    name = 'require',
    kind = KIND.Function,
    returns = 'any',
    sig = 'require(id: string): any',
    params = { 'id: string' },
    snippet = "require('${1:module}')",
    doc = 'Node.js CommonJS module loader.',
  },
}

---@type table<string, HttpScriptLsp.Member>
local GLOBALS_BY_NAME = {}
for _, g in ipairs(GLOBALS_LIST) do
  GLOBALS_BY_NAME[g.name] = g
end

local JS_KEYWORDS = {
  'const',
  'let',
  'var',
  'function',
  'if',
  'else',
  'for',
  'while',
  'return',
  'try',
  'catch',
  'finally',
  'throw',
  'typeof',
  'new',
  'true',
  'false',
  'null',
  'undefined',
}

---@param script HttpParser.Script
---@return string[]
local function mask_script_lines(script)
  local raw_lines = script.lines or {}
  local masked = {} ---@type string[]
  for i, l in ipairs(raw_lines) do
    masked[i] = l
  end
  if #masked == 0 then return masked end

  local first = masked[1]
  local open_s, open_e = first:find('^%s*[<>]%s*{%%')
  if open_s and open_e then masked[1] = string.rep(' ', open_e - open_s + 1) .. first:sub(open_e + 1) end

  local last_idx = #masked
  local last = masked[last_idx]
  local close_s, close_e = last:find('%%[}>]%s*$')
  if close_s and close_e then masked[last_idx] = last:sub(1, close_s - 1) .. string.rep(' ', close_e - close_s + 1) end

  return masked
end

---Replace comments and string interiors with spaces while keeping identical line/byte offsets.
---@param masked_lines string[]
---@return string[]
local function blank_comments_and_strings(masked_lines)
  local out = {} ---@type string[]
  local in_block = false

  for _, line in ipairs(masked_lines) do
    local len = #line
    local chars = {} ---@type string[]
    local i = 1
    local in_quote = nil ---@type string?
    local tpl_expr_depth = 0

    while i <= len do
      local ch = line:sub(i, i)
      local nxt = line:sub(i + 1, i + 1)

      if in_block then
        if ch == '*' and nxt == '/' then
          chars[#chars + 1] = ' '
          chars[#chars + 1] = ' '
          in_block = false
          i = i + 2
        else
          chars[#chars + 1] = ' '
          i = i + 1
        end
      elseif in_quote then
        if ch == '\\' and i + 1 <= len then
          chars[#chars + 1] = ' '
          chars[#chars + 1] = ' '
          i = i + 2
        elseif in_quote == '`' and ch == '$' and nxt == '{' then
          chars[#chars + 1] = '$'
          chars[#chars + 1] = '{'
          tpl_expr_depth = tpl_expr_depth + 1
          in_quote = nil
          i = i + 2
        elseif ch == in_quote then
          chars[#chars + 1] = ch
          in_quote = nil
          i = i + 1
        else
          chars[#chars + 1] = ' '
          i = i + 1
        end
      else
        if ch == '/' and nxt == '/' then
          chars[#chars + 1] = string.rep(' ', len - i + 1)
          break
        elseif ch == '/' and nxt == '*' then
          chars[#chars + 1] = ' '
          chars[#chars + 1] = ' '
          in_block = true
          i = i + 2
        elseif ch == "'" or ch == '"' or ch == '`' then
          chars[#chars + 1] = ch
          in_quote = ch
          i = i + 1
        elseif tpl_expr_depth > 0 and ch == '{' then
          tpl_expr_depth = tpl_expr_depth + 1
          chars[#chars + 1] = ch
          i = i + 1
        elseif tpl_expr_depth > 0 and ch == '}' then
          tpl_expr_depth = tpl_expr_depth - 1
          chars[#chars + 1] = ch
          if tpl_expr_depth == 0 then in_quote = '`' end
          i = i + 1
        else
          chars[#chars + 1] = ch
          i = i + 1
        end
      end
    end

    out[#out + 1] = table.concat(chars)
  end

  return out
end

---Skip balanced `(...)` starting at `open_idx` (where `str:sub(open_idx, open_idx) == '('`).
---@param str string
---@param open_idx integer 1-indexed
---@return integer close_idx 1-indexed position of matching `)`, or `#str`
local function skip_parens_forward(str, open_idx)
  local depth = 0
  local i = open_idx
  local len = #str
  local in_q = nil ---@type string?
  while i <= len do
    local ch = str:sub(i, i)
    if in_q then
      if ch == '\\' then
        i = i + 2
      elseif ch == in_q then
        in_q = nil
        i = i + 1
      else
        i = i + 1
      end
    else
      if ch == "'" or ch == '"' or ch == '`' then
        in_q = ch
        i = i + 1
      elseif ch == '(' then
        depth = depth + 1
        i = i + 1
      elseif ch == ')' then
        depth = depth - 1
        if depth == 0 then return i end
        i = i + 1
      else
        i = i + 1
      end
    end
  end
  return len
end

---Skip balanced `(...)` backward from `close_idx` (where `str:sub(close_idx, close_idx) == ')'`).
---@param str string
---@param close_idx integer 1-indexed
---@return integer? open_idx 1-indexed matching `(`
local function skip_parens_backward(str, close_idx)
  local depth = 1
  local i = close_idx - 1
  while i >= 1 do
    local ch = str:sub(i, i)
    if ch == ')' then
      depth = depth + 1
    elseif ch == '(' then
      depth = depth - 1
      if depth == 0 then return i end
    elseif ch == "'" or ch == '"' or ch == '`' then
      local q = ch
      i = i - 1
      while i >= 1 do
        local c2 = str:sub(i, i)
        if c2 == q then
          local bs = 0
          local j = i - 1
          while j >= 1 and str:sub(j, j) == '\\' do
            bs = bs + 1
            j = j - 1
          end
          if bs % 2 == 0 then break end
        end
        i = i - 1
      end
    end
    i = i - 1
  end
  return nil
end

---@param expr string
---@param base_col? integer 0-indexed start offset of `expr`
---@return HttpScriptLsp.ChainSegment[]
local function parse_chain(expr, base_col)
  local segs = {} ---@type HttpScriptLsp.ChainSegment[]
  local offset = base_col or 0
  local i = 1
  local len = #expr

  while i <= len do
    while i <= len and expr:sub(i, i):match('%s') do
      i = i + 1
    end
    if i > len then break end

    local s, e, ident = expr:find('^([%a_%$][%w_%$]*)', i)
    if not s or not ident then break end
    i = e + 1

    while i <= len and expr:sub(i, i):match('%s') do
      i = i + 1
    end

    local is_call = false
    if i <= len and expr:sub(i, i) == '(' then
      is_call = true
      i = skip_parens_forward(expr, i) + 1
    end

    segs[#segs + 1] = {
      name = ident,
      is_call = is_call,
      col = offset + s - 1,
      end_col = offset + e,
    }

    while i <= len and expr:sub(i, i):match('%s') do
      i = i + 1
    end
    if i <= len and expr:sub(i, i) == '.' then
      i = i + 1
    else
      break
    end
  end

  return segs
end

---@param segs HttpScriptLsp.ChainSegment[]
---@param locals table<string, HttpScriptLsp.LocalVar>
---@param phase? 'pre'|'post'
---@return { member?: HttpScriptLsp.Member, type_name?: string, parent_type?: string, unknown_segment?: HttpScriptLsp.ChainSegment, failed_on_type?: string }
local function resolve_chain_segments(segs, locals, phase)
  if #segs == 0 then return {} end

  local root_name = segs[1].name
  local root_member = GLOBALS_BY_NAME[root_name]
  local cur_type = nil ---@type string?
  local cur_member = root_member

  local local_var = locals[root_name]
  if local_var then
    cur_member = {
      name = local_var.name,
      kind = KIND.Variable,
      type = local_var.inferred_type or 'any',
      doc = string.format('Local script declaration (`%s`).', vim.trim(local_var.decl_line)),
    }
    cur_type = local_var.inferred_type
  elseif root_member then
    if segs[1].is_call then
      cur_type = root_member.returns or root_member.type
    else
      cur_type = root_member.type
    end
  else
    return {}
  end

  if #segs == 1 then return { member = cur_member, type_name = cur_type } end

  local parent_type = nil ---@type string?
  for idx = 2, #segs do
    local seg = segs[idx]
    local type_map = cur_type and TYPE_MEMBERS_BY_NAME[cur_type] or nil
    local member = type_map and type_map[seg.name] or nil
    if not member then return {
      parent_type = cur_type,
      unknown_segment = seg,
      failed_on_type = cur_type,
    } end
    parent_type = cur_type
    cur_member = member
    if seg.is_call then
      cur_type = member.returns or member.type
    else
      cur_type = member.type
    end
  end

  local _ = phase
  return {
    member = cur_member,
    type_name = cur_type,
    parent_type = parent_type,
  }
end

---@param expr string
---@param locals table<string, HttpScriptLsp.LocalVar>
---@param phase? 'pre'|'post'
---@return { member?: HttpScriptLsp.Member, type_name?: string, parent_type?: string }
local function resolve_chain(expr, locals, phase)
  local segs = parse_chain(expr, 0)
  return resolve_chain_segments(segs, locals, phase)
end

---@param expr string
---@param locals table<string, HttpScriptLsp.LocalVar>
---@param phase 'pre'|'post'
---@return string?
local function infer_initializer_type(expr, locals, phase)
  local t = vim.trim(expr):gsub(';%s*$', '')
  if t == '' then return nil end

  local first = t:sub(1, 1)
  if first == "'" or first == '"' or first == '`' then return 'string' end
  if first == '[' then return 'Array' end

  -- Handle chain possibly containing line breaks or extra operators: grab leading chain expression
  local single_line = (t:gsub('%s*\n%s*', ' '))
  local resolved = resolve_chain(single_line, locals, phase)
  if resolved.type_name then return resolved.type_name end
  return nil
end

---@param script HttpParser.Script
---@return table<string, HttpScriptLsp.LocalVar> by_name
---@return HttpScriptLsp.LocalVar[] list
local function scan_locals(script)
  local masked = mask_script_lines(script)
  local by_name = {} ---@type table<string, HttpScriptLsp.LocalVar>
  local list = {} ---@type HttpScriptLsp.LocalVar[]

  for idx, line in ipairs(masked) do
    local row0 = script.start_row + idx - 1
    local kw, vname, eq_rest = line:match('^%s*(const)%s+([%a_%$][%w_%$]*)%s*=%s*(.*)$')
    if not vname then
      kw, vname, eq_rest = line:match('^%s*(let)%s+([%a_%$][%w_%$]*)%s*=%s*(.*)$')
    end
    if not vname then
      kw, vname, eq_rest = line:match('^%s*(var)%s+([%a_%$][%w_%$]*)%s*=%s*(.*)$')
    end

    if kw and vname then
      local vs = line:find(vname, #(line:match('^(%s*)') or '') + #kw + 1, true)
      local col0 = vs and (vs - 1) or 0
      local inferred = infer_initializer_type(eq_rest or '', by_name, script.phase)
      local entry = {
        name = vname,
        row = row0,
        col = col0,
        end_col = col0 + #vname,
        decl_line = line,
        inferred_type = inferred,
      }
      if not by_name[vname] then
        by_name[vname] = entry
        list[#list + 1] = entry
      end
    else
      local fn_name = line:match('^%s*function%s+([%a_%$][%w_%$]*)%s*%(')
      if fn_name then
        local vs = line:find(fn_name, 1, true)
        local col0 = vs and (vs - 1) or 0
        local entry = {
          name = fn_name,
          row = row0,
          col = col0,
          end_col = col0 + #fn_name,
          decl_line = line,
          inferred_type = nil,
        }
        if not by_name[fn_name] then
          by_name[fn_name] = entry
          list[#list + 1] = entry
        end
      end
    end
  end

  return by_name, list
end

---Extract member chain ending strictly at byte `end_idx` (1-indexed).
---@param line string
---@param end_idx integer 1-indexed
---@return string? expr
---@return integer start_idx 1-indexed
local function extract_chain_ending_at(line, end_idx)
  local i = end_idx
  while i >= 1 and line:sub(i, i):match('%s') do
    i = i - 1
  end
  if i < 1 then return nil, end_idx + 1 end

  local chain_end = i
  local need_seg = true

  while i >= 1 do
    if need_seg then
      while i >= 1 and line:sub(i, i):match('%s') do
        i = i - 1
      end
      if i < 1 then break end

      if line:sub(i, i) == ')' then
        local open_idx = skip_parens_backward(line, i)
        if not open_idx then break end
        i = open_idx - 1
        while i >= 1 and line:sub(i, i):match('%s') do
          i = i - 1
        end
      end

      local ident_end = i
      while i >= 1 and line:sub(i, i):match('[%w_%$]') do
        i = i - 1
      end
      if i == ident_end then break end
      local first_ch = line:sub(i + 1, i + 1)
      if not first_ch:match('[%a_%$]') then break end

      need_seg = false
    else
      local saved = i
      while i >= 1 and line:sub(i, i):match('%s') do
        i = i - 1
      end
      if i >= 1 and line:sub(i, i) == '.' then
        i = i - 1
        need_seg = true
      else
        i = saved
        break
      end
    end
  end

  if need_seg then
    -- Ended immediately after `.` with no leading identifier: invalid start
    return nil, chain_end + 1
  end

  local start_idx = i + 1
  if start_idx > chain_end then return nil, end_idx + 1 end
  return line:sub(start_idx, chain_end), start_idx
end

---@param line string
---@param col integer 0-indexed cursor column
---@return HttpScriptLsp.StringArgContext?
local function detect_string_arg_context(line, col)
  local before = line:sub(1, col)
  local i = 1
  local len = #line
  local active = nil ---@type { q: string, open_pos: integer, close_pos: integer?, prefix: string }?

  while i <= len do
    local ch = line:sub(i, i)
    if ch == '/' and line:sub(i + 1, i + 1) == '/' then break end
    if ch == "'" or ch == '"' then
      local q = ch
      local open_pos = i
      i = i + 1
      local close_pos = nil ---@type integer?
      while i <= len do
        local sc = line:sub(i, i)
        if sc == '\\' then
          i = i + 2
        elseif sc == q then
          close_pos = i
          i = i + 1
          break
        else
          i = i + 1
        end
      end

      -- Check whether cursor `col` (0-indexed) is inside `[open_pos, (close_pos or len + 1) - 1]`
      local end_limit = close_pos and (close_pos - 1) or len
      if col >= open_pos and col <= end_limit then
        active = {
          q = q,
          open_pos = open_pos,
          close_pos = close_pos,
          prefix = line:sub(open_pos + 1, col),
        }
        break
      end
    else
      i = i + 1
    end
  end

  if not active then return nil end

  local before_quote = before:sub(1, active.open_pos - 1)
  local call_kind = nil ---@type 'env_get'|'global_get'|'global_clear'|'req_var_get'|'req_var_clear'|'res_header'|'req_header'|nil
  if before_quote:match('request%.environment%.get%s*%(%s*$') then
    call_kind = 'env_get'
  elseif before_quote:match('client%.global%.get%s*%(%s*$') then
    call_kind = 'global_get'
  elseif before_quote:match('client%.global%.clear%s*%(%s*$') then
    call_kind = 'global_clear'
  elseif before_quote:match('request%.variables%.get%s*%(%s*$') then
    call_kind = 'req_var_get'
  elseif before_quote:match('request%.variables%.clear%s*%(%s*$') then
    call_kind = 'req_var_clear'
  elseif before_quote:match('response%.headers%.values?Of%s*%(%s*$') then
    call_kind = 'res_header'
  elseif before_quote:match('request%.headers%.findByName%s*%(%s*$') then
    call_kind = 'req_header'
  end

  if not call_kind then return nil end

  local q_end_col = active.close_pos and (active.close_pos - 1) or col
  local full_end = active.close_pos and (active.close_pos - 1) or #line
  return {
    call_kind = call_kind,
    quote_start_col = active.open_pos,
    quote_end_col = q_end_col,
    text_before = active.prefix,
    full_text = line:sub(active.open_pos + 1, full_end),
  }
end

---@param doc HttpParser.Document
---@param var_name string
---@param sec_index? integer When set, search section `request.variables.set`, else also `client.global.set`
---@param scope_filter? 'global'|'request'
---@return { row: integer, col: integer, end_col: integer }?
function M.find_script_var_def(doc, var_name, sec_index, scope_filter)
  local function scan_scripts(scripts, sec_idx)
    for _, sb in ipairs(scripts) do
      if sb.kind == 'inline' then
        local masked = mask_script_lines(sb)
        for i, line in ipairs(masked) do
          local row0 = sb.start_row + i - 1
          if scope_filter ~= 'request' then
            local _, call_e = line:find('client%.global%.set%s*%(')
            if call_e then
              for qname in line:gmatch('client%.global%.set%s*%(%s*[\'"]([^\'"]+)[\'"]') do
                if qname == var_name then
                  local pos = line:find(var_name, call_e + 1, true)
                  local col0 = pos and (pos - 1) or 0
                  return { row = row0, col = col0, end_col = col0 + #var_name }
                end
              end
            end
          end
          if scope_filter ~= 'global' and (not sec_index or sec_idx == sec_index) then
            local _, call_e = line:find('request%.variables%.set%s*%(')
            if call_e then
              for qname in line:gmatch('request%.variables%.set%s*%(%s*[\'"]([^\'"]+)[\'"]') do
                if qname == var_name then
                  local pos = line:find(var_name, call_e + 1, true)
                  local col0 = pos and (pos - 1) or 0
                  return { row = row0, col = col0, end_col = col0 + #var_name }
                end
              end
            end
          end
        end
      end
    end
    return nil
  end

  for _, sec in ipairs(doc.sections) do
    local found = scan_scripts(sec.pre_scripts, sec.index)
    if found then return found end
    found = scan_scripts(sec.post_scripts, sec.index)
    if found then return found end
  end

  return nil
end

---@param doc HttpParser.Document
---@param sec? HttpParser.Section
---@return table<string, boolean> globals_map
---@return table<string, boolean> req_vars_map
local function collect_script_var_names(doc, sec)
  local globals_map = {} ---@type table<string, boolean>
  local req_vars_map = {} ---@type table<string, boolean>

  local function scan_block(scripts, record_req)
    for _, sb in ipairs(scripts) do
      if sb.kind == 'inline' then
        local masked = mask_script_lines(sb)
        for _, line in ipairs(masked) do
          for v in line:gmatch('client%.global%.set%s*%(%s*[\'"]([^\'"]+)[\'"]') do
            globals_map[v] = true
          end
          if record_req then
            for v in line:gmatch('request%.variables%.set%s*%(%s*[\'"]([^\'"]+)[\'"]') do
              req_vars_map[v] = true
            end
          end
        end
      end
    end
  end

  for _, s in ipairs(doc.sections) do
    local is_same_sec = sec and s.index == sec.index or false
    scan_block(s.pre_scripts, is_same_sec)
    scan_block(s.post_scripts, is_same_sec)
  end

  return globals_map, req_vars_map
end

---@param member HttpScriptLsp.Member
---@return string
local function format_member_doc(member)
  local lines = {} ---@type string[]
  if member.sig then
    lines[#lines + 1] = string.format('```ts\n%s\n```', member.sig)
  elseif member.type then
    lines[#lines + 1] = string.format('```ts\n%s: %s\n```', member.name, member.type)
  else
    lines[#lines + 1] = string.format('`%s`', member.name)
  end
  if member.doc and member.doc ~= '' then
    lines[#lines + 1] = ''
    lines[#lines + 1] = member.doc
  end
  return table.concat(lines, '\n')
end

---@param doc HttpParser.Document
---@param bufnr integer
---@param row integer 0-indexed
---@param col integer 0-indexed
---@param sec? HttpParser.Section
---@param script HttpParser.Script
---@return table[] items
function M.complete(doc, bufnr, row, col, sec, script)
  local rel_idx = row - script.start_row + 1
  local masked = mask_script_lines(script)
  local line = masked[rel_idx] or (doc.lines[row + 1] or '')
  local items = {} ---@type table[]

  local function push_item(label, kind, insert_text, is_snip, start_col, end_col, detail, doc_md, sort_text)
    items[#items + 1] = {
      label = label,
      kind = kind,
      detail = detail,
      documentation = doc_md and { kind = 'markdown', value = doc_md } or nil,
      insertTextFormat = is_snip and 2 or 1,
      sortText = sort_text,
      textEdit = {
        range = {
          start = { line = row, character = start_col },
          ['end'] = { line = row, character = end_col },
        },
        newText = insert_text or label,
      },
    }
  end

  -- Case A: Inside string argument of well-known IntelliJ script calls
  local str_ctx = detect_string_arg_context(line, col)
  if str_ctx then
    local s_col = str_ctx.quote_start_col
    local e_col = str_ctx.quote_end_col
    if str_ctx.call_kind == 'env_get' then
      local all_vars = env.all_vars(doc, bufnr, row)
      local keys = vim.tbl_keys(all_vars)
      table.sort(keys)
      for _, name in ipairs(keys) do
        local entry = all_vars[name]
        local preview = entry.is_private and '•••••• (private)' or entry.value
        local doc_md = string.format('**Source**: `%s`\n\n**Value**: `%s`', entry.source, preview)
        push_item(name, KIND.Variable, name, false, s_col, e_col, preview, doc_md, '1_' .. name)
      end
      if sec and sec.prompt_vars then
        for pvar, pinfo in pairs(sec.prompt_vars) do
          if not all_vars[pvar] then push_item(pvar, KIND.Variable, pvar, false, s_col, e_col, 'prompt variable', pinfo.desc, '2_' .. pvar) end
        end
      end
    elseif str_ctx.call_kind == 'global_get' or str_ctx.call_kind == 'global_clear' then
      local g_script = collect_script_var_names(doc, sec)
      local merged = {} ---@type table<string, string>
      for k, _ in pairs(g_script) do
        merged[k] = 'Declared in script `client.global.set`'
      end
      for k, v in pairs(runtime.all_globals()) do
        merged[k] = 'Session global: `' .. tostring(v) .. '`'
      end
      local keys = vim.tbl_keys(merged)
      table.sort(keys)
      for _, k in ipairs(keys) do
        push_item(k, KIND.Variable, k, false, s_col, e_col, 'global variable', merged[k])
      end
    elseif str_ctx.call_kind == 'req_var_get' or str_ctx.call_kind == 'req_var_clear' then
      local _, req_script = collect_script_var_names(doc, sec)
      local merged = {} ---@type table<string, string>
      for k, _ in pairs(req_script) do
        merged[k] = 'Declared via `request.variables.set`'
      end
      if sec and sec.vars then
        for _, v in ipairs(sec.vars) do
          if not v.is_file_level then merged[v.name] = string.format('Section `@%s = %s`', v.name, v.value) end
        end
      end
      local keys = vim.tbl_keys(merged)
      table.sort(keys)
      for _, k in ipairs(keys) do
        push_item(k, KIND.Variable, k, false, s_col, e_col, 'request variable', merged[k])
      end
    elseif str_ctx.call_kind == 'req_header' then
      local seen = {} ---@type table<string, boolean>
      local req = sec and sec.request or nil
      if req then
        for _, h in ipairs(req.headers) do
          if not seen[h.name] then
            seen[h.name] = true
            push_item(h.name, KIND.Property, h.name, false, s_col, e_col, 'request header', h.value, '1_' .. h.name)
          end
        end
      end
      for _, h in ipairs(spec.HEADERS) do
        if not seen[h.name] then push_item(h.name, KIND.Property, h.name, false, s_col, e_col, 'HTTP header', h.doc, '2_' .. h.name) end
      end
    elseif str_ctx.call_kind == 'res_header' then
      for _, h in ipairs(spec.HEADERS) do
        push_item(h.name, KIND.Property, h.name, false, s_col, e_col, 'HTTP header', h.doc)
      end
    end
    return items
  end

  local locals = scan_locals(script)
  local before = line:sub(1, col)
  local prefix = before:match('([%w_%$]*)$') or ''
  local ident_start_col = col - #prefix
  local before_ident = before:sub(1, ident_start_col)

  -- Check if preceded by `.` (member completion)
  local before_dot = before_ident:match('^(.-)%s*%.%s*$')
  if before_dot then
    local receiver_expr = extract_chain_ending_at(before_dot, #before_dot)
    if receiver_expr then
      local resolved = resolve_chain(receiver_expr, locals, script.phase)
      local members = resolved.type_name and TYPE_MEMBERS[resolved.type_name] or nil
      if members then
        local after_cursor = line:sub(col + 1)
        local has_paren_after = after_cursor:match('^%s*%(') ~= nil
        for _, m in ipairs(members) do
          local use_snip = (m.snippet ~= nil) and not has_paren_after
          local insert = use_snip and m.snippet or m.name
          local detail = m.sig or m.type or resolved.type_name
          push_item(m.name, m.kind, insert, use_snip, ident_start_col, col, detail, format_member_doc(m))
        end
      end
    end
    return items
  end

  -- Case C: Root identifier completion (locals + globals + keywords)
  local seen_names = {} ---@type table<string, boolean>
  local local_keys = vim.tbl_keys(locals)
  table.sort(local_keys)
  for _, lname in ipairs(local_keys) do
    local lv = locals[lname]
    if lv.row <= row then
      seen_names[lname] = true
      local detail = lv.inferred_type and ('local: ' .. lv.inferred_type) or 'local'
      push_item(lname, KIND.Variable, lname, false, ident_start_col, col, detail, string.format('```js\n%s\n```', vim.trim(lv.decl_line)), '1_' .. lname)
    end
  end

  for _, g in ipairs(GLOBALS_LIST) do
    if not seen_names[g.name] and not (script.phase == 'pre' and g.post_only) then
      seen_names[g.name] = true
      local after_cursor = line:sub(col + 1)
      local has_paren_after = after_cursor:match('^%s*%(') ~= nil
      local use_snip = (g.snippet ~= nil) and not has_paren_after
      local insert = use_snip and g.snippet or g.name
      local detail = g.sig or g.type or 'global'
      push_item(g.name, g.kind, insert, use_snip, ident_start_col, col, detail, format_member_doc(g), '2_' .. g.name)
    end
  end

  for _, kw in ipairs(JS_KEYWORDS) do
    if not seen_names[kw] then push_item(kw, KIND.Keyword, kw, false, ident_start_col, col, 'keyword', nil, '3_' .. kw) end
  end

  return items
end

---@param doc HttpParser.Document
---@param bufnr integer
---@param row integer 0-indexed
---@param col integer 0-indexed
---@param sec? HttpParser.Section
---@param script HttpParser.Script
---@return table?
function M.hover(doc, bufnr, row, col, sec, script)
  local rel_idx = row - script.start_row + 1
  local masked = mask_script_lines(script)
  local line = masked[rel_idx] or (doc.lines[row + 1] or '')

  -- Check hover inside request.environment.get("varName")
  local str_ctx = detect_string_arg_context(line, col)
  if str_ctx and str_ctx.call_kind == 'env_get' and str_ctx.full_text ~= '' then
    local vname = str_ctx.full_text
    if sec and sec.prompt_vars and sec.prompt_vars[vname] then
      local pinfo = sec.prompt_vars[vname]
      return {
        contents = {
          kind = 'markdown',
          value = string.format('### `@prompt %s`\n\nInteractive prompt variable.\n\n%s', vname, pinfo.desc),
        },
      }
    end
    local resolved = env.resolve(doc, bufnr, vname, row)
    if resolved then
      local tag = resolved.is_private and ' `[private]`' or ''
      local out = {
        string.format('### Env `%s`%s', vname, tag),
        '',
        string.format('- **Value**: `%s`', resolved.value),
        string.format('- **Source**: `%s`', resolved.source),
      }
      if resolved.raw_value ~= resolved.value then out[#out + 1] = string.format('- **Raw**: `%s`', resolved.raw_value) end
      return { contents = { kind = 'markdown', value = table.concat(out, '\n') } }
    end
    return {
      contents = {
        kind = 'markdown',
        value = string.format('### Env `%s`\n\n_Undefined variable in current environment._', vname),
      },
    }
  end

  -- Expand identifier under cursor
  local pos1 = math.min(#line + 1, col + 1)
  local ident_end = pos1 - 1
  if pos1 <= #line and line:sub(pos1, pos1):match('[%w_%$]') then
    ident_end = pos1
    while ident_end < #line and line:sub(ident_end + 1, ident_end + 1):match('[%w_%$]') do
      ident_end = ident_end + 1
    end
  else
    while ident_end >= 1 and not line:sub(ident_end, ident_end):match('[%w_%$]') do
      ident_end = ident_end - 1
    end
  end
  if ident_end < 1 then return nil end

  local expr = extract_chain_ending_at(line, ident_end)
  if not expr then return nil end

  local locals = scan_locals(script)
  local resolved = resolve_chain(expr, locals, script.phase)
  local member = resolved.member
  if not member then return nil end

  local header_prefix = resolved.parent_type and (resolved.parent_type .. '.') or ''
  local md_lines = {} ---@type string[]
  if member.sig then
    md_lines[#md_lines + 1] = string.format('```ts\n%s%s\n```', header_prefix, member.sig)
  elseif member.type then
    md_lines[#md_lines + 1] = string.format('```ts\n%s%s: %s\n```', header_prefix, member.name, member.type)
  else
    md_lines[#md_lines + 1] = string.format('`%s%s`', header_prefix, member.name)
  end
  if member.doc and member.doc ~= '' then
    md_lines[#md_lines + 1] = ''
    md_lines[#md_lines + 1] = member.doc
  end

  return { contents = { kind = 'markdown', value = table.concat(md_lines, '\n') } }
end

---@param doc HttpParser.Document
---@param bufnr integer
---@param uri string
---@param row integer 0-indexed
---@param col integer 0-indexed
---@param sec? HttpParser.Section
---@param script HttpParser.Script
---@return table?
function M.definition(doc, bufnr, uri, row, col, sec, script)
  local rel_idx = row - script.start_row + 1
  local masked = mask_script_lines(script)
  local line = masked[rel_idx] or (doc.lines[row + 1] or '')

  local function make_loc(file, target_row, target_col, end_col)
    return {
      uri = uri_from_fname(file),
      range = {
        start = { line = target_row, character = target_col },
        ['end'] = { line = target_row, character = end_col or target_col },
      },
    }
  end

  local str_ctx = detect_string_arg_context(line, col)
  if str_ctx and str_ctx.full_text ~= '' then
    local name = str_ctx.full_text
    if str_ctx.call_kind == 'env_get' then
      if sec and sec.prompt_vars and sec.prompt_vars[name] then
        local p = sec.prompt_vars[name]
        return make_loc(uri_to_fname(uri), p.row, p.col)
      end
      local resolved = env.resolve(doc, bufnr, name, row)
      if resolved and resolved.location then return make_loc(resolved.location.file, resolved.location.row, resolved.location.col) end
    elseif str_ctx.call_kind == 'global_get' or str_ctx.call_kind == 'global_clear' then
      local found = M.find_script_var_def(doc, name, nil, 'global')
      if found then return make_loc(uri_to_fname(uri), found.row, found.col, found.end_col) end
    elseif str_ctx.call_kind == 'req_var_get' or str_ctx.call_kind == 'req_var_clear' then
      local sec_idx = sec and sec.index or nil
      local found = M.find_script_var_def(doc, name, sec_idx, 'request')
      if found then return make_loc(uri_to_fname(uri), found.row, found.col, found.end_col) end
      if sec then
        for _, v in ipairs(sec.vars) do
          if v.name == name then return make_loc(uri_to_fname(uri), v.row, v.name_start_col, v.name_end_col) end
        end
      end
    end
    return nil
  end

  -- Check local identifier definition
  local pos1 = col + 1
  if pos1 >= 1 and pos1 <= #line and line:sub(pos1, pos1):match('[%w_%$]') then
    local s = pos1
    while s > 1 and line:sub(s - 1, s - 1):match('[%w_%$]') do
      s = s - 1
    end
    if s > 1 and line:sub(s - 1, s - 1) == '.' then return nil end
    local e = pos1
    while e < #line and line:sub(e + 1, e + 1):match('[%w_%$]') do
      e = e + 1
    end
    local word = line:sub(s, e)
    local locals = scan_locals(script)
    local lv = locals[word]
    if lv then return make_loc(uri_to_fname(uri), lv.row, lv.col, lv.end_col) end
  end

  return nil
end

---@param doc HttpParser.Document
---@param row integer 0-indexed
---@param col integer 0-indexed
---@param script HttpParser.Script
---@return table?
function M.signature_help(doc, row, col, script)
  local rel_idx = row - script.start_row + 1
  local masked = mask_script_lines(script)
  local line = masked[rel_idx] or (doc.lines[row + 1] or '')

  local stack = {} ---@type { paren_pos: integer, commas: integer, sub_depth: integer }[]
  local limit = math.min(#line, col)
  local i = 1
  local in_quote = nil ---@type string?

  while i <= limit do
    local ch = line:sub(i, i)
    if in_quote then
      if ch == '\\' then
        i = i + 2
      elseif ch == in_quote then
        in_quote = nil
        i = i + 1
      else
        i = i + 1
      end
    else
      if ch == '/' and line:sub(i + 1, i + 1) == '/' then return nil end
      if ch == "'" or ch == '"' or ch == '`' then
        in_quote = ch
        i = i + 1
      elseif ch == '(' then
        stack[#stack + 1] = { paren_pos = i, commas = 0, sub_depth = 0 }
        i = i + 1
      elseif ch == ')' then
        if #stack > 0 then table.remove(stack) end
        i = i + 1
      elseif ch == '{' or ch == '[' then
        if #stack > 0 then stack[#stack].sub_depth = stack[#stack].sub_depth + 1 end
        i = i + 1
      elseif ch == '}' or ch == ']' then
        if #stack > 0 and stack[#stack].sub_depth > 0 then stack[#stack].sub_depth = stack[#stack].sub_depth - 1 end
        i = i + 1
      elseif ch == ',' then
        if #stack > 0 and stack[#stack].sub_depth == 0 then stack[#stack].commas = stack[#stack].commas + 1 end
        i = i + 1
      else
        i = i + 1
      end
    end
  end

  if #stack == 0 then return nil end
  local top = stack[#stack]
  local expr = extract_chain_ending_at(line, top.paren_pos - 1)
  if not expr then return nil end

  local locals = scan_locals(script)
  local resolved = resolve_chain(expr, locals, script.phase)
  local member = resolved.member
  if not member or not member.sig then return nil end

  local sig_params = {} ---@type table[]
  for _, p in ipairs(member.params or {}) do
    sig_params[#sig_params + 1] = { label = p }
  end

  local active_param = 0
  if #sig_params > 0 then active_param = math.min(top.commas, #sig_params - 1) end

  return {
    signatures = {
      {
        label = member.sig,
        documentation = member.doc ~= '' and { kind = 'markdown', value = member.doc } or nil,
        parameters = sig_params,
      },
    },
    activeSignature = 0,
    activeParameter = active_param,
  }
end

---@param bufnr integer
---@param doc HttpParser.Document
---@return table[] diagnostics LSP Diagnostic objects
function M.semantic_diagnostics(bufnr, doc)
  local diags = {} ---@type table[]

  local function push(row, col, end_col, severity, message, code, data)
    diags[#diags + 1] = {
      range = {
        start = { line = row, character = math.max(0, col) },
        ['end'] = { line = row, character = math.max(0, end_col) },
      },
      severity = severity,
      source = 'http_ls',
      message = message,
      code = code,
      data = data,
    }
  end

  local function check_script_block(sec, script)
    if script.kind ~= 'inline' or script.unclosed then return end
    local masked = mask_script_lines(script)
    local code_lines = blank_comments_and_strings(masked)
    local locals = scan_locals(script)

    for line_idx, code_line in ipairs(code_lines) do
      local row0 = script.start_row + line_idx - 1
      local orig_line = masked[line_idx] or ''

      -- 1. Check `response` used inside pre-request script (`< {% ... %}`)
      if script.phase == 'pre' and not locals['response'] then
        local pos = 1
        while pos <= #code_line do
          local s, e = code_line:find('%f[%w_%$]response%f[^%w_%$]', pos)
          if not s or not e then break end
          local prev_char = s > 1 and code_line:sub(s - 1, s - 1) or ''
          if prev_char ~= '.' then push(row0, s - 1, e, 2, '`response` is only available in post-request (`> {% ... %}`) scripts', 'script_response_in_pre') end
          pos = e + 1
        end
      end

      -- 2. Check invalid member access on closed IntelliJ objects (client / request / response / crypto)
      local len = #code_line
      local scan_i = 1
      while scan_i <= len do
        local ch = code_line:sub(scan_i, scan_i)
        if ch:match('[%a_%$]') then
          local prev = scan_i > 1 and code_line:sub(scan_i - 1, scan_i - 1) or ''
          if prev == '.' or prev:match('[%w_%$]') then
            while scan_i <= len and code_line:sub(scan_i, scan_i):match('[%w_%$]') do
              scan_i = scan_i + 1
            end
          else
            local seg_start = scan_i
            local segs = {} ---@type HttpScriptLsp.ChainSegment[]
            local root_ok = false
            local cur = scan_i

            while cur <= len do
              local s, e, ident = code_line:find('^([%a_%$][%w_%$]*)', cur)
              if not s or not e or not ident then break end
              if #segs == 0 then
                if ident == 'client' or ident == 'request' or ident == 'response' or ident == 'crypto' then
                  root_ok = true
                else
                  cur = e + 1
                  break
                end
              end
              cur = e + 1
              while cur <= len and code_line:sub(cur, cur):match('%s') do
                cur = cur + 1
              end
              local is_call = false
              if cur <= len and code_line:sub(cur, cur) == '(' then
                is_call = true
                cur = skip_parens_forward(code_line, cur) + 1
              end
              segs[#segs + 1] = {
                name = ident,
                is_call = is_call,
                col = s - 1,
                end_col = e,
              }
              while cur <= len and code_line:sub(cur, cur):match('%s') do
                cur = cur + 1
              end
              if cur <= len and code_line:sub(cur, cur) == '.' then
                cur = cur + 1
                while cur <= len and code_line:sub(cur, cur):match('%s') do
                  cur = cur + 1
                end
              else
                break
              end
            end

            if root_ok and #segs >= 2 and not locals[segs[1].name] then
              local res = resolve_chain_segments(segs, {}, script.phase)
              local bad_seg = res.unknown_segment
              local bad_type = res.failed_on_type
              if bad_seg and bad_type and STRICT_TYPES[bad_type] then
                push(row0, bad_seg.col, bad_seg.end_col, 2, string.format('Unknown member `%s` on `%s`', bad_seg.name, bad_type), 'script_unknown_member')
              end
            end
            scan_i = math.max(seg_start + 1, cur)
          end
        else
          scan_i = scan_i + 1
        end
      end

      -- 3. Check `request.environment.get("varName")` against known environment variables
      local env_pos = 1
      while env_pos <= #code_line do
        local call_s, call_e = code_line:find('request%.environment%.get%s*%(', env_pos)
        if not call_s or not call_e then break end
        local q_part = orig_line:sub(call_e + 1)
        local ws, _, vname = q_part:match('^(%s*)([\'"])([%w_%.%-]+)%2%s*%)')
        if vname then
          local is_prompt = sec.prompt_vars and sec.prompt_vars[vname] ~= nil
          if not is_prompt and not env.resolve(doc, bufnr, vname, row0) then
            local name_col = call_e + #(ws or '') + 1
            push(
              row0,
              name_col,
              name_col + #vname,
              2,
              string.format('Undefined environment variable `%s`', vname),
              'script_undefined_env_var',
              { kind = 'undefined_var', name = vname }
            )
          end
        end
        env_pos = call_e + 1
      end
    end
  end

  for _, sec in ipairs(doc.sections) do
    for _, ps in ipairs(sec.pre_scripts) do
      check_script_block(sec, ps)
    end
    for _, ps in ipairs(sec.post_scripts) do
      check_script_block(sec, ps)
    end
  end

  return diags
end

---@param script HttpParser.Script
---@param doc_lines string[]
---@return table[] symbols LSP DocumentSymbol list
function M.extract_test_symbols(script, doc_lines)
  if script.kind ~= 'inline' then return {} end
  local masked = mask_script_lines(script)
  local symbols = {} ---@type table[]
  for i, line in ipairs(masked) do
    local test_name = line:match('client%.test%s*%(%s*[\'"]([^\'"]+)[\'"]')
    if test_name then
      local row0 = script.start_row + i - 1
      local ts = line:find(test_name, 1, true)
      local s_col = ts and (ts - 1) or 0
      local line_len = #(doc_lines[row0 + 1] or line)
      symbols[#symbols + 1] = {
        name = 'test: ' .. test_name,
        kind = KIND.Method,
        range = {
          start = { line = row0, character = 0 },
          ['end'] = { line = row0, character = line_len },
        },
        selectionRange = {
          start = { line = row0, character = s_col },
          ['end'] = { line = row0, character = s_col + #test_name },
        },
      }
    end
  end
  return symbols
end

local SYNTAX_CHECKER_VERSION = '1'

local SYNTAX_CHECKER_JS = [[
// http-client JS syntax checker v]] .. SYNTAX_CHECKER_VERSION .. [[

'use strict';
const fs = require('node:fs');
const vm = require('node:vm');

function parseSyntaxError(err, block) {
  const stack = String(err && err.stack ? err.stack : '');
  const stackLines = stack.split(/\r?\n/);
  const tag = 'block_' + block.id + '.js:';
  let lineNum = 2;
  let caretCol = 0;

  for (let i = 0; i < stackLines.length; i++) {
    const l = stackLines[i];
    if (l.startsWith(tag)) {
      const parsedLine = parseInt(l.slice(tag.length), 10);
      if (Number.isFinite(parsedLine)) lineNum = parsedLine;
      const srcLine = stackLines[i + 1] || '';
      const caretLine = stackLines[i + 2] || '';
      const caretIdx = caretLine.indexOf('^');
      if (caretIdx >= 0) {
        caretCol = Buffer.byteLength(srcLine.slice(0, caretIdx), 'utf8');
      }
      break;
    }
  }

  let relRow = lineNum - 2;
  if (relRow < 0) relRow = 0;
  if (block.line_count > 0 && relRow >= block.line_count) {
    relRow = block.line_count - 1;
  }

  return {
    start_row: block.start_row,
    rel_row: relRow,
    col: caretCol,
    message: err && err.message ? String(err.message) : String(err),
  };
}

function main() {
  const raw = fs.readFileSync(0, 'utf8');
  const input = JSON.parse(raw);
  const diagnostics = [];

  for (const block of (input.blocks || [])) {
    const wrapped = '(function(client,request,response,crypto,console,Buffer,btoa,atob,URL,require){\n' + String(block.code || '') + '\n})';
    try {
      new vm.Script(wrapped, { filename: 'block_' + block.id + '.js' });
    } catch (err) {
      diagnostics.push(parseSyntaxError(err, block));
    }
  }

  process.stdout.write(JSON.stringify({ diagnostics }));
}

main();
]]

---@return string
local function ensure_syntax_checker()
  local dir = vim.fn.stdpath('cache') .. '/http_client'
  if vim.fn.isdirectory(dir) ~= 1 then vim.fn.mkdir(dir, 'p') end
  local path = dir .. '/script_syntax_check.cjs'
  local needs_write = vim.fn.filereadable(path) ~= 1
  if not needs_write then
    local existing = vim.fn.readfile(path, '', 1)
    if not existing[1] or not existing[1]:find('v' .. SYNTAX_CHECKER_VERSION, 1, true) then needs_write = true end
  end
  if needs_write then
    local f = io.open(path, 'wb')
    if f then
      f:write(SYNTAX_CHECKER_JS)
      f:close()
    end
  end
  return path
end

---@return string[]? argv
local function detect_syntax_runtime()
  local checker = ensure_syntax_checker()
  if vim.fn.executable('node') == 1 then return { 'node', checker } end
  if vim.fn.executable('bun') == 1 then return { 'bun', 'run', checker } end
  return nil
end

---@param doc HttpParser.Document
---@return { id: integer, start_row: integer, line_count: integer, code: string }[] blocks
---@return string key
local function collect_inline_blocks(doc)
  local blocks = {} ---@type { id: integer, start_row: integer, line_count: integer, code: string }[]
  local key_parts = {} ---@type string[]
  local id = 0

  local function add_block(sb)
    if sb.kind == 'inline' and not sb.unclosed then
      local masked = mask_script_lines(sb)
      if #masked > 0 then
        id = id + 1
        local code = table.concat(masked, '\n')
        blocks[#blocks + 1] = {
          id = id,
          start_row = sb.start_row,
          line_count = #masked,
          code = code,
        }
        key_parts[#key_parts + 1] = tostring(sb.start_row) .. ':' .. code
      end
    end
  end

  for _, sec in ipairs(doc.sections) do
    for _, sb in ipairs(sec.pre_scripts) do
      add_block(sb)
    end
    for _, sb in ipairs(sec.post_scripts) do
      add_block(sb)
    end
  end

  return blocks, table.concat(key_parts, '\0')
end

---@param doc HttpParser.Document
---@return string
function M.script_syntax_key(doc)
  local _, key = collect_inline_blocks(doc)
  return key
end

---@param raw_stdout? string
---@param doc_lines string[]
---@return table[] diagnostics
local function decode_syntax_output(raw_stdout, doc_lines)
  if not raw_stdout or vim.trim(raw_stdout) == '' then return {} end
  local ok_dec, decoded = pcall(vim.json.decode, raw_stdout)
  if not ok_dec or type(decoded) ~= 'table' or type(decoded.diagnostics) ~= 'table' then return {} end

  local out = {} ---@type table[]
  for _, item in ipairs(decoded.diagnostics) do
    local row0 = (item.start_row or 0) + (item.rel_row or 0)
    local line_len = #(doc_lines[row0 + 1] or '')
    local col0 = math.max(0, math.min(item.col or 0, line_len))
    local end_col = math.min(line_len, col0 + 1)
    out[#out + 1] = {
      range = {
        start = { line = row0, character = col0 },
        ['end'] = { line = row0, character = end_col },
      },
      severity = 1, -- Error
      source = 'http_ls',
      message = 'JS: ' .. tostring(item.message or 'Syntax error'),
      code = 'js_syntax_error',
    }
  end
  return out
end

---@param doc HttpParser.Document
---@param on_done fun(diags: table[])
---@return vim.SystemObj? proc
function M.check_syntax_async(doc, on_done)
  local blocks = collect_inline_blocks(doc)
  if #blocks == 0 then
    on_done({})
    return nil
  end

  local argv = detect_syntax_runtime()
  if not argv then
    on_done({})
    return nil
  end

  local ok_enc, encoded = pcall(vim.json.encode, { blocks = blocks })
  if not ok_enc then
    on_done({})
    return nil
  end

  return vim.system(argv, { stdin = encoded, text = true, timeout = 3000 }, function(res)
    vim.schedule(function()
      if not res or res.code ~= 0 then
        on_done({})
        return
      end
      on_done(decode_syntax_output(res.stdout, doc.lines))
    end)
  end)
end

---@param doc HttpParser.Document
---@return table[] diagnostics
function M.check_syntax_sync(doc)
  local blocks = collect_inline_blocks(doc)
  if #blocks == 0 then return {} end

  local argv = detect_syntax_runtime()
  if not argv then return {} end

  local ok_enc, encoded = pcall(vim.json.encode, { blocks = blocks })
  if not ok_enc then return {} end

  local ok_run, res = pcall(function() return vim.system(argv, { stdin = encoded, text = true, timeout = 3000 }):wait(3000) end)
  if not ok_run or not res or res.code ~= 0 then return {} end

  return decode_syntax_output(res.stdout, doc.lines)
end

return M
