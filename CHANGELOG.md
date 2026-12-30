# Changelog

All notable changes to `quarto-paymos` are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.0.1] - 2026-12-30

- fix(ecosystem): onboard remaining 28 plugins to Paymos-labs with standalone CI and autorelease

## [1.0.0] - 2026-12-12

### Added
- Initial stable release of the official Paymos Quarto shortcode extension (`quarto add Paymos-labs/quarto-paymos`).
- `{{< paymos-button >}}` shortcode for embedding Paymos Low-Code SDK (`https://paymos.io/v1/paymos-widget.js`) payment buttons with document/project YAML `paymos:` defaults and per-shortcode overrides.
- `{{< paymos-card >}}` shortcode for styled crypto payment and sponsorship cards with automatic light/dark theme support (`prefers-color-scheme`, Quarto `.quarto-dark`, and RevealJS).
- `{{< paymos-link >}}` shortcode emitting native Pandoc links to Paymos Terminal (`https://paymos.io/terminal?...`) and Hosted Checkout (`https://checkout.paymos.io/...`) across HTML, RevealJS, PDF/LaTeX, Typst, DOCX, EPUB, and Markdown.
- Zero-dependency CSP-friendly browser loader (`paymos-quarto.js`) with single shared SDK script deduplication, defense-in-depth config re-validation, and accessible error fallbacks without `innerHTML` or `eval`.
- Strict fail-closed validation in both Lua and JavaScript rejecting secret/restricted keys (`sk_*`, `rk_*`, `rs_*`, `whsec_*`), CSS color injection, invalid decimal amounts, non-HTTPS or off-domain URLs, and script-tag breakout payloads.
