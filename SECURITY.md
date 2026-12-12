# Security Policy

## Reporting a Vulnerability

If you discover a security vulnerability in `quarto-paymos`, please report it privately to **security@paymos.io** instead of opening a public GitHub issue.

Please include:

- A clear description of the vulnerability and affected file(s)
- Minimal reproduction steps or a sample `.qmd` document
- Quarto version, output format, and browser details (if applicable)

We will acknowledge your report promptly and coordinate a fix and disclosure timeline.

## Security Architecture & Safeguards

1. **Public SDK Keys Only (`pk_live_*` / `pk_test_*`):**
   - Both `_extensions/paymos/paymos.lua` (at Quarto render time) and `_extensions/paymos/paymos-quarto.js` (in the browser) fail closed and immediately reject secret, payout, and webhook keys (`sk_live_*`, `sk_test_*`, `rk_*`, `rs_*`, `whsec_*`).
   - Restrict your public SDK key to your exact publication domains under **Allowed origins** in the Paymos Dashboard.

2. **Server-Side Price & Fulfillment Integrity:**
   - Use server-side `price-id` (with **Allow open amounts** disabled) for fixed-price items so buyers cannot tamper with prices in browser DevTools.
   - Never grant access or deliver goods from browser `paymos:succeeded` events; verify the signed `invoice.paid` webhook on your server ([Webhook Verification Guide](https://paymos.io/docs/webhooks/verify)).

3. **Zero Inline JavaScript & XSS Hardening:**
   - Widget configuration is emitted inside `<script type="application/json">` with `<`, `>`, `&`, `/`, `U+2028`, and `U+2029` escaped to prevent `</script>` breakout.
   - All card headings, descriptions, badges, price labels, and attributes are strictly UTF-8 validated and HTML-escaped in Lua.
   - `paymos-quarto.js` uses only safe DOM APIs (`createElement`, `textContent`, `setAttribute`, `replaceChildren`) with own-property guards (`Object.prototype.hasOwnProperty`), scoped `.paymos-quarto-mount[data-paymos-mount-id]` container resolution, CSP `nonce` forwarding captured at script boot, and zero `innerHTML`/`eval`.

4. **Strict URL, Currency & CSS Validation:**
   - `pos-url`, `fallback-url`, and `paymos-link` `url` values are strictly allowlisted to `https://` URLs on `paymos.io` or `*.paymos.io` with strict RFC 1123 hostname labels, no credentials (`@`), no ports (including `:443`/`:`), no IP literals, no control characters (raw or percent-encoded), and no raw or percent-encoded secret keys.
   - Open-amount `currency` values are strictly validated against Paymos's 45 supported ISO 4217 fiat currencies with exact minor-unit decimal precision (`0` decimals for `JPY`/`KRW`/`VND`/`CLP`, `3` for `BHD`/`KWD`, `2` for all others).
   - `accent-color` and `text-color` accept only strict `#RGB` or `#RRGGBB` hex values.
