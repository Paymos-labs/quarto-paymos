--- Paymos Crypto Payments shortcode extension for Quarto.
--- Official repository: https://github.com/Paymos-labs/quarto-paymos
--- Documentation: https://paymos.io/docs/widget-sdk
---
--- Exports three Quarto shortcodes:
---   - {{< paymos-button >}} : Paymos Low-Code SDK payment button
---   - {{< paymos-card >}}   : Styled crypto payment/sponsorship card
---   - {{< paymos-link >}}   : Native Pandoc link to Paymos Hosted Checkout or Terminal
---
--- Pure Lua 5.4 with zero external Lua dependencies.

local EXTENSION_NAME = "paymos-quarto"
local EXTENSION_VERSION = "1.0.0"
local MAX_DECODE_PASSES = 5

local DEFAULT_LABEL = "Support with crypto"
local DEFAULT_CARD_TITLE = "Support with crypto"
local DEFAULT_LINK_LABEL = "Pay with crypto via Paymos"

--- Canonical 45 ISO 4217 fiat currencies supported by Paymos Low-Code SDK & API,
--- mapped to their exact ISO 4217 minor-unit decimal precision.
local FIAT_MINOR_UNITS = {
  -- Zero-decimal currencies (4)
  JPY = 0, KRW = 0, VND = 0, CLP = 0,
  -- Three-decimal currencies (2)
  BHD = 3, KWD = 3,
  -- Two-decimal currencies (39)
  USD = 2, EUR = 2, GBP = 2, CHF = 2, CAD = 2, AUD = 2, NZD = 2,
  PLN = 2, CZK = 2, DKK = 2, SEK = 2, NOK = 2, HUF = 2,
  RUB = 2, UAH = 2, GEL = 2,
  CNY = 2, HKD = 2, INR = 2, IDR = 2, MYR = 2, PHP = 2, THB = 2, PKR = 2, SGD = 2,
  BRL = 2, MXN = 2, ARS = 2,
  TRY = 2, AED = 2, ILS = 2, NGN = 2, ZAR = 2,
  BDT = 2, BMD = 2, LKR = 2, MMK = 2, SAR = 2, TWD = 2,
}

local SECRET_URL_PATTERNS = {
  "sk_live_",
  "sk_test_",
  "whsec_",
  "rk_live_",
  "rk_test_",
  "rs_live_",
  "rs_test_",
}

local SECRET_QUERY_KEY_PATTERNS = {
  "[?&]key=sk_",
  "[?&]key=rk_",
  "[?&]key=rs_",
  "[?&]key=whsec_",
}

--- Abort rendering with a fatal Lua exception.
--- Uses standard Lua `assert(false, msg)` rather than global `fail_closed(...)`
--- because Quarto's shortcode sandbox shadows global `error` with non-throwing
--- `quarto.log.error`, whereas `assert` remains standard Lua and always aborts
--- both standalone Lua 5.4 and real `quarto render` with a non-zero exit code.
---@param msg string
local function fail_closed(msg)
  assert(false, msg)
end

local mount_counter = 0
local dependency_registered = false

--- Escape text for safe HTML element content and quoted attribute values.
---@param s string
---@return string
local function escape_html(s)
  local escaped = s:gsub("&", "&amp;")
    :gsub("<", "&lt;")
    :gsub(">", "&gt;")
    :gsub('"', "&quot;")
    :gsub("'", "&#39;")
  return escaped
end

