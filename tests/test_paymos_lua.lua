#!/usr/bin/env lua5.4
--- Comprehensive Lua 5.4 unit & security test suite for _extensions/paymos/paymos.lua
--- Uses a faithful Pandoc/Quarto Lua AST + shortcode runtime mock.

local passed = 0
local failed = 0
local failures = {}

-- ---------------------------------------------------------------------------
-- Faithful Pandoc / Quarto Lua Runtime Mock
-- ---------------------------------------------------------------------------
local mock_state = {
  formats = { ["html"] = true, ["html:js"] = true },
  dependencies = {},
}

local function stringify(val)
  if val == nil then
    return ""
  end
  local t = type(val)
  if t == "string" then
    return val
  elseif t == "number" then
    return tostring(val)
  elseif t == "boolean" then
    return val and "true" or "false"
  elseif t == "table" or t == "userdata" then
    if val.t == "Str" then
      return val.text or ""
    elseif val.t == "Space" then
      return " "
    elseif val.t == "RawInline" or val.t == "RawBlock" then
      return val.text or ""
    elseif val.content then
      return stringify(val.content)
    else
      local parts = {}
      for i = 1, #val do
        parts[#parts + 1] = stringify(val[i])
      end
      return table.concat(parts)
    end
  end
  return ""
end

local function make_list_node(tag, items)
  local node = { t = tag }
  for i = 1, #(items or {}) do
    node[i] = items[i]
  end
  return node
end

_G.pandoc = {
  Attr = function(id, classes, attributes)
    return {
      t = "Attr",
      identifier = id or "",
      classes = classes or {},
      attributes = attributes or {},
    }
  end,
  Str = function(text)
    return { t = "Str", text = tostring(text) }
  end,
  Space = function()
    return { t = "Space" }
  end,
  Strong = function(content)
    return { t = "Strong", content = content }
  end,
  Emph = function(content)
    return { t = "Emph", content = content }
  end,
  Span = function(content, attr)
    return { t = "Span", content = content, attr = attr }
  end,
  Link = function(content, target, title, attr)
    return { t = "Link", content = content, target = target, title = title or "", attr = attr }
  end,
  Para = function(content)
    return { t = "Para", content = content }
  end,
  Div = function(content, attr)
    return { t = "Div", content = content, attr = attr }
  end,
  Blocks = function(items)
    return make_list_node("Blocks", items)
  end,
  Inlines = function(items)
    return make_list_node("Inlines", items)
  end,
  RawBlock = function(format, text)
    return { t = "RawBlock", format = format, text = text }
  end,
  RawInline = function(format, text)
    return { t = "RawInline", format = format, text = text }
  end,
  utils = {
    stringify = stringify,
  },
}

_G.quarto = {
  doc = {
    is_format = function(fmt)
      return mock_state.formats[fmt] == true
    end,
    add_html_dependency = function(dep)
      mock_state.dependencies[#mock_state.dependencies + 1] = dep
    end,
  },
}

--- Build a Quarto-like kwargs table (missing keys return empty Pandoc Inlines table).
local function make_kwargs(raw)
  local wrapped = {}
  for k, v in pairs(raw or {}) do
    if type(v) == "string" then
      wrapped[k] = { pandoc.Str(v) }
    else
      wrapped[k] = v
    end
  end
  return setmetatable(wrapped, {
    __index = function()
      return {}
    end,
  })
end

--- Build a Quarto-like dotted-proxy meta table.
local function make_dotted_meta(flat)
  return setmetatable({}, {
    __index = function(_, key)
      local v = flat[key]
      if v == nil then
        return nil
      end
      if type(v) == "string" then
        return { pandoc.Str(v) }
      end
      return v
    end,
  })
end

local function load_fresh_extension(formats)
  mock_state.formats = formats or { ["html"] = true, ["html:js"] = true }
  mock_state.dependencies = {}
  return assert(loadfile("_extensions/paymos/paymos.lua"))()
end

-- ---------------------------------------------------------------------------
-- Test Harness Helpers
-- ---------------------------------------------------------------------------
local function assert_eq(actual, expected, msg)
  if actual ~= expected then
    error(
      (msg or "assert_eq failed") .. "\n  expected: " .. tostring(expected) .. "\n  actual:   " .. tostring(actual),
      2
    )
  end
end

local function assert_contains(haystack, needle, msg)
  if type(haystack) ~= "string" or not haystack:find(needle, 1, true) then
    error(
      (msg or "expected substring") .. "\n  needle:   " .. tostring(needle) .. "\n  haystack: " .. tostring(haystack),
      2
    )
  end
end

local function assert_not_contains(haystack, needle, msg)
  if type(haystack) == "string" and haystack:find(needle, 1, true) then
    error(
      (msg or "did not expect substring")
        .. "\n  needle:   "
        .. tostring(needle)
        .. "\n  haystack: "
        .. tostring(haystack),
      2
    )
  end
end

local function assert_errors(fn, pattern, msg)
  local ok, err = pcall(fn)
  if ok then
    error((msg or "expected function to error") .. " (succeeded unexpectedly)", 2)
  end
  if pattern and not tostring(err):find(pattern, 1, true) then
    error(
      (msg or "error message mismatch")
        .. "\n  expected substring: "
        .. pattern
        .. "\n  actual error:       "
        .. tostring(err),
      2
    )
  end
end

local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
  else
    failed = failed + 1
    failures[#failures + 1] = { name = name, err = tostring(err) }
    io.stderr:write("FAIL: " .. name .. "\n  " .. tostring(err) .. "\n")
  end
end

local VALID_PK = "pk_test_demo12345678"
local VALID_PK_LIVE = "pk_live_prod98765432"
local VALID_TERMINAL_URL = "https://paymos.io/terminal?key=pk_test_demo12345678&pid=prj_terminal_demo1234"
local VALID_CHECKOUT_URL = "https://checkout.paymos.io/invoice/inv_demo12345678"

-- ---------------------------------------------------------------------------
-- 1. Module Export Hygiene
-- ---------------------------------------------------------------------------
test("exports only the three documented shortcodes", function()
  local ext = load_fresh_extension()
  local names = {}
  for k, v in pairs(ext) do
    assert_eq(type(v), "function", "exported handler must be function: " .. tostring(k))
    names[#names + 1] = k
  end
  table.sort(names)
  assert_eq(#names, 3, "expected exactly 3 exported shortcodes")
  assert_eq(names[1], "paymos-button")
  assert_eq(names[2], "paymos-card")
  assert_eq(names[3], "paymos-link")
end)

-- ---------------------------------------------------------------------------
-- 2. paymos-button: HTML, RevealJS, YAML defaults, inline/block/text contexts
-- ---------------------------------------------------------------------------
test("paymos-button fixed price-id renders RawBlock, registers HTML dep once, increments mount ids", function()
  local ext = load_fresh_extension({ ["html"] = true, ["html:js"] = true })
  local out1 = ext["paymos-button"]({}, make_kwargs({
    ["api-key"] = VALID_PK_LIVE,
    ["price-id"] = "price_ebook_01",
    label = "Buy Digital Edition",
  }), {}, {}, "block")

  assert_eq(out1.t, "RawBlock")
  assert_eq(out1.format, "html")
  assert_contains(out1.text, 'id="paymos-quarto-mount-1"')
  assert_contains(out1.text, 'data-paymos-mount-id="paymos-quarto-mount-1"')
  assert_contains(out1.text, 'type="application/json" class="paymos-quarto-config" data-paymos-for="paymos-quarto-mount-1"')
  assert_contains(out1.text, '"api_key":"' .. VALID_PK_LIVE .. '"')
  assert_contains(out1.text, '"price_id":"price_ebook_01"')
  assert_contains(out1.text, '"label":"Buy Digital Edition"')
  assert_contains(out1.text, "<noscript>")
  assert_eq(#mock_state.dependencies, 1)
  assert_eq(mock_state.dependencies[1].name, "paymos-quarto")
  assert_eq(mock_state.dependencies[1].version, "1.0.0")
  assert_eq(mock_state.dependencies[1].scripts[1], "paymos-quarto.js")
  assert_eq(mock_state.dependencies[1].stylesheets[1], "paymos-quarto.css")

  local out2 = ext["paymos-button"]({}, make_kwargs({
    ["api-key"] = VALID_PK,
    ["price-id"] = "price_pro_02",
  }), {}, {}, "block")
  assert_contains(out2.text, 'id="paymos-quarto-mount-2"')
  assert_eq(#mock_state.dependencies, 1, "dependency should only be registered once")
end)

test("paymos-button open amount with all optional kwargs serializes canonical snake_case options", function()
  local ext = load_fresh_extension({ ["html"] = true, ["html:js"] = true })
  local out = ext["paymos-button"]({}, make_kwargs({
    ["api-key"] = VALID_PK,
    ["project-id"] = "prj_demo1234",
    amount = "19.99",
    currency = "EUR",
    ["client-id"] = "reader-42",
    label = "Sponsor Research",
    mode = "redirect",
    width = "full",
    ["accent-color"] = "#0Af",
    ["text-color"] = "#FFFFFF",
    radius = "24",
    target = "_blank",
    ["pos-url"] = VALID_TERMINAL_URL,
    ["frame-title"] = "Custom Frame",
    ["aria-label"] = "Custom Dialog",
    ["close-label"] = "Dismiss",
    ["auto-close-delay"] = "5000",
    timeout = "45000",
    haptics = "false",
    debug = "true",
  }), {}, {}, "block")

  assert_eq(out.t, "RawBlock")
  assert_contains(out.text, "paymos-quarto-mount--full")
  assert_contains(out.text, '"project_id":"prj_demo1234"')
  assert_contains(out.text, '"amount":"19.99"')
  assert_contains(out.text, '"currency":"EUR"')
  assert_contains(out.text, '"client_id":"reader-42"')
  assert_contains(out.text, '"mode":"redirect"')
  assert_contains(out.text, '"width":"full"')
  assert_contains(out.text, '"accent_color":"#0af"')
  assert_contains(out.text, '"text_color":"#ffffff"')
  assert_contains(out.text, '"radius":24')
  assert_contains(out.text, '"target":"_blank"')
  assert_contains(out.text, '"frame_title":"Custom Frame"')
  assert_contains(out.text, '"aria_label":"Custom Dialog"')
  assert_contains(out.text, '"close_label":"Dismiss"')
  assert_contains(out.text, '"auto_close_delay":5000')
  assert_contains(out.text, '"timeout":45000')
  assert_contains(out.text, '"haptics":false')
  assert_contains(out.text, '"debug":true')
  assert_contains(
    out.text,
    '<noscript><a class="paymos-quarto-fallback paymos-quarto-fallback__link" href="https://paymos.io/terminal?key=pk_test_demo12345678&amp;pid=prj_terminal_demo1234"'
  )
end)

test("paymos-button allows project-id + pos-url without amount or price-id", function()
  local ext = load_fresh_extension({ ["html"] = true, ["html:js"] = true })
  local out = ext["paymos-button"]({}, make_kwargs({
    ["api-key"] = VALID_PK,
    ["project-id"] = "prj_demo1234",
    ["pos-url"] = VALID_TERMINAL_URL,
  }), {}, {}, "block")
  assert_contains(out.text, '"project_id":"prj_demo1234"')
  assert_contains(
    out.text,
    '"pos_url":"https:\\/\\/paymos.io\\/terminal?key=pk_test_demo12345678\\u0026pid=prj_terminal_demo1234"'
  )
end)

test("paymos-button inherits nested YAML paymos: metadata and overrides per shortcode", function()
  local ext = load_fresh_extension({ ["html"] = true, ["html:js"] = true })
  local meta = {
    paymos = {
      ["api-key"] = { pandoc.Str(VALID_PK) },
      ["project-id"] = { pandoc.Str("prj_meta_99") },
      currency = { pandoc.Str("GBP") },
      mode = { pandoc.Str("redirect") },
      ["accent-color"] = { pandoc.Str("#123456") },
      ["text-color"] = { pandoc.Str("#fefefe") },
      radius = 12,
      ["auto-close-delay"] = 3000,
      timeout = 25000,
      haptics = false,
      ["frame-title"] = { pandoc.Str("Meta Frame") },
      ["aria-label"] = { pandoc.Str("Meta Dialog") },
      ["close-label"] = { pandoc.Str("Meta Close") },
    },
  }
  local out = ext["paymos-button"]({}, make_kwargs({
    amount = "42.50",
    mode = "iframe",
    radius = "8",
  }), meta, {}, "block")

  assert_contains(out.text, '"api_key":"' .. VALID_PK .. '"')
  assert_contains(out.text, '"project_id":"prj_meta_99"')
  assert_contains(out.text, '"currency":"GBP"')
  assert_contains(out.text, '"mode":"iframe"')
  assert_contains(out.text, '"radius":8')
  assert_contains(out.text, '"accent_color":"#123456"')
  assert_contains(out.text, '"text_color":"#fefefe"')
  assert_contains(out.text, '"auto_close_delay":3000')
  assert_contains(out.text, '"timeout":25000')
  assert_contains(out.text, '"haptics":false')
  assert_contains(out.text, '"frame_title":"Meta Frame"')
  assert_contains(out.text, '"aria_label":"Meta Dialog"')
  assert_contains(out.text, '"close_label":"Meta Close"')
end)

test("paymos-button inherits Quarto dotted-proxy metadata keys (including 3-decimal KWD)", function()
  local ext = load_fresh_extension({ ["html"] = true, ["revealjs"] = true })
  local meta = make_dotted_meta({
    ["paymos.api-key"] = VALID_PK,
    ["paymos.project-id"] = "prj_dotted_01",
    ["paymos.currency"] = "KWD",
    ["paymos.haptics"] = false,
  })
  local out = ext["paymos-button"]({}, make_kwargs({
    amount = "12.345",
  }), meta, {}, "block")

  assert_eq(out.t, "RawBlock")
  assert_contains(out.text, '"amount":"12.345"')
  assert_contains(out.text, '"currency":"KWD"')
  assert_contains(out.text, '"project_id":"prj_dotted_01"')
  assert_contains(out.text, '"haptics":false')
  assert_eq(#mock_state.dependencies, 1)
end)

test("[H3] paymos-button emits phrasing <span> in inline and nil contexts and plain text in text context", function()
  local ext = load_fresh_extension({ ["html"] = true, ["html:js"] = true })
  for _, ctx in ipairs({ "inline", nil }) do
    local inline_out = ext["paymos-button"]({}, make_kwargs({
      ["api-key"] = VALID_PK,
      ["price-id"] = "price_inline_1",
    }), {}, {}, ctx)
    assert_eq(inline_out.t, "RawInline")
    assert_contains(inline_out.text, '<span class="paymos-quarto-widget paymos-quarto-widget--inline">')
    assert_not_contains(inline_out.text, "<div")
    assert_not_contains(inline_out.text, "<p")
  end

  local text_out = ext["paymos-button"]({}, make_kwargs({
    ["api-key"] = VALID_PK,
    ["price-id"] = "price_inline_1",
    ["fallback-url"] = VALID_CHECKOUT_URL,
  }), {}, {}, "text")
  assert_eq(text_out, VALID_CHECKOUT_URL)
end)

test("[H1] non-HTML formats emit pure native Pandoc AST with empty Attr (zero raw HTML in GFM/PDF/Typst/DOCX)", function()
  for _, fmt in ipairs({ "pdf", "latex", "typst", "docx", "gfm", "markdown" }) do
    local ext = load_fresh_extension({ [fmt] = true })

    local with_fallback = ext["paymos-button"]({}, make_kwargs({
      ["api-key"] = VALID_PK,
      ["project-id"] = "prj_demo1234",
      amount = "25.00",
      currency = "USD",
      label = "Donate",
      ["fallback-url"] = VALID_TERMINAL_URL,
    }), {}, {}, "block")
    assert_eq(with_fallback.t, "Para", fmt .. " block should return Para")
    local link = with_fallback.content[1]
    assert_eq(link.t, "Link", fmt .. " fallback should be native Link")
    assert_eq(link.target, VALID_TERMINAL_URL)
    assert_eq(stringify(link.content), "Donate (25.00 USD)")
    assert_eq(#link.attr.classes, 0, fmt .. " link must have empty classes (no raw <a> in GFM)")
    assert_eq(#link.attr.attributes, 0, fmt .. " link must have empty attributes")
    assert_eq(#mock_state.dependencies, 0, fmt .. " must not register HTML dependency")

    local without_fallback = ext["paymos-button"]({}, make_kwargs({
      ["api-key"] = VALID_PK,
      ["price-id"] = "price_ebook_01",
      label = "Buy eBook",
    }), {}, {}, "inline")
    assert_eq(without_fallback.t, "Emph", fmt .. " inline without fallback should return plain Emph (no classed Span)")
    assert_contains(stringify(without_fallback), "Buy eBook")
    assert_not_contains(stringify(without_fallback), "<div")
    assert_not_contains(stringify(without_fallback), "<span")
    assert_not_contains(stringify(without_fallback), "<script")

    -- paymos-link on non-HTML must also have empty Attr even when new-tab=true
    local pure_link = ext["paymos-link"]({}, make_kwargs({
      url = VALID_TERMINAL_URL,
      label = "Terminal",
      ["new-tab"] = "true",
    }), {}, {}, "inline")
    assert_eq(pure_link.t, "Link")
    assert_eq(#pure_link.attr.classes, 0, fmt .. " paymos-link must not attach HTML classes")
    assert_eq(#pure_link.attr.attributes, 0, fmt .. " paymos-link must not attach HTML target/rel on non-HTML")
  end
end)

test("[M3] Quarto email format disables interactive scripts and falls back to clean link", function()
  local ext = load_fresh_extension({ ["html"] = true, ["html:js"] = true, ["email"] = true })

  local btn = ext["paymos-button"]({}, make_kwargs({
    ["api-key"] = VALID_PK,
    ["price-id"] = "price_newsletter_1",
    label = "Subscribe",
    ["fallback-url"] = VALID_TERMINAL_URL,
  }), {}, {}, "block")
  assert_eq(btn.t, "Para")
  assert_eq(btn.content[1].t, "Link")
  assert_eq(btn.content[1].target, VALID_TERMINAL_URL)
  assert_eq(btn.content[1].attr.classes[1], "paymos-quarto-link")
  assert_eq(#mock_state.dependencies, 0, "email format must not register JS dependency")

  local card = ext["paymos-card"]({}, make_kwargs({
    ["api-key"] = VALID_PK,
    ["price-id"] = "price_newsletter_1",
    title = "Pro Digest",
    description = "Weekly research digest.",
    ["fallback-url"] = VALID_CHECKOUT_URL,
  }), {}, {}, "block")
  assert_eq(card.t, "Blocks")
  assert_eq(#card, 3)
  assert_eq(card[3].content[1].t, "Link")
  assert_eq(#mock_state.dependencies, 0, "email format card must not register JS dependency")
end)

-- ---------------------------------------------------------------------------
-- 3. paymos-card: Block HTML, Inline Phrasing HTML5, Escaping, Non-HTML Fallback
-- ---------------------------------------------------------------------------
test("paymos-card renders styled block HTML card with strict HTML escaping", function()
  local ext = load_fresh_extension({ ["html"] = true, ["html:js"] = true })
  local out = ext["paymos-card"]({}, make_kwargs({
    ["api-key"] = VALID_PK,
    ["price-id"] = "price_book_pro",
    title = "Book <script>alert(1)</script> & \"Quotes\" 'Single'",
    description = "Includes <b>notebooks</b> & datasets.",
    ["price-display"] = "$29 <USD>",
    badge = "USDT & <XAUT>",
    label = "Buy </script><svg onload=alert(1)>",
  }), {}, {}, "block")

  assert_eq(out.t, "RawBlock")
  assert_contains(out.text, 'class="paymos-quarto-card"')
  assert_contains(out.text, "&lt;script&gt;alert(1)&lt;/script&gt; &amp; &quot;Quotes&quot; &#39;Single&#39;")
  assert_contains(out.text, "Includes &lt;b&gt;notebooks&lt;/b&gt; &amp; datasets.")
  assert_contains(out.text, "$29 &lt;USD&gt;")
  assert_contains(out.text, "USDT &amp; &lt;XAUT&gt;")
  assert_contains(out.text, "\\u003c\\/script\\u003e\\u003csvg onload=alert(1)\\u003e")
  assert_not_contains(out.text, "<script>alert(1)</script>")
  assert_not_contains(out.text, "<svg onload=alert(1)>")
  assert_not_contains(out.text, "<b>notebooks</b>")
end)

test("[H3] paymos-card in inline or nil context renders strictly HTML5 phrasing elements (zero <div>/<p>)", function()
  local ext = load_fresh_extension({ ["html"] = true, ["html:js"] = true })
  for _, ctx in ipairs({ "inline", nil }) do
    local out = ext["paymos-card"]({}, make_kwargs({
      ["api-key"] = VALID_PK,
      ["price-id"] = "price_inline_card",
      title = "Inline Card",
      description = "Valid phrasing markup.",
      ["price-display"] = "$19 USD",
      badge = "Fast",
      label = "Pay Inline",
    }), {}, {}, ctx)

    assert_eq(out.t, "RawInline")
    assert_contains(out.text, '<span class="paymos-quarto-card paymos-quarto-card--inline">')
    assert_contains(out.text, '<span class="paymos-quarto-card__header">')
    assert_contains(out.text, '<span class="paymos-quarto-card__badge">Fast</span>')
    assert_contains(out.text, '<span class="paymos-quarto-card__title">Inline Card</span>')
    assert_contains(out.text, '<span class="paymos-quarto-card__price">$19 USD</span>')
    assert_contains(out.text, '<span class="paymos-quarto-card__description">Valid phrasing markup.</span>')
    assert_contains(out.text, '<span class="paymos-quarto-card__action">')
    assert_not_contains(out.text, "<div")
    assert_not_contains(out.text, "<p")
  end
end)

test("[H1] paymos-card emits raw-HTML-free Pandoc Blocks/Inlines on non-HTML formats (no classed Div/Span)", function()
  local ext = load_fresh_extension({ gfm = true })

  local block_out = ext["paymos-card"]({}, make_kwargs({
    ["api-key"] = VALID_PK,
    ["price-id"] = "price_book_pro",
    title = "Handbook",
    description = "Complete edition.",
    ["price-display"] = "$29 USD",
    badge = "Crypto",
    ["fallback-url"] = VALID_CHECKOUT_URL,
  }), {}, {}, "block")
  assert_eq(block_out.t, "Blocks")
  assert_eq(#block_out, 3)
  assert_eq(block_out[1].t, "Para")
  assert_eq(block_out[2].t, "Para")
  assert_eq(block_out[3].t, "Para")
  assert_eq(block_out[3].content[1].t, "Link")
  assert_eq(block_out[3].content[1].target, VALID_CHECKOUT_URL)
  assert_eq(#block_out[3].content[1].attr.classes, 0)
  assert_eq(#mock_state.dependencies, 0)

  local inline_out = ext["paymos-card"]({}, make_kwargs({
    ["api-key"] = VALID_PK,
    ["price-id"] = "price_book_pro",
    title = "Handbook",
    description = "Complete edition.",
    ["fallback-url"] = VALID_CHECKOUT_URL,
  }), {}, {}, "inline")
  assert_eq(inline_out.t, "Inlines")
  assert_contains(stringify(inline_out), "Handbook")
end)

-- ---------------------------------------------------------------------------
-- 4. paymos-link: Terminal & Hosted Checkout, new-tab, positional args
-- ---------------------------------------------------------------------------
test("paymos-link renders native Pandoc Link with HTML attrs on HTML format", function()
  local ext = load_fresh_extension({ ["html"] = true, ["html:js"] = true })

  local default_link = ext["paymos-link"]({}, make_kwargs({
    url = VALID_TERMINAL_URL,
  }), {}, {}, "inline")
  assert_eq(default_link.t, "Link")
  assert_eq(default_link.target, VALID_TERMINAL_URL)
  assert_eq(stringify(default_link.content), "Pay with crypto via Paymos")
  assert_eq(default_link.attr.classes[1], "paymos-quarto-link")
  assert_eq(#default_link.attr.attributes, 0)

  local new_tab_link = ext["paymos-link"]({ { pandoc.Str(VALID_CHECKOUT_URL) } }, make_kwargs({
    label = "Pay Invoice",
    ["new-tab"] = "true",
  }), {}, {}, "inline")
  assert_eq(new_tab_link.t, "Link")
  assert_eq(new_tab_link.target, VALID_CHECKOUT_URL)
  assert_eq(stringify(new_tab_link.content), "Pay Invoice")
  assert_eq(new_tab_link.attr.attributes[1][1], "target")
  assert_eq(new_tab_link.attr.attributes[1][2], "_blank")
  assert_eq(new_tab_link.attr.attributes[2][1], "rel")
  assert_eq(new_tab_link.attr.attributes[2][2], "noopener noreferrer")

  local text_link = ext["paymos-link"]({}, make_kwargs({
    url = "https://CHECKOUT.PAYMOS.IO/invoice/inv_upper",
  }), {}, {}, "text")
  assert_eq(text_link, "https://checkout.paymos.io/invoice/inv_upper")
end)

-- ---------------------------------------------------------------------------
-- 5. [M1] Pandoc 3 Userdata AST Nodes
-- ---------------------------------------------------------------------------
test("[M1] handles Pandoc 3 userdata AST nodes in kwargs, meta, and args", function()
  local ext = load_fresh_extension({ ["html"] = true, ["html:js"] = true })
  local real_type = _G.type

  local function as_userdata(tbl)
    tbl.__mock_userdata = true
    return tbl
  end

  local ud_kwargs = as_userdata(setmetatable({
    ["api-key"] = as_userdata(pandoc.Str(VALID_PK)),
    ["price-id"] = as_userdata(pandoc.Str("price_ud_01")),
    label = as_userdata(pandoc.Str("Userdata Button")),
  }, {
    __index = function()
      return {}
    end,
  }))
  local ud_meta = as_userdata({
    paymos = as_userdata({
      mode = as_userdata(pandoc.Str("redirect")),
    }),
  })
  local ud_args = as_userdata({ as_userdata(pandoc.Str(VALID_CHECKOUT_URL)) })

  _G.type = function(v)
    if real_type(v) == "table" and rawget(v, "__mock_userdata") then
      return "userdata"
    end
    return real_type(v)
  end

  local ok, err = pcall(function()
    local btn = ext["paymos-button"]({}, ud_kwargs, ud_meta, {}, "block")
    assert_eq(btn.t, "RawBlock")
    assert_contains(btn.text, '"price_id":"price_ud_01"')
    assert_contains(btn.text, '"label":"Userdata Button"')
    assert_contains(btn.text, '"mode":"redirect"')

    local lnk = ext["paymos-link"](ud_args, {}, {}, {}, "inline")
    assert_eq(lnk.t, "Link")
    assert_eq(lnk.target, VALID_CHECKOUT_URL)
  end)

  _G.type = real_type
  if not ok then
    error(err)
  end
end)

-- ---------------------------------------------------------------------------
-- 6. [H2] Exact 45 ISO 4217 Fiat Currencies & Minor-Unit Precision
-- ---------------------------------------------------------------------------
test("[H2] accepts all 45 Paymos ISO 4217 fiat currencies with exact minor-unit precision", function()
  local ext = load_fresh_extension({ ["html"] = true, ["html:js"] = true })

  local zero_dec = { "JPY", "KRW", "VND", "CLP" }
  local three_dec = { "BHD", "KWD" }
  local two_dec = {
    "USD", "EUR", "GBP", "CHF", "CAD", "AUD", "NZD",
    "PLN", "CZK", "DKK", "SEK", "NOK", "HUF",
    "RUB", "UAH", "GEL",
    "CNY", "HKD", "INR", "IDR", "MYR", "PHP", "THB", "PKR", "SGD",
    "BRL", "MXN", "ARS",
    "TRY", "AED", "ILS", "NGN", "ZAR",
    "BDT", "BMD", "LKR", "MMK", "SAR", "TWD",
  }

  assert_eq(#zero_dec + #three_dec + #two_dec, 45, "must test all 45 Paymos fiat currencies")

  for _, cur in ipairs(zero_dec) do
    local out = ext["paymos-button"]({}, make_kwargs({
      ["api-key"] = VALID_PK,
      ["project-id"] = "prj_demo1234",
      amount = "1000",
      currency = cur,
    }), {}, {}, "block")
    assert_contains(out.text, '"currency":"' .. cur .. '"')
    assert_contains(out.text, '"amount":"1000"')

    -- Zero-decimal currencies MUST reject fractional digits
    for _, bad in ipairs({ "1000.5", "1000.0", "0.5" }) do
      assert_errors(function()
        ext["paymos-button"]({}, make_kwargs({
          ["api-key"] = VALID_PK,
          ["project-id"] = "prj_demo1234",
          amount = bad,
          currency = cur,
        }), {}, {}, "block")
      end, "zero-decimal", cur .. " must reject decimal amount: " .. bad)
    end
  end

  for _, cur in ipairs(three_dec) do
    local out = ext["paymos-button"]({}, make_kwargs({
      ["api-key"] = VALID_PK,
      ["project-id"] = "prj_demo1234",
      amount = "12.345",
      currency = cur,
    }), {}, {}, "block")
    assert_contains(out.text, '"currency":"' .. cur .. '"')
    assert_contains(out.text, '"amount":"12.345"')

    -- Three-decimal currencies MUST reject 4+ decimals
    assert_errors(function()
      ext["paymos-button"]({}, make_kwargs({
        ["api-key"] = VALID_PK,
        ["project-id"] = "prj_demo1234",
        amount = "12.3456",
        currency = cur,
      }), {}, {}, "block")
    end, "at most 3 decimal places", cur .. " must reject 4 decimal places")
  end

  for _, cur in ipairs(two_dec) do
    local out = ext["paymos-button"]({}, make_kwargs({
      ["api-key"] = VALID_PK,
      ["project-id"] = "prj_demo1234",
      amount = "19.99",
      currency = cur,
    }), {}, {}, "block")
    assert_contains(out.text, '"currency":"' .. cur .. '"')
  end
end)

test("[H2] rejects crypto tickers, unsupported fiat codes, and excess decimals on USD/EUR", function()
  local ext = load_fresh_extension()

  for _, bad_cur in ipairs({
    "USDT", "USDC", "USD1", "DAI", "XAUT", "BTC", "ETH",
    "VEF", "VES", "KES", "XYZ", "US", "usd", "Eur", "USD$", "123",
  }) do
    assert_errors(function()
      ext["paymos-button"]({}, make_kwargs({
        ["api-key"] = VALID_PK,
        ["project-id"] = "prj_demo1234",
        amount = "10",
        currency = bad_cur,
      }), {}, {}, "block")
    end, "currency", "must reject unsupported/crypto currency: " .. bad_cur)
  end

  for _, bad_usd_amt in ipairs({ "0.00000001", "15.123", "1.001", "0.001" }) do
    assert_errors(function()
      ext["paymos-button"]({}, make_kwargs({
        ["api-key"] = VALID_PK,
        ["project-id"] = "prj_demo1234",
        amount = bad_usd_amt,
        currency = "USD",
      }), {}, {}, "block")
    end, "at most 2 decimal places", "USD must reject >2 decimals: " .. bad_usd_amt)
  end
end)

-- ---------------------------------------------------------------------------
-- 7. Security & Fail-Closed Validation Tests
-- ---------------------------------------------------------------------------
test("rejects every secret, payout, and webhook key prefix in api-key", function()
  local ext = load_fresh_extension()
  local forbidden_keys = {
    "sk_live_secret12345678",
    "sk_test_secret12345678",
    "SK_LIVE_UPPER12345678",
    "whsec_signingsecret1234",
    "rk_live_payout12345678",
    "rk_test_payout12345678",
    "rs_live_secret12345678",
    "rs_test_secret12345678",
  }
  for _, bad_key in ipairs(forbidden_keys) do
    assert_errors(function()
      ext["paymos-button"]({}, make_kwargs({
        ["api-key"] = bad_key,
        ["price-id"] = "price_1",
      }), {}, {}, "block")
    end, "Security error", "must reject secret key: " .. bad_key)
  end
end)

test("rejects malformed, missing, whitespace, or non-ASCII api-key values", function()
  local ext = load_fresh_extension()
  local invalid_keys = {
    nil,
    "",
    "pk_live_",
    "pk_test_123",
    "pk_staging_12345678",
    "PK_TEST_12345678",
    "pk_test_has space",
    "pk_test_has\nnewline",
    "pk_test_bad<script>",
    "pk_test_unicodé1234",
  }
  for _, bad_key in ipairs(invalid_keys) do
    assert_errors(function()
      ext["paymos-button"]({}, make_kwargs({
        ["api-key"] = bad_key,
        ["price-id"] = "price_1",
      }), {}, {}, "block")
    end, "api-key", "must reject malformed api-key: " .. tostring(bad_key))
  end
end)

test("rejects incomplete button configs (missing price-id and project-id/amount/pos-url)", function()
  local ext = load_fresh_extension()
  assert_errors(function()
    ext["paymos-button"]({}, make_kwargs({
      ["api-key"] = VALID_PK,
    }), {}, {}, "block")
  end, "Incomplete payment configuration")

  assert_errors(function()
    ext["paymos-button"]({}, make_kwargs({
      ["api-key"] = VALID_PK,
      amount = "10.00",
    }), {}, {}, "block")
  end, "Incomplete payment configuration")

  assert_errors(function()
    ext["paymos-button"]({}, make_kwargs({
      ["api-key"] = VALID_PK,
      ["project-id"] = "prj_demo1234",
    }), {}, {}, "block")
  end, "Incomplete payment configuration")
end)

test("rejects invalid price-id and project-id formats", function()
  local ext = load_fresh_extension()
  for _, bad_price in ipairs({ "price_", "bad_123", "price_a b", "price_a<script>" }) do
    assert_errors(function()
      ext["paymos-button"]({}, make_kwargs({
        ["api-key"] = VALID_PK,
        ["price-id"] = bad_price,
      }), {}, {}, "block")
    end, "price-id")
  end

  for _, bad_prj in ipairs({ "prj_", "proj_123", "prj_a/b", "prj_a;b" }) do
    assert_errors(function()
      ext["paymos-button"]({}, make_kwargs({
        ["api-key"] = VALID_PK,
        ["project-id"] = bad_prj,
        amount = "10.00",
      }), {}, {}, "block")
    end, "project-id")
  end
end)

test("rejects zero, negative, NaN, scientific notation, and malformed amounts", function()
  local ext = load_fresh_extension()
  local bad_amounts = {
    "0",
    "0.0",
    "0.00",
    "-5",
    "-0.01",
    "+10",
    "1e5",
    "1E-2",
    "NaN",
    "nan",
    "inf",
    "Infinity",
    "01",
    "00.50",
    ".50",
    "10.",
    "$10.00",
    "10,00",
    "10 USD",
  }
  for _, bad_amt in ipairs(bad_amounts) do
    assert_errors(function()
      ext["paymos-button"]({}, make_kwargs({
        ["api-key"] = VALID_PK,
        ["project-id"] = "prj_demo1234",
        amount = bad_amt,
      }), {}, {}, "block")
    end, "amount", "must reject amount: " .. bad_amt)
  end
end)

test("rejects CSS injection and invalid hex in accent-color and text-color", function()
  local ext = load_fresh_extension()
  local bad_colors = {
    "red",
    "rgb(255,0,0)",
    "#ff0000;background:url(javascript:alert(1))",
    "#1234",
    "#12345678",
    "#ggg",
    "var(--accent)",
    "ff6b35",
    "#ff6b35 ",
  }
  for _, c in ipairs(bad_colors) do
    assert_errors(function()
      ext["paymos-button"]({}, make_kwargs({
        ["api-key"] = VALID_PK,
        ["price-id"] = "price_1",
        ["accent-color"] = c,
      }), {}, {}, "block")
    end, "accent-color", "must reject accent-color: " .. c)

    assert_errors(function()
      ext["paymos-button"]({}, make_kwargs({
        ["api-key"] = VALID_PK,
        ["price-id"] = "price_1",
        ["text-color"] = c,
      }), {}, {}, "block")
    end, "text-color", "must reject text-color: " .. c)
  end
end)

test("[L1] rejects out-of-range integers, invalid enums/booleans, control chars, and invalid UTF-8", function()
  local ext = load_fresh_extension()

  for _, r in ipairs({ "-1", "33", "12px", "12.5", "012", "1e1" }) do
    assert_errors(function()
      ext["paymos-button"]({}, make_kwargs({ ["api-key"] = VALID_PK, ["price-id"] = "price_1", radius = r }), {}, {}, "block")
    end, "radius")
  end

  for _, d in ipairs({ "-1", "60001", "10.5" }) do
    assert_errors(function()
      ext["paymos-button"]({}, make_kwargs({ ["api-key"] = VALID_PK, ["price-id"] = "price_1", ["auto-close-delay"] = d }), {}, {}, "block")
    end, "auto-close-delay")
  end

  for _, t in ipairs({ "0", "999", "120001", "5000ms" }) do
    assert_errors(function()
      ext["paymos-button"]({}, make_kwargs({ ["api-key"] = VALID_PK, ["price-id"] = "price_1", timeout = t }), {}, {}, "block")
    end, "timeout")
  end

  assert_errors(function()
    ext["paymos-button"]({}, make_kwargs({ ["api-key"] = VALID_PK, ["price-id"] = "price_1", mode = "popup" }), {}, {}, "block")
  end, "mode")
  assert_errors(function()
    ext["paymos-button"]({}, make_kwargs({ ["api-key"] = VALID_PK, ["price-id"] = "price_1", width = "100%" }), {}, {}, "block")
  end, "width")
  assert_errors(function()
    ext["paymos-button"]({}, make_kwargs({ ["api-key"] = VALID_PK, ["price-id"] = "price_1", target = "_top" }), {}, {}, "block")
  end, "target")
  assert_errors(function()
    ext["paymos-button"]({}, make_kwargs({ ["api-key"] = VALID_PK, ["price-id"] = "price_1", haptics = "yes" }), {}, {}, "block")
  end, "haptics")
  assert_errors(function()
    ext["paymos-button"]({}, make_kwargs({ ["api-key"] = VALID_PK, ["price-id"] = "price_1", debug = "1" }), {}, {}, "block")
  end, "debug")

  -- Control chars, U+2028/U+2029, blank strings, and invalid UTF-8 byte sequences
  assert_errors(function()
    ext["paymos-button"]({}, make_kwargs({ ["api-key"] = VALID_PK, ["price-id"] = "price_1", label = "Bad\nLabel" }), {}, {}, "block")
  end, "label")
  assert_errors(function()
    ext["paymos-button"]({}, make_kwargs({ ["api-key"] = VALID_PK, ["price-id"] = "price_1", label = "Bad\226\128\168Sep" }), {}, {}, "block")
  end, "label")
  assert_errors(function()
    ext["paymos-button"]({}, make_kwargs({ ["api-key"] = VALID_PK, ["price-id"] = "price_1", label = "   " }), {}, {}, "block")
  end, "label")
  -- [LOW-2] NBSP-only strings (UTF-8 U+00A0 = \194\160) must be rejected as blank
  assert_errors(function()
    ext["paymos-button"]({}, make_kwargs({ ["api-key"] = VALID_PK, ["price-id"] = "price_1", label = "\194\160" }), {}, {}, "block")
  end, "blank")
  assert_errors(function()
    ext["paymos-card"]({}, make_kwargs({ ["api-key"] = VALID_PK, ["price-id"] = "price_1", title = " \194\160 \194\160 " }), {}, {}, "block")
  end, "blank")
  -- Valid text containing NBSP between words remains accepted
  local nbsp_ok = ext["paymos-button"]({}, make_kwargs({
    ["api-key"] = VALID_PK,
    ["price-id"] = "price_1",
    label = "Buy\194\160Now",
  }), {}, {}, "block")
  assert_contains(nbsp_ok.text, "Buy\194\160Now")
  assert_errors(function()
    ext["paymos-button"]({}, make_kwargs({ ["api-key"] = VALID_PK, ["price-id"] = "price_1", label = "\255\254bad" }), {}, {}, "block")
  end, "UTF-8")
  assert_errors(function()
    ext["paymos-card"]({}, make_kwargs({ ["api-key"] = VALID_PK, ["price-id"] = "price_1", title = "Truncated\226\130" }), {}, {}, "block")
  end, "UTF-8")

  -- Valid multibyte UTF-8 text MUST pass cleanly
  local utf8_out = ext["paymos-button"]({}, make_kwargs({
    ["api-key"] = VALID_PK,
    ["price-id"] = "price_1",
    label = "Поддержать — €29 · 日本語",
  }), {}, {}, "block")
  assert_contains(utf8_out.text, "Поддержать — €29 · 日本語")
end)

test("[H4] rejects SSRF, raw authority tricks, RFC 1123 violations, percent-encoded controls, and percent-encoded secret smuggling", function()
  local ext = load_fresh_extension()
  local bad_urls = {
    "javascript:alert(1)",
    "data:text/html,<script>alert(1)</script>",
    "vbscript:msgbox(1)",
    "http://paymos.io/terminal",
    "HTTPS://paymos.io/terminal",
    "https://evil.example/checkout",
    "https://evilpaymos.io/terminal",
    "https://paymos.io.evil.example/terminal",
    "https://user:pass@paymos.io/terminal",
    "https://@paymos.io/terminal",
    "https://:@paymos.io/terminal",
    "https://paymos.io@evil.example/terminal",
    "https://paymos.io:443/terminal",
    "https://paymos.io:/terminal",
    "https://paymos.io:8443/terminal",
    "https://127.0.0.1/terminal",
    "https://[::1]/terminal",
    "https://.paymos.io/terminal",
    "https://foo..paymos.io/terminal",
    "https://_evil.paymos.io/terminal",
    "https://-evil.paymos.io/terminal",
    "https://paymos.io\\evil.example",
    "https://paymos.io/terminal\nX-Injected:1",
    "https://paymos.io/terminal?key=pk_test_1234 5678",
    -- Percent-encoded control chars (single, double, triple, split, and UTF-8 U+2028/U+2029)
    "https://paymos.io/terminal?key=pk_test_12345678%00&pid=prj_1",
    "https://paymos.io/terminal?key=pk_test_12345678%0a&pid=prj_1",
    "https://paymos.io/terminal?key=pk_test_12345678%7f&pid=prj_1",
    "https://paymos.io/terminal?key=pk_test_12345678%250a&pid=prj_1",
    "https://paymos.io/terminal?key=pk_test_12345678%252500&pid=prj_1",
    "https://paymos.io/terminal?key=pk_test_12345678%25250a&pid=prj_1",
    "https://paymos.io/terminal?key=pk_test_12345678%%32%35%30%30&pid=prj_1",
    "https://paymos.io/terminal?key=pk_test_12345678%E2%80%A8&pid=prj_1",
    "https://paymos.io/terminal?key=pk_test_12345678%E2%80%A9&pid=prj_1",
    -- Excessive (>5 passes) nested percent-encoding fails closed
    "https://paymos.io/terminal?key=pk_test_12345678&pid=prj_%25252525252D",
    -- Raw & multi-encoded secret key smuggling
    "https://paymos.io/terminal?key=sk_live_leaked123456&pid=prj_1",
    "https://paymos.io/terminal?key=sk%5Flive%5Fleaked123456&pid=prj_1",
    "https://paymos.io/terminal?key=%73%6b_live_leaked123456&pid=prj_1",
    "https://paymos.io/terminal?key=%2573%256b_live_leaked123456&pid=prj_1",
    "https://paymos.io/terminal?key=%252573%25256b_live_1234&pid=prj_1",
    "https://paymos.io/terminal?key=sk%25255Flive%25255F1234&pid=prj_1",
    "https://paymos.io/terminal?key=%73%6b_custom123456&pid=prj_1",
    "https://paymos.io/terminal?key=rk%5Flive%5F12345678&pid=prj_1",
    "https://paymos.io/terminal?key=rs%5Ftest%5F12345678&pid=prj_1",
    "https://checkout.paymos.io/invoice/inv_1?secret=whsec%5Fleaked1234",
  }

  for _, bad_url in ipairs(bad_urls) do
    assert_errors(function()
      ext["paymos-link"]({}, make_kwargs({ url = bad_url }), {}, {}, "inline")
    end, nil, "paymos-link must reject URL: " .. bad_url)

    assert_errors(function()
      ext["paymos-button"]({}, make_kwargs({
        ["api-key"] = VALID_PK,
        ["price-id"] = "price_1",
        ["fallback-url"] = bad_url,
      }), {}, {}, "block")
    end, nil, "fallback-url must reject URL: " .. bad_url)

    assert_errors(function()
      ext["paymos-button"]({}, make_kwargs({
        ["api-key"] = VALID_PK,
        ["project-id"] = "prj_demo1234",
        ["pos-url"] = bad_url,
      }), {}, {}, "block")
    end, nil, "pos-url must reject URL: " .. bad_url)
  end

  -- Benign non-control percent encoding (e.g. %2D for hyphen) MUST still pass
  local benign = ext["paymos-link"]({}, make_kwargs({
    url = "https://paymos.io/terminal?key=pk_test_demo12345678&pid=prj_demo%2D1234",
  }), {}, {}, "inline")
  assert_eq(benign.target, "https://paymos.io/terminal?key=pk_test_demo12345678&pid=prj_demo%2D1234")
end)

test("rejects conflicting kebab-case and snake_case option values", function()
  local ext = load_fresh_extension()
  assert_errors(function()
    ext["paymos-button"]({}, make_kwargs({
      ["api-key"] = VALID_PK,
      ["api_key"] = VALID_PK_LIVE,
      ["price-id"] = "price_1",
    }), {}, {}, "block")
  end, "Conflicting shortcode options")
end)

test("fails closed fatally even when Quarto shadows global error() with non-throwing log.error", function()
  local orig_error = _G.error
  local shadowed_calls = 0
  _G.error = function()
    shadowed_calls = shadowed_calls + 1
    return nil
  end
  local ok_run, run_err = pcall(function()
    local ext = load_fresh_extension()
    local ok, err = pcall(function()
      ext["paymos-button"]({}, make_kwargs({
        ["api-key"] = "sk_live_shadowed_error_test_1234",
        ["price-id"] = "price_1",
      }), {}, {}, "block")
    end)
    assert(not ok, "must abort via assert(false, ...) even when global error() is non-throwing")
    assert(tostring(err):find("Security error", 1, true), "expected Security error message, got: " .. tostring(err))
    assert(shadowed_calls == 0, "must never rely on shadowed global error()")
  end)
  _G.error = orig_error
  if not ok_run then
    orig_error(run_err)
  end
end)

-- ---------------------------------------------------------------------------
-- Summary
-- ---------------------------------------------------------------------------
print(string.format("Lua 5.4 test suite: %d passed, %d failed", passed, failed))
if failed > 0 then
  os.exit(1)
end
