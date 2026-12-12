# Paymos Crypto Payments for Quarto (`quarto-paymos`)

Official [Quarto](https://quarto.org) shortcode extension for [Paymos](https://paymos.io). Embed interactive Low-Code SDK crypto payment buttons, styled sponsorship cards, and native Paymos Terminal or Hosted Checkout links inside Quarto HTML websites, blogs, technical books, RevealJS presentations, and multi-format publications.

Accept **4 stablecoins** (`USDT`, `USDC`, `USD1`, `DAI`) and gold-backed **`XAUT`** across **13 mainnet deposit networks** with pricing in **45 ISO 4217 fiat currencies** through Paymos's custodial crypto checkout.

## Installation

Install directly into any Quarto project or document directory using the Quarto CLI (`>= 1.5.0`):

```bash
quarto add Paymos-labs/quarto-paymos
```

To pin a specific release tag:

```bash
quarto add Paymos-labs/quarto-paymos@v1.0.0
```

## Quick Start

Configure your shared defaults once in document front matter or `_quarto.yml` using a **public** Low-Code SDK key (`pk_test_...` for Sandbox testing, `pk_live_...` for Production):

```yaml
---
title: "My Quarto Publication"
paymos:
  api-key: pk_test_demo12345678
  project-id: prj_demo12345678
  currency: USD
  mode: iframe
  accent-color: "#ff6b35"
  text-color: "#ffffff"
  radius: 16
---
```

Then insert any of the three shortcodes anywhere in your `.qmd` file:

### 1. `{{< paymos-button >}}` — Interactive Payment Button

Mounts a Paymos Low-Code SDK button (`https://paymos.io/v1/paymos-widget.js`) that opens checkout as an iframe modal or full-page redirect.

**Fixed-price product (`price-id`, recommended):**

```markdown
{{< paymos-button price-id="price_ebook_edition" label="Buy Digital Edition" >}}
```

**Open-amount donation / sponsorship (`project-id` + `amount`):**

```markdown
{{< paymos-button
  amount="15.00"
  currency="USD"
  label="Sponsor This Research"
  pos-url="https://paymos.io/terminal?key=pk_test_demo12345678&pid=prj_terminal_demo1234"
>}}
```

### 2. `{{< paymos-card >}}` — Styled Payment / Sponsorship Card

Renders a light- and dark-mode-aware card (supporting both `prefers-color-scheme` and Quarto's `.quarto-dark` theme toggle) ideal for books, tutorials, documentation sidebars, and RevealJS closing slides:

```markdown
{{< paymos-card
  title="Reproducible Data Science Handbook"
  description="Full Quarto source notebooks, datasets, and reproducible benchmarks."
  price-display="$29 USD"
  badge="USDT · USDC · XAUT"
  price-id="price_handbook_pro"
  label="Unlock Handbook"
  width="full"
  fallback-url="https://paymos.io/terminal?key=pk_test_demo12345678&pid=prj_terminal_demo1234"
>}}
```

### 3. `{{< paymos-link >}}` — Hosted Checkout or Terminal Link

Renders a native Pandoc link (`pandoc.Link`) that works across HTML, RevealJS, PDF/LaTeX, Typst, DOCX, EPUB, and Markdown:

```markdown
{{< paymos-link
  url="https://paymos.io/terminal?key=pk_test_demo12345678&pid=prj_terminal_demo1234"
  label="Open Paymos Crypto Terminal"
  new-tab="true"
>}}
```

When `new-tab="true"` in HTML formats, the link automatically sets `target="_blank"` and `rel="noopener noreferrer"`. On non-HTML formats (GFM, Markdown, PDF, Typst, DOCX), Pandoc emits pure native links with zero raw HTML.

## Shortcode Options

Shortcode kwargs always override document/project `paymos:` YAML metadata defaults.

### `paymos-button` & `paymos-card` Shared Options

| Option | YAML Default | Type / Constraints | Description |
| --- | --- | --- | --- |
| `api-key` | `paymos.api-key` | `pk_live_*` or `pk_test_*` | **Required.** Public Low-Code SDK key. Secret keys (`sk_*`, `rk_*`, `rs_*`, `whsec_*`) are rejected fail-closed. |
| `price-id` | — | `price_[A-Za-z0-9_-]+` | Server-side fixed price ID from **Low-Code → Prices**. Recommended for fixed products; server resolves project, amount, and currency. |
| `project-id` | `paymos.project-id` | `prj_[A-Za-z0-9_-]+` | Required when `price-id` is omitted. |
| `amount` | — | Positive decimal matching ISO 4217 minor units | Client-side open amount (e.g. `"15.00"` for `USD`, `"1000"` for `JPY`, `"12.345"` for `KWD`). Requires **Allow open amounts** in Paymos Low-Code settings. |
| `currency` | `paymos.currency` | One of 45 uppercase ISO 4217 fiat codes (default `USD`) | Fiat pricing currency (`USD`, `EUR`, `GBP`, `JPY`, `KWD`, etc.). Buyers select their crypto asset (`USDT`, `USDC`, `USD1`, `DAI`, `XAUT`) and network at checkout. Ignored when `price-id` is set. |
| `client-id` | — | Valid UTF-8 text (`<= 128` bytes) | Optional customer reference attached to the created invoice. |
| `label` | `paymos.label` | Valid UTF-8 text (`<= 120` bytes) | Button CTA text. Default: `"Support with crypto"`. |
| `mode` | `paymos.mode` | `iframe` \| `redirect` | Checkout presentation mode. Default: `iframe`. |
| `width` | `paymos.width` | `auto` \| `full` | Button width (`full` spans 100% width). Default: `auto`. |
| `accent-color` | `paymos.accent-color` | `#RGB` or `#RRGGBB` | Button accent color (strict hex only). Default: `#ff6b35`. |
| `text-color` | `paymos.text-color` | `#RGB` or `#RRGGBB` | Button text color (strict hex only). Default: `#ffffff`. |
| `radius` | `paymos.radius` | Integer `0..32` | Button corner radius in pixels. Default: `18`. |
| `target` | `paymos.target` | `_self` \| `_blank` | Navigation target for `redirect` mode. Default: `_self`. |
| `pos-url` | `paymos.pos-url` | `https://` on `paymos.io` / `*.paymos.io` | Optional Paymos Terminal URL fallback when no `price-id` or `amount` resolves (note: Terminal projects use their own dedicated Terminal project ID). |
| `fallback-url` | `paymos.fallback-url` | `https://` on `paymos.io` / `*.paymos.io` | Optional fallback URL rendered in `<noscript>`, SDK load errors, email, and non-HTML formats (defaults to `pos-url` when omitted). |
| `frame-title` | `paymos.frame-title` | Valid UTF-8 text (`<= 160` bytes) | Accessible title for the checkout iframe. |
| `aria-label` | `paymos.aria-label` | Valid UTF-8 text (`<= 160` bytes) | Accessible name for the checkout modal dialog. |
| `close-label` | `paymos.close-label` | Valid UTF-8 text (`<= 120` bytes) | Accessible label for the modal close button. |
| `auto-close-delay` | `paymos.auto-close-delay` | Integer `0..60000` (ms) | Auto-dismiss delay after checkout succeeds (`0` disables auto-close). |
| `timeout` | `paymos.timeout` | Integer `1000..120000` (ms) | Invoice creation request timeout in milliseconds. |
| `haptics` | `paymos.haptics` | `true` \| `false` | Enable short haptic feedback on supported platforms. |
| `debug` | `paymos.debug` | `true` \| `false` | Enable verbose Paymos SDK console diagnostics. |

Configuration completeness: every `paymos-button` and `paymos-card` requires `price-id`, **or** `project-id` together with `amount` or `pos-url`.

### Supported Fiat Pricing Currencies (45 ISO 4217 Codes)

Open-amount checkouts accept any of Paymos's 45 supported fiat pricing currencies, enforcing exact ISO 4217 minor-unit decimal precision in both Lua and JavaScript:

- **0 decimal places (whole numbers only):** `JPY`, `KRW`, `VND`, `CLP`
- **3 decimal places:** `BHD`, `KWD`
- **2 decimal places:** `USD`, `EUR`, `GBP`, `CHF`, `CAD`, `AUD`, `NZD`, `PLN`, `CZK`, `DKK`, `SEK`, `NOK`, `HUF`, `RUB`, `UAH`, `GEL`, `CNY`, `HKD`, `INR`, `IDR`, `MYR`, `PHP`, `THB`, `PKR`, `SGD`, `BRL`, `MXN`, `ARS`, `TRY`, `AED`, `ILS`, `NGN`, `ZAR`, `BDT`, `BMD`, `LKR`, `MMK`, `SAR`, `TWD`

Crypto tickers (`USDT`, `USDC`, `USD1`, `DAI`, `XAUT`) are not valid `currency` values for Low-Code open amounts — Paymos prices the invoice in fiat and lets the customer select their preferred crypto token and network at checkout.

### `paymos-card` Additional Options

| Option | Type / Constraints | Description |
| --- | --- | --- |
| `title` | Valid UTF-8 text (`<= 160` bytes) | Card heading. Default: `"Support with crypto"`. |
| `description` | Valid UTF-8 text (`<= 600` bytes) | Optional supporting body text. |
| `price-display` | Valid UTF-8 text (`<= 64` bytes) | Optional display price tag (e.g. `"$29 USD"`). |
| `badge` | Valid UTF-8 text (`<= 48` bytes) | Optional pill badge above the card title. |

### `paymos-link` Options

| Option | Type / Constraints | Description |
| --- | --- | --- |
| `url` | `https://` on `paymos.io` / `*.paymos.io` | **Required.** Paymos Terminal or Hosted Checkout URL (also accepted as positional argument 1). |
| `label` | Valid UTF-8 text (`<= 120` bytes) | Link text. Default: `"Pay with crypto via Paymos"`. |
| `new-tab` | `true` \| `false` | When `true` on HTML formats, adds `target="_blank"` and `rel="noopener noreferrer"`. Default: `false`. |

## Multi-Format Support

| Output Format | `paymos-button` & `paymos-card` | `paymos-link` |
| --- | --- | --- |
| **HTML** (websites, blogs, books) | Interactive Paymos Low-Code SDK button + `<noscript>` fallback (block `<div>` or inline phrasing `<span>`) | Native HTML anchor |
| **RevealJS** presentations | Interactive Paymos Low-Code SDK button + slide-tuned card & image styling | Native HTML anchor |
| **Email** (Quarto `email` format) | Clean HTML fallback link (when `fallback-url`/`pos-url` is set) or plain notice — zero `<script>` tags | Native HTML anchor |
| **PDF / LaTeX, Typst, DOCX, EPUB, GFM** | Pure native Pandoc link or plain notice — zero raw HTML (`<a>`, `<div>`, `<span>`, `<script>`) on non-HTML formats | Pure native format hyperlink |

## Security Model

- **Public SDK keys only (`pk_live_*` / `pk_test_*`):** Both `paymos.lua` at render time and `paymos-quarto.js` in the browser strictly reject secret, payout, and webhook keys (`sk_live_*`, `sk_test_*`, `rk_*`, `rs_*`, `whsec_*`) in both `api-key` and URLs (including percent-encoded and double-encoded forms).
- **Configure Allowed Origins:** Add your published Quarto site domain under **Allowed origins** on your Paymos Low-Code project before going live with `pk_live_*`.
- **Use `price-id` for fixed-price items:** Client-side `amount` values live in browser HTML and can be modified in DevTools. Keep **Allow open amounts** disabled for fixed-price goods and use server-side `price-id`.
- **Fulfill only via signed server-side webhooks:** Browser `paymos:succeeded` events are for UI feedback only. Always verify the signed `invoice.paid` webhook on your server before delivering digital goods or granting access — see [Verify Webhook Signatures](https://paymos.io/docs/webhooks/verify).
- **Zero inline script XSS surface:** Configuration is serialized into `<script type="application/json">` with `<`, `>`, `&`, `/`, `U+2028`, and `U+2029` escaped; all DOM updates in `paymos-quarto.js` use safe DOM node APIs with own-property validation, scoped container resolution, CSP `nonce` forwarding, and zero `innerHTML`/`eval`.

## Local Development & Testing

```bash
# Run Lua 5.4 unit test suite
lua5.4 tests/test_paymos_lua.lua

# Run JavaScript DOM & security test suite
npm ci
npm test

# Render the example document across formats (requires Quarto CLI >= 1.5.0)
quarto render example.qmd --to html
quarto render example.qmd --to revealjs
quarto render example.qmd --to gfm
```

## Documentation & Links

- [Paymos Overview](https://paymos.io/docs/overview)
- [Paymos JavaScript Low-Code SDK](https://paymos.io/docs/widget-sdk)
- [Paymos Terminal Guide](https://paymos.io/docs/widget-terminal)
- [Paymos Hosted Checkout](https://paymos.io/docs/hosted-checkout)
- [Paymos Sandbox & Testing Guide](https://paymos.io/docs/testing)
- [Paymos Webhook Verification](https://paymos.io/docs/webhooks/verify)
- [Security Policy](./SECURITY.md)
- [Changelog](./CHANGELOG.md)

## License

MIT — Copyright (c) 2026 Paymos Labs. See [LICENSE](./LICENSE).