--- Encode a Lua string as a JSON string literal that is 100% immune to
--- HTML </script> breakout and JS line-separator hazards.
---@param s string
---@return string
local function encode_json_string(s)
  local out = { '"' }
  local i = 1
  local len = #s
  while i <= len do
    local b1 = string.byte(s, i)
    -- UTF-8 U+2028 (E2 80 A8) and U+2029 (E2 80 A9)
    if b1 == 0xE2 and i + 2 <= len then
      local b2 = string.byte(s, i + 1)
      local b3 = string.byte(s, i + 2)
      if b2 == 0x80 and b3 == 0xA8 then
        out[#out + 1] = "\\u2028"
        i = i + 3
      elseif b2 == 0x80 and b3 == 0xA9 then
        out[#out + 1] = "\\u2029"
        i = i + 3
      else
        out[#out + 1] = string.char(b1)
        i = i + 1
      end
    elseif b1 == 0x22 then -- "
      out[#out + 1] = '\\"'
      i = i + 1
    elseif b1 == 0x5C then -- \
      out[#out + 1] = "\\\\"
      i = i + 1
    elseif b1 == 0x2F then -- / (defense-in-depth against </script>)
      out[#out + 1] = "\\/"
      i = i + 1
    elseif b1 == 0x3C then -- <
      out[#out + 1] = "\\u003c"
      i = i + 1
    elseif b1 == 0x3E then -- >
      out[#out + 1] = "\\u003e"
      i = i + 1
    elseif b1 == 0x26 then -- &
      out[#out + 1] = "\\u0026"
      i = i + 1
    elseif b1 == 0x08 then
      out[#out + 1] = "\\b"
      i = i + 1
    elseif b1 == 0x0C then
      out[#out + 1] = "\\f"
      i = i + 1
    elseif b1 == 0x0A then
      out[#out + 1] = "\\n"
      i = i + 1
    elseif b1 == 0x0D then
      out[#out + 1] = "\\r"
      i = i + 1
    elseif b1 == 0x09 then
      out[#out + 1] = "\\t"
      i = i + 1
    elseif b1 < 0x20 or b1 == 0x7F then
      out[#out + 1] = string.format("\\u%04x", b1)
      i = i + 1
    else
      out[#out + 1] = string.char(b1)
      i = i + 1
    end
  end
  out[#out + 1] = '"'
  return table.concat(out)
end

--- Deterministic, script-safe JSON encoder for flat/nested objects and primitives.
---@param value any
---@return string
local function encode_json(value)
  local t = type(value)
  if value == nil then
    return "null"
  elseif t == "boolean" then
    return value and "true" or "false"
  elseif t == "number" then
    if value ~= value or value == math.huge or value == -math.huge then
      fail_closed("paymos: Cannot encode non-finite number to JSON.")
    end
    if math.type(value) == "integer" then
      return string.format("%d", value)
    end
    return tostring(value)
  elseif t == "string" then
    return encode_json_string(value)
  elseif t == "table" then
    local keys = {}
    for k, v in pairs(value) do
      if type(k) == "string" and v ~= nil then
        keys[#keys + 1] = k
      end
    end
    table.sort(keys)
    local parts = {}
    for _, k in ipairs(keys) do
      parts[#parts + 1] = encode_json_string(k) .. ":" .. encode_json(value[k])
    end
    return "{" .. table.concat(parts, ",") .. "}"
  else
    fail_closed("paymos: Unsupported value type for JSON encoding: " .. t)
  end
end

--- Check if a string contains ASCII control characters, DEL, or U+2028/U+2029.
---@param s string
---@return boolean
local function has_control_chars(s)
  for i = 1, #s do
    local b = string.byte(s, i)
    if b < 0x20 or b == 0x7F then
      return true
    end
    if b == 0xE2 and i + 2 <= #s then
      local b2 = string.byte(s, i + 1)
      local b3 = string.byte(s, i + 2)
      if b2 == 0x80 and (b3 == 0xA8 or b3 == 0xA9) then
        return true
      end
    end
  end
  return false
end

--- Check if a string contains whitespace, control chars, or non-ASCII bytes.
---@param s string
---@return boolean
local function has_non_printable_or_space_ascii(s)
  for i = 1, #s do
    local b = string.byte(s, i)
    if b <= 0x20 or b >= 0x7F then
      return true
    end
  end
  return false
end

--- Check whether a string contains percent-encoded control bytes (%00-%1F, %7F).
---@param s string
---@return boolean
local function has_percent_encoded_control(s)
  for hex in s:gmatch("%%([0-9A-Fa-f][0-9A-Fa-f])") do
    local code = tonumber(hex, 16)
    if code ~= nil and (code <= 0x1F or code == 0x7F) then
      return true
    end
  end
  return false
end

--- Perform a single non-throwing percent-decoding pass on valid %XX sequences.
---@param s string
---@return string
local function percent_decode_once(s)
  local decoded = s:gsub("%%([0-9A-Fa-f][0-9A-Fa-f])", function(hex)
    return string.char(tonumber(hex, 16))
  end)
  return decoded
end

--- Check whether a value is a table or Pandoc 3 AST userdata node.
---@param val any
---@return boolean
local function is_container(val)
  local t = type(val)
  return t == "table" or t == "userdata"
end

--- Convert a Pandoc/Quarto kwarg or metadata value to a Lua string (or nil if absent/empty).
--- Supports Pandoc 3 userdata AST nodes as well as tables, strings, numbers, and booleans.
---@param raw any
---@return string|nil
local function stringify_opt(raw)
  if raw == nil then
    return nil
  end
  local t = type(raw)
  if t == "boolean" then
    return raw and "true" or "false"
  elseif t == "number" then
    return tostring(raw)
  elseif t == "string" then
    if raw == "" then
      return nil
    end
    return raw
  elseif t == "table" or t == "userdata" then
    local ok, str = pcall(pandoc.utils.stringify, raw)
    if not ok or type(str) ~= "string" or str == "" then
      return nil
    end
    return str
  end
  return nil
end

--- Safely index a table or Pandoc userdata proxy.
---@param tbl any
---@param key any
---@return any
local function safe_get(tbl, key)
  if not is_container(tbl) then
    return nil
  end
  local ok, val = pcall(function()
    return tbl[key]
  end)
  if not ok then
    return nil
  end
  return val
end

--- Read a key (supporting canonical kebab-case and optional snake_case alias)
--- from a Quarto kwargs table/userdata. Errors if both are given with conflicting values.
---@param kwargs any
---@param kebab_key string
---@return string|nil
local function read_kwarg(kwargs, kebab_key)
  if not is_container(kwargs) then
    return nil
  end
  local kebab_val = stringify_opt(safe_get(kwargs, kebab_key))
  local snake_key = kebab_key:gsub("-", "_")
  local snake_val = nil
  if snake_key ~= kebab_key then
    snake_val = stringify_opt(safe_get(kwargs, snake_key))
  end
  if kebab_val ~= nil and snake_val ~= nil and kebab_val ~= snake_val then
    fail_closed(
      "paymos: Conflicting shortcode options '"
        .. kebab_key
        .. "' and '"
        .. snake_key
        .. "'. Specify only one."
    )
  end
  return kebab_val or snake_val
end

--- Read a default option from document/project YAML metadata under `paymos:`.
--- Supports both nested `meta.paymos[key]` and Quarto dotted `meta["paymos." .. key]`.
---@param meta any
---@param kebab_key string
---@return string|nil
local function read_meta(meta, kebab_key)
  if not is_container(meta) then
    return nil
  end
  local snake_key = kebab_key:gsub("-", "_")
  local section = safe_get(meta, "paymos")

  local kebab_val = nil
  local snake_val = nil

  if is_container(section) then
    kebab_val = stringify_opt(safe_get(section, kebab_key))
    if snake_key ~= kebab_key then
      snake_val = stringify_opt(safe_get(section, snake_key))
    end
  end

  if kebab_val == nil then
    kebab_val = stringify_opt(safe_get(meta, "paymos." .. kebab_key))
  end
  if snake_val == nil and snake_key ~= kebab_key then
    snake_val = stringify_opt(safe_get(meta, "paymos." .. snake_key))
  end

  if kebab_val ~= nil and snake_val ~= nil and kebab_val ~= snake_val then
    fail_closed(
      "paymos: Conflicting YAML metadata keys 'paymos."
        .. kebab_key
        .. "' and 'paymos."
        .. snake_key
        .. "'. Specify only one."
    )
  end
  return kebab_val or snake_val
end

--- Resolve an option: shortcode kwarg overrides YAML `paymos:` metadata default.
---@param kwargs any
---@param meta any
---@param kebab_key string
---@param allow_meta boolean
---@return string|nil
local function resolve_opt(kwargs, meta, kebab_key, allow_meta)
  local kw = read_kwarg(kwargs, kebab_key)
  if kw ~= nil then
    return kw
  end
  if allow_meta then
    return read_meta(meta, kebab_key)
  end
  return nil
end

--- Strictly validate a Paymos public SDK key (`pk_live_*` or `pk_test_*`).
--- Immediately rejects any secret, payout, or webhook key (`sk_*`, `whsec_*`, `rk_*`, `rs_*`).
---@param val string|nil
---@return string
local function validate_api_key(val)
  if val == nil or val == "" then
    fail_closed(
      "paymos: Missing required 'api-key'. Provide a public Low-Code SDK key (pk_live_* or pk_test_*) via shortcode option or YAML 'paymos.api-key'."
    )
  end
  if has_non_printable_or_space_ascii(val) then
    fail_closed("paymos: Invalid 'api-key' — must not contain whitespace, control characters, or non-ASCII characters.")
  end

  local lower = val:lower()
  if
    lower:sub(1, 3) == "sk_"
    or lower:sub(1, 6) == "whsec_"
    or lower:sub(1, 3) == "rk_"
    or lower:sub(1, 3) == "rs_"
  then
    fail_closed(
      "paymos: Security error — secret, payout, or webhook keys (sk_live_*, sk_test_*, whsec_*, rk_*, rs_*) must never be placed in Quarto documents. Use a public SDK key (pk_live_* or pk_test_*)."
    )
  end

  local prefix, suffix = val:match("^(pk_live_)([A-Za-z0-9_-]+)$")
  if not prefix then
    prefix, suffix = val:match("^(pk_test_)([A-Za-z0-9_-]+)$")
  end
  if not prefix or not suffix or #suffix < 4 or #suffix > 128 then
    fail_closed(
      "paymos: Invalid 'api-key' — expected a public Paymos SDK key matching pk_live_* or pk_test_* (4-128 ASCII letters, digits, underscores, or hyphens after the prefix)."
    )
  end
  return val
end

--- Validate a Paymos fixed price identifier (`price_*`).
---@param val string
---@return string
local function validate_price_id(val)
  if has_non_printable_or_space_ascii(val) then
    fail_closed("paymos: Invalid 'price-id' — must not contain whitespace or control characters.")
  end
  local suffix = val:match("^price_([A-Za-z0-9_-]+)$")
  if not suffix or #suffix < 1 or #suffix > 128 then
    fail_closed("paymos: Invalid 'price-id' — expected format 'price_<id>' using ASCII letters, digits, underscores, or hyphens.")
  end
  return val
end

--- Validate a Paymos project identifier (`prj_*`).
---@param val string
---@return string
local function validate_project_id(val)
  if has_non_printable_or_space_ascii(val) then
    fail_closed("paymos: Invalid 'project-id' — must not contain whitespace or control characters.")
  end
  local suffix = val:match("^prj_([A-Za-z0-9_-]+)$")
  if not suffix or #suffix < 1 or #suffix > 128 then
    fail_closed("paymos: Invalid 'project-id' — expected format 'prj_<id>' using ASCII letters, digits, underscores, or hyphens.")
  end
  return val
end

--- Validate one of the 45 supported Paymos ISO 4217 uppercase 3-letter fiat currency codes.
--- Crypto tickers (USDT, USDC, USD1, XAUT, etc.) are rejected here because open-amount
--- invoices are priced in fiat and buyers select their crypto asset and network at checkout.
---@param val string
---@return string
local function validate_currency(val)
  if has_non_printable_or_space_ascii(val) then
    fail_closed("paymos: Invalid 'currency' — must not contain whitespace or control characters.")
  end
  if #val ~= 3 or not val:match("^[A-Z][A-Z][A-Z]$") or FIAT_MINOR_UNITS[val] == nil then
    fail_closed(
      "paymos: Invalid 'currency' '"
        .. val
        .. "' — expected one of Paymos's 45 supported 3-letter uppercase ISO 4217 fiat currency codes (e.g., 'USD', 'EUR', 'GBP', 'JPY', 'KWD'). Buyers select their crypto asset and network at checkout."
    )
  end
  return val
end

--- Validate a positive finite decimal amount against the resolved fiat currency's
--- exact ISO 4217 minor units (0 decimals for JPY/KRW/VND/CLP, 3 for BHD/KWD, 2 for others).
---@param val string
---@param currency string
---@return string
local function validate_amount(val, currency)
  if has_non_printable_or_space_ascii(val) then
    fail_closed("paymos: Invalid 'amount' — must be a positive decimal string without spaces or symbols.")
  end

  local minor_units = FIAT_MINOR_UNITS[currency]
  if minor_units == nil then
    fail_closed("paymos: Invalid 'currency' '" .. tostring(currency) .. "' for amount validation.")
  end

  local int_part, frac_part = val:match("^([0-9]+)%.([0-9]+)$")
  if int_part then
    if minor_units == 0 then
      fail_closed(
        "paymos: Invalid 'amount' — "
          .. currency
          .. " is a zero-decimal currency and does not allow fractional digits (e.g., '1000')."
      )
    end
    if (#int_part > 1 and int_part:sub(1, 1) == "0") or #int_part > 12 then
      fail_closed("paymos: Invalid 'amount' — leading zeros or oversized amounts are not allowed.")
    end
    if #frac_part < 1 or #frac_part > minor_units then
      fail_closed(
        "paymos: Invalid 'amount' — "
          .. currency
          .. " allows at most "
          .. tostring(minor_units)
          .. " decimal places."
      )
    end
  else
    if not val:match("^[0-9]+$") then
      fail_closed(
        "paymos: Invalid 'amount' — expected a positive finite decimal string matching "
          .. currency
          .. " precision, never negative or scientific notation."
      )
    end
    if (#val > 1 and val:sub(1, 1) == "0") or #val > 12 then
      fail_closed("paymos: Invalid 'amount' — leading zeros or oversized amounts are not allowed.")
    end
  end

  if not val:find("[1-9]") then
    fail_closed("paymos: Invalid 'amount' — amount must be strictly greater than zero.")
  end

  local num = tonumber(val)
  if not num or num ~= num or num <= 0 or num == math.huge then
    fail_closed("paymos: Invalid 'amount' — amount must be a finite positive number.")
  end

  return val
end

--- Validate an enum option against an allowlist.
---@param val string
---@param allowed table<string, boolean>
---@param field_name string
---@param allowed_desc string
---@return string
local function validate_enum(val, allowed, field_name, allowed_desc)
  if not allowed[val] then
    fail_closed("paymos: Invalid '" .. field_name .. "' — expected " .. allowed_desc .. ".")
  end
  return val
end

--- Validate a strict #RGB or #RRGGBB CSS hex color (blocks CSS injection).
---@param val string
---@param field_name string
---@return string
local function validate_hex_color(val, field_name)
  if has_non_printable_or_space_ascii(val) then
    fail_closed("paymos: Invalid '" .. field_name .. "' — expected #RGB or #RRGGBB hex color.")
  end
  local hex = val:match("^#([0-9A-Fa-f]+)$")
  if not hex or (#hex ~= 3 and #hex ~= 6) then
    fail_closed("paymos: Invalid '" .. field_name .. "' — expected strict #RGB or #RRGGBB hex color (e.g., '#ff6b35').")
  end
  return val:lower()
end

--- Validate a strict base-10 integer within [min_val, max_val].
---@param val string
---@param min_val integer
---@param max_val integer
---@param field_name string
---@return integer
local function validate_int_range(val, min_val, max_val, field_name)
  if has_non_printable_or_space_ascii(val) then
    fail_closed(
      "paymos: Invalid '" .. field_name .. "' — expected integer between " .. min_val .. " and " .. max_val .. "."
    )
  end
  if not val:match("^[0-9]+$") or #val > 10 or (#val > 1 and val:sub(1, 1) == "0") then
    fail_closed(
      "paymos: Invalid '" .. field_name .. "' — expected whole integer between " .. min_val .. " and " .. max_val .. "."
    )
  end
  local n = math.tointeger(val)
  if n == nil or n < min_val or n > max_val then
    fail_closed("paymos: Invalid '" .. field_name .. "' — value must be between " .. min_val .. " and " .. max_val .. ".")
  end
  return n
end

--- Validate a strict boolean string ("true" or "false").
---@param val string
---@param field_name string
---@return boolean
local function validate_bool(val, field_name)
  if val == "true" then
    return true
  elseif val == "false" then
    return false
  end
  fail_closed("paymos: Invalid '" .. field_name .. "' — expected 'true' or 'false'.")
end

--- Validate a human-readable text option (valid UTF-8, no control chars, non-blank, bounded length).
---@param val string
---@param max_len integer
---@param field_name string
---@return string
local function validate_text(val, max_len, field_name)
  if utf8 and utf8.len and not utf8.len(val) then
    fail_closed("paymos: Invalid '" .. field_name .. "' — must be valid UTF-8.")
  end
  if has_control_chars(val) then
    fail_closed("paymos: Invalid '" .. field_name .. "' — must not contain control characters.")
  end
  local without_nbsp = val:gsub("\194\160", " ")
  if not without_nbsp:match("%S") then
    fail_closed("paymos: Invalid '" .. field_name .. "' — must not be blank.")
  end
  if #val > max_len then
    fail_closed("paymos: Invalid '" .. field_name .. "' — must be at most " .. max_len .. " bytes.")
  end
  return val
end

--- Check whether a lowercased URL candidate contains forbidden Paymos secret key patterns.
---@param lower_candidate string
---@return boolean
local function contains_secret_in_url(lower_candidate)
  for _, forbidden in ipairs(SECRET_URL_PATTERNS) do
    if lower_candidate:find(forbidden, 1, true) then
      return true
    end
  end
  for _, pattern in ipairs(SECRET_QUERY_KEY_PATTERNS) do
    if lower_candidate:find(pattern) then
      return true
    end
  end
  return false
end

--- Strictly validate a Paymos HTTPS URL on `paymos.io` or `*.paymos.io`.
--- Rejects non-HTTPS schemes, credentials (`@`), ports, IP literals, backslashes,
--- whitespace/control chars, percent-encoded control chars, arbitrary third-party hosts,
--- and raw or percent-encoded secret/payout/webhook keys.
---@param val string|nil
---@param field_name string
---@return string
local function validate_paymos_url(val, field_name)
  if val == nil or val == "" then
    fail_closed("paymos: Missing required '" .. field_name .. "' URL.")
  end
  if #val > 2048 then
    fail_closed("paymos: Invalid '" .. field_name .. "' — URL exceeds 2048 characters.")
  end

  -- Reject whitespace, control characters, non-ASCII bytes, backslashes, quotes, and angle brackets.
  for i = 1, #val do
    local b = string.byte(val, i)
    if
      b <= 0x20
      or b >= 0x7F
      or b == 0x5C -- \
      or b == 0x3C -- <
      or b == 0x3E -- >
      or b == 0x22 -- "
      or b == 0x27 -- '
      or b == 0x60 -- `
    then
      fail_closed("paymos: Invalid '" .. field_name .. "' — URL contains disallowed characters or whitespace.")
    end
  end

  if val:sub(1, 8) ~= "https://" then
    fail_closed("paymos: Invalid '" .. field_name .. "' — URL must use https:// on paymos.io or *.paymos.io.")
  end

  local rest_after_scheme = val:sub(9)
  local sep_pos = rest_after_scheme:find("[/?#]")
  local authority, remainder
  if sep_pos then
    authority = rest_after_scheme:sub(1, sep_pos - 1)
    remainder = rest_after_scheme:sub(sep_pos)
  else
    authority = rest_after_scheme
    remainder = ""
  end

  if authority == "" then
    fail_closed("paymos: Invalid '" .. field_name .. "' — URL host is empty.")
  end
  if authority:find("@", 1, true) then
    fail_closed("paymos: Invalid '" .. field_name .. "' — embedded credentials (@) are not allowed in URLs.")
  end
  if authority:find(":", 1, true) or authority:find("[", 1, true) or authority:find("]", 1, true) then
    fail_closed("paymos: Invalid '" .. field_name .. "' — custom ports and IPv6 literals are not allowed in Paymos URLs.")
  end

  local host = authority:lower()
  if #host > 253 or host:sub(1, 1) == "." or host:sub(-1) == "." or host:find("..", 1, true) then
    fail_closed("paymos: Invalid '" .. field_name .. "' — malformed hostname.")
  end

  -- Validate every DNS label per RFC 1123 and block IP literals.
  local all_numeric = true
  for label in (host .. "."):gmatch("([^.]+)%.") do
    if #label < 1 or #label > 63 then
      fail_closed("paymos: Invalid '" .. field_name .. "' — malformed hostname label.")
    end
    if not (label:match("^[a-z0-9]$") or label:match("^[a-z0-9][a-z0-9-]*[a-z0-9]$")) then
      fail_closed("paymos: Invalid '" .. field_name .. "' — hostname contains invalid characters.")
    end
    if not label:match("^[0-9]+$") then
      all_numeric = false
    end
  end
  if all_numeric then
    fail_closed("paymos: Invalid '" .. field_name .. "' — IP literal hosts are not allowed.")
  end

  local is_allowed_host = (host == "paymos.io") or (#host > 10 and host:sub(-10) == ".paymos.io")
  if not is_allowed_host then
    fail_closed("paymos: Invalid '" .. field_name .. "' — URL host must be paymos.io or a *.paymos.io subdomain.")
  end

  -- Bounded fixpoint percent-decoding (up to MAX_DECODE_PASSES = 5) to block
  -- multi-encoded control chars, U+2028/U+2029, secret smuggling, and deeper nesting.
  local cur = val
  for _ = 1, MAX_DECODE_PASSES do
    if has_percent_encoded_control(cur) or has_control_chars(cur) then
      fail_closed("paymos: Invalid '" .. field_name .. "' — percent-encoded control characters are not allowed in URLs.")
    end
    if contains_secret_in_url(cur:lower()) then
      fail_closed(
        "paymos: Security error — '" .. field_name .. "' URL must never contain a secret, payout, or webhook key."
      )
    end
    local next_val = percent_decode_once(cur)
    if next_val == cur then
      break
    end
    cur = next_val
  end

  if has_percent_encoded_control(cur) or has_control_chars(cur) then
    fail_closed("paymos: Invalid '" .. field_name .. "' — percent-encoded control characters are not allowed in URLs.")
  end
  if contains_secret_in_url(cur:lower()) then
    fail_closed(
      "paymos: Security error — '" .. field_name .. "' URL must never contain a secret, payout, or webhook key."
    )
  end
  if percent_decode_once(cur) ~= cur then
    fail_closed("paymos: Invalid '" .. field_name .. "' — excessive nested percent-encoding is not allowed in URLs.")
  end

  return "https://" .. host .. remainder
end

--- Determine whether the active Quarto output format is HTML-based (HTML, RevealJS, EPUB, Email).
---@return boolean
local function is_html_format()
  if quarto and quarto.doc and quarto.doc.is_format then
    if quarto.doc.is_format("html") or quarto.doc.is_format("html:js") or quarto.doc.is_format("revealjs") then
      return true
    end
  end
  return false
end

--- Determine whether the active Quarto format supports interactive HTML + JS
--- (HTML websites/blogs/books and RevealJS presentations, excluding HTML email).
---@return boolean
local function is_interactive_html()
  if quarto and quarto.doc and quarto.doc.is_format then
    if quarto.doc.is_format("email") then
      return false
    end
    if quarto.doc.is_format("html:js") or quarto.doc.is_format("revealjs") then
      return true
    end
  end
  return false
end

--- Register the extension's JS and CSS HTML dependency (deduplicated by Quarto).
local function ensure_html_dependency()
  if dependency_registered then
    return
  end
  if quarto and quarto.doc and quarto.doc.add_html_dependency then
    quarto.doc.add_html_dependency({
      name = EXTENSION_NAME,
      version = EXTENSION_VERSION,
      scripts = { "paymos-quarto.js" },
      stylesheets = { "paymos-quarto.css" },
    })
    dependency_registered = true
  end
end

--- Validate and normalize all button options shared by paymos-button and paymos-card.
---@param kwargs any
---@param meta any
---@return table
local function parse_button_config(kwargs, meta)
  local api_key = validate_api_key(resolve_opt(kwargs, meta, "api-key", true))

  local raw_price_id = resolve_opt(kwargs, meta, "price-id", false)
  local price_id = raw_price_id and validate_price_id(raw_price_id) or nil

  local raw_project_id = resolve_opt(kwargs, meta, "project-id", true)
  local project_id = raw_project_id and validate_project_id(raw_project_id) or nil

  -- Validate currency BEFORE amount so amount precision is checked against currency minor units.
  local raw_currency = resolve_opt(kwargs, meta, "currency", true)
  local currency = raw_currency and validate_currency(raw_currency) or nil
  local effective_currency = currency or "USD"

  local raw_amount = resolve_opt(kwargs, meta, "amount", false)
  local amount = raw_amount and validate_amount(raw_amount, effective_currency) or nil

  local raw_client_id = resolve_opt(kwargs, meta, "client-id", false)
  local client_id = raw_client_id and validate_text(raw_client_id, 128, "client-id") or nil

  local raw_label = resolve_opt(kwargs, meta, "label", true)
  local label = raw_label and validate_text(raw_label, 120, "label") or DEFAULT_LABEL

  local raw_mode = resolve_opt(kwargs, meta, "mode", true)
  local mode = raw_mode and validate_enum(raw_mode, { iframe = true, redirect = true }, "mode", "'iframe' or 'redirect'")
    or nil

  local raw_width = resolve_opt(kwargs, meta, "width", true)
  local width = raw_width and validate_enum(raw_width, { auto = true, full = true }, "width", "'auto' or 'full'") or nil

  local raw_accent = resolve_opt(kwargs, meta, "accent-color", true)
  local accent_color = raw_accent and validate_hex_color(raw_accent, "accent-color") or nil

  local raw_text_color = resolve_opt(kwargs, meta, "text-color", true)
  local text_color = raw_text_color and validate_hex_color(raw_text_color, "text-color") or nil

  local raw_radius = resolve_opt(kwargs, meta, "radius", true)
  local radius = raw_radius and validate_int_range(raw_radius, 0, 32, "radius") or nil

  local raw_target = resolve_opt(kwargs, meta, "target", true)
  local target = raw_target
      and validate_enum(raw_target, { _self = true, _blank = true }, "target", "'_self' or '_blank'")
    or nil

  local raw_pos_url = resolve_opt(kwargs, meta, "pos-url", true)
  local pos_url = raw_pos_url and validate_paymos_url(raw_pos_url, "pos-url") or nil

  local raw_fallback_url = resolve_opt(kwargs, meta, "fallback-url", true)
  local fallback_url = raw_fallback_url and validate_paymos_url(raw_fallback_url, "fallback-url") or nil

  local raw_frame_title = resolve_opt(kwargs, meta, "frame-title", true)
  local frame_title = raw_frame_title and validate_text(raw_frame_title, 160, "frame-title") or nil

  local raw_aria_label = resolve_opt(kwargs, meta, "aria-label", true)
  local aria_label = raw_aria_label and validate_text(raw_aria_label, 160, "aria-label") or nil

  local raw_close_label = resolve_opt(kwargs, meta, "close-label", true)
  local close_label = raw_close_label and validate_text(raw_close_label, 120, "close-label") or nil

  local raw_auto_close = resolve_opt(kwargs, meta, "auto-close-delay", true)
  local auto_close_delay = raw_auto_close and validate_int_range(raw_auto_close, 0, 60000, "auto-close-delay") or nil

  local raw_timeout = resolve_opt(kwargs, meta, "timeout", true)
  local timeout = raw_timeout and validate_int_range(raw_timeout, 1000, 120000, "timeout") or nil

  local raw_haptics = resolve_opt(kwargs, meta, "haptics", true)
  local haptics = nil
  if raw_haptics ~= nil then
    haptics = validate_bool(raw_haptics, "haptics")
  end

  local raw_debug = resolve_opt(kwargs, meta, "debug", true)
  local debug = nil
  if raw_debug ~= nil then
    debug = validate_bool(raw_debug, "debug")
  end

  -- Enforce Paymos Low-Code SDK completeness contract:
  -- Require price-id OR (project-id AND (amount OR pos-url)).
  if not price_id then
    if not project_id then
      fail_closed(
        "paymos: Incomplete payment configuration — specify 'price-id', or provide 'project-id' together with 'amount' or 'pos-url'."
      )
    end
    if not amount and not pos_url then
      fail_closed(
        "paymos: Incomplete payment configuration — when 'price-id' is omitted, provide 'amount' or 'pos-url' alongside 'project-id'."
      )
    end
  end

  -- Build canonical PaymosWidget.mount(...) options (snake_case).
  local sdk_options = {
    api_key = api_key,
    label = label,
  }

  if price_id then
    sdk_options.price_id = price_id
  else
    sdk_options.project_id = project_id
    if amount then
      sdk_options.amount = amount
      sdk_options.currency = effective_currency
    elseif currency then
      sdk_options.currency = currency
    end
  end

  if client_id then
    sdk_options.client_id = client_id
  end
  if mode then
    sdk_options.mode = mode
  end
  if width then
    sdk_options.width = width
  end
  if accent_color then
    sdk_options.accent_color = accent_color
  end
  if text_color then
    sdk_options.text_color = text_color
  end
  if radius ~= nil then
    sdk_options.radius = radius
  end
  if target then
    sdk_options.target = target
  end
  if pos_url then
    sdk_options.pos_url = pos_url
  end
  if frame_title then
    sdk_options.frame_title = frame_title
  end
  if aria_label then
    sdk_options.aria_label = aria_label
  end
  if close_label then
    sdk_options.close_label = close_label
  end
  if auto_close_delay ~= nil then
    sdk_options.auto_close_delay = auto_close_delay
  end
  if timeout ~= nil then
    sdk_options.timeout = timeout
  end
  if haptics ~= nil then
    sdk_options.haptics = haptics
  end
  if debug ~= nil then
    sdk_options.debug = debug
  end

  return {
    sdk_options = sdk_options,
    label = label,
    amount = amount,
    currency = effective_currency,
    price_id = price_id,
    effective_fallback_url = fallback_url or pos_url,
  }
end

--- Build the inner mount HTML markup + script-safe JSON config block.
--- Uses strictly phrasing <span> markup when is_inline is true (valid HTML5 inside <p>).
---@param cfg table
---@param is_inline boolean
---@return string
local function build_button_html(cfg, is_inline)
  mount_counter = mount_counter + 1
  local mount_id = "paymos-quarto-mount-" .. tostring(mount_counter)

  local payload = {
    mount_id = mount_id,
    options = cfg.sdk_options,
  }
  if cfg.effective_fallback_url then
    payload.fallback_url = cfg.effective_fallback_url
  end

  local json_payload = encode_json(payload)
  local noscript_html
  if cfg.effective_fallback_url then
    noscript_html = '<noscript><a class="paymos-quarto-fallback paymos-quarto-fallback__link" href="'
      .. escape_html(cfg.effective_fallback_url)
      .. '" target="_blank" rel="noopener noreferrer">'
      .. escape_html(cfg.label)
      .. "</a></noscript>"
  else
    noscript_html = '<noscript><span class="paymos-quarto-fallback paymos-quarto-fallback__text">'
      .. escape_html(cfg.label)
      .. " (JavaScript required)</span></noscript>"
  end

  local tag = is_inline and "span" or "div"
  local wrapper_class = is_inline and "paymos-quarto-widget paymos-quarto-widget--inline" or "paymos-quarto-widget"
  local mount_class = (cfg.sdk_options.width == "full" and not is_inline)
      and "paymos-quarto-mount paymos-quarto-mount--full"
    or "paymos-quarto-mount"

  return "<"
    .. tag
    .. ' class="'
    .. wrapper_class
    .. '"><'
    .. tag
    .. ' id="'
    .. mount_id
    .. '" class="'
    .. mount_class
    .. '" data-paymos-mount-id="'
    .. mount_id
    .. '">'
    .. noscript_html
    .. "</"
    .. tag
    .. '><script type="application/json" class="paymos-quarto-config" data-paymos-for="'
    .. mount_id
    .. '">'
    .. json_payload
    .. "</script></"
    .. tag
    .. ">"
end

--- Build a clean native Pandoc fallback element for non-interactive formats
--- (PDF, LaTeX, Typst, DOCX, EPUB, GFM, Markdown, Email).
--- Never attaches HTML classes/attributes on non-HTML formats so Pandoc GFM
--- emits pure Markdown without raw HTML leakage.
---@param cfg table
---@param context string|nil
---@return any
local function build_button_non_html(cfg, context)
  local link_label = cfg.label
  if not cfg.price_id and cfg.amount then
    link_label = cfg.label .. " (" .. cfg.amount .. " " .. cfg.currency .. ")"
  end

  local inline_node
  if cfg.effective_fallback_url then
    local link_attr = is_html_format() and pandoc.Attr("", { "paymos-quarto-link" }, {}) or pandoc.Attr()
    inline_node = pandoc.Link({ pandoc.Str(link_label) }, cfg.effective_fallback_url, "", link_attr)
  else
    inline_node = pandoc.Emph({
      pandoc.Str(link_label .. " — interactive crypto checkout available in the HTML edition."),
    })
  end

  if context == "block" then
    return pandoc.Para({ inline_node })
  end
  return inline_node
end

--- Shortcode: {{< paymos-button >}}
local function paymos_button(_args, kwargs, meta, _raw_args, context)
  local cfg = parse_button_config(kwargs, meta)

  if context == "text" then
    return cfg.effective_fallback_url or cfg.label
  end

  if is_interactive_html() then
    ensure_html_dependency()
    local is_inline = (context ~= "block")
    local html = build_button_html(cfg, is_inline)
    if is_inline then
      return pandoc.RawInline("html", html)
    end
    return pandoc.RawBlock("html", html)
  end

  return build_button_non_html(cfg, context)
end

--- Shortcode: {{< paymos-card >}}
local function paymos_card(_args, kwargs, meta, _raw_args, context)
  local cfg = parse_button_config(kwargs, meta)

  local raw_title = read_kwarg(kwargs, "title")
  local title = raw_title and validate_text(raw_title, 160, "title") or DEFAULT_CARD_TITLE

  local raw_description = read_kwarg(kwargs, "description")
  local description = raw_description and validate_text(raw_description, 600, "description") or nil

  local raw_price_display = read_kwarg(kwargs, "price-display")
  local price_display = raw_price_display and validate_text(raw_price_display, 64, "price-display") or nil

  local raw_badge = read_kwarg(kwargs, "badge")
  local badge = raw_badge and validate_text(raw_badge, 48, "badge") or nil

  if context == "text" then
    return cfg.effective_fallback_url or title
  end

  if is_interactive_html() then
    ensure_html_dependency()
    local is_inline = (context ~= "block")
    local button_html = build_button_html(cfg, is_inline)

    if is_inline then
      -- Strictly valid HTML5 phrasing elements for inline context (never <div> or <p>).
      local parts = { '<span class="paymos-quarto-card paymos-quarto-card--inline">' }
      parts[#parts + 1] = '<span class="paymos-quarto-card__header">'
      if badge then
        parts[#parts + 1] = '<span class="paymos-quarto-card__badge">' .. escape_html(badge) .. "</span>"
      end
      parts[#parts + 1] = '<span class="paymos-quarto-card__title-row">'
      parts[#parts + 1] = '<span class="paymos-quarto-card__title">' .. escape_html(title) .. "</span>"
      if price_display then
        parts[#parts + 1] = '<span class="paymos-quarto-card__price">' .. escape_html(price_display) .. "</span>"
      end
      parts[#parts + 1] = "</span></span>"

      if description then
        parts[#parts + 1] = '<span class="paymos-quarto-card__description">' .. escape_html(description) .. "</span>"
      end

      parts[#parts + 1] = '<span class="paymos-quarto-card__action">' .. button_html .. "</span>"
      parts[#parts + 1] = "</span>"
      return pandoc.RawInline("html", table.concat(parts))
    end

    local parts = { '<div class="paymos-quarto-card">' }
    parts[#parts + 1] = '<div class="paymos-quarto-card__header">'
    if badge then
      parts[#parts + 1] = '<span class="paymos-quarto-card__badge">' .. escape_html(badge) .. "</span>"
    end
    parts[#parts + 1] = '<div class="paymos-quarto-card__title-row">'
    parts[#parts + 1] = '<div class="paymos-quarto-card__title">' .. escape_html(title) .. "</div>"
    if price_display then
      parts[#parts + 1] = '<div class="paymos-quarto-card__price">' .. escape_html(price_display) .. "</div>"
    end
    parts[#parts + 1] = "</div></div>"

    if description then
      parts[#parts + 1] = '<p class="paymos-quarto-card__description">' .. escape_html(description) .. "</p>"
    end

    parts[#parts + 1] = '<div class="paymos-quarto-card__action">' .. button_html .. "</div>"
    parts[#parts + 1] = "</div>"

    return pandoc.RawBlock("html", table.concat(parts))
  end

  -- Clean native Pandoc AST fallback without HTML-only classes/wrappers.
  local header_inlines = { pandoc.Strong({ pandoc.Str(title) }) }
  if price_display then
    header_inlines[#header_inlines + 1] = pandoc.Str(" — " .. price_display)
  end
  if badge then
    header_inlines[#header_inlines + 1] = pandoc.Str(" [" .. badge .. "]")
  end

  local action_inline = build_button_non_html(cfg, "inline")

  if context ~= "block" then
    local inlines = {}
    for _, el in ipairs(header_inlines) do
      inlines[#inlines + 1] = el
    end
    if description then
      inlines[#inlines + 1] = pandoc.Str(": " .. description)
    end
    inlines[#inlines + 1] = pandoc.Str(" ")
    inlines[#inlines + 1] = action_inline
    return pandoc.Inlines(inlines)
  end

  local blocks = { pandoc.Para(header_inlines) }
  if description then
    blocks[#blocks + 1] = pandoc.Para({ pandoc.Str(description) })
  end
  blocks[#blocks + 1] = pandoc.Para({ action_inline })
  return pandoc.Blocks(blocks)
end

--- Shortcode: {{< paymos-link >}}
local function paymos_link(args, kwargs, _meta, _raw_args, context)
  local raw_url = read_kwarg(kwargs, "url")
  if not raw_url and is_container(args) then
    local first_arg = safe_get(args, 1)
    if first_arg ~= nil then
      raw_url = stringify_opt(first_arg)
    end
  end
  local url = validate_paymos_url(raw_url, "url")

  local raw_label = read_kwarg(kwargs, "label")
  local label = raw_label and validate_text(raw_label, 120, "label") or DEFAULT_LINK_LABEL

  local raw_new_tab = read_kwarg(kwargs, "new-tab")
  local new_tab = false
  if raw_new_tab ~= nil then
    new_tab = validate_bool(raw_new_tab, "new-tab")
  end

  if context == "text" then
    return url
  end

  local link_attr
  if is_html_format() then
    local attrs = {}
    if new_tab then
      attrs = {
        { "target", "_blank" },
        { "rel", "noopener noreferrer" },
      }
    end
    link_attr = pandoc.Attr("", { "paymos-quarto-link" }, attrs)
  else
    -- Empty Attr on non-HTML formats (GFM, Markdown, PDF, Typst, DOCX) avoids raw HTML anchors.
    link_attr = pandoc.Attr()
  end

  return pandoc.Link({ pandoc.Str(label) }, url, "", link_attr)
end

return {
  ["paymos-button"] = paymos_button,
  ["paymos-card"] = paymos_card,
  ["paymos-link"] = paymos_link,
}
