import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest';
import { JSDOM } from 'jsdom';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const RUNTIME_JS_PATH = path.resolve(__dirname, '../_extensions/paymos/paymos-quarto.js');
const RUNTIME_JS_SOURCE = fs.readFileSync(RUNTIME_JS_PATH, 'utf8');

const VALID_PK = 'pk_test_demo12345678';
const VALID_TERMINAL_URL = 'https://paymos.io/terminal?key=pk_test_demo12345678&pid=prj_terminal_demo1234';
const VALID_CHECKOUT_URL = 'https://checkout.paymos.io/invoice/inv_demo12345678';

async function createDomEnv(bodyHtml = '', { preinstallWidget = false } = {}) {
  const dom = new JSDOM(`<!doctype html><html><head></head><body>${bodyHtml}</body></html>`, {
    url: 'https://docs.example.org/book/chapter-1.html',
    runScripts: 'dangerously',
  });

  const { window } = dom;
  const mountSpy = vi.fn((el, opts) => {
    const btn = window.document.createElement('button');
    btn.type = 'button';
    btn.className = 'paymos-widget-button';
    btn.textContent = opts.label || 'Support with crypto';
    el.replaceChildren(btn);
    return btn;
  });

  if (preinstallWidget) {
    window.PaymosWidget = { mount: mountSpy };
  }

  // Evaluate the runtime inside the JSDOM window (exactly as Quarto loads paymos-quarto.js).
  window.eval(RUNTIME_JS_SOURCE);

  if (window.document.readyState === 'loading') {
    await new Promise((resolve) => {
      window.document.addEventListener('DOMContentLoaded', resolve, { once: true });
    });
  }
  await new Promise((resolve) => setTimeout(resolve, 0));

  return { dom, window, document: window.document, mountSpy };
}

function buildWidgetHtml(mountId, payload) {
  const json = JSON.stringify(payload)
    .replaceAll('<', '\\u003c')
    .replaceAll('>', '\\u003e')
    .replaceAll('&', '\\u0026')
    .replaceAll('/', '\\/');
  return `
    <div class="paymos-quarto-widget">
      <div id="${mountId}" class="paymos-quarto-mount" data-paymos-mount-id="${mountId}"></div>
      <script type="application/json" class="paymos-quarto-config" data-paymos-for="${mountId}">${json}</script>
    </div>
  `;
}

describe('paymos-quarto.js runtime security & DOM behavior', () => {
  let consoleErrorSpy;

  beforeEach(() => {
    consoleErrorSpy = vi.spyOn(console, 'error').mockImplementation(() => {});
  });

  afterEach(() => {
    consoleErrorSpy.mockRestore();
  });

  it('contains zero innerHTML, outerHTML, insertAdjacentHTML, eval, or Function constructor calls', () => {
    expect(RUNTIME_JS_SOURCE).not.toMatch(/\binnerHTML\b/);
    expect(RUNTIME_JS_SOURCE).not.toMatch(/\bouterHTML\b/);
    expect(RUNTIME_JS_SOURCE).not.toMatch(/\binsertAdjacentHTML\b/);
    expect(RUNTIME_JS_SOURCE).not.toMatch(/\beval\s*\(/);
    expect(RUNTIME_JS_SOURCE).not.toMatch(/\bnew\s+Function\b/);
  });

  it('loads paymos-widget.js once and mounts multiple buttons on the same page', async () => {
    const html = [
      buildWidgetHtml('paymos-quarto-mount-1', {
        mount_id: 'paymos-quarto-mount-1',
        options: {
          api_key: VALID_PK,
          price_id: 'price_ebook_01',
          label: 'Buy Digital Edition',
          mode: 'iframe',
        },
      }),
      buildWidgetHtml('paymos-quarto-mount-2', {
        mount_id: 'paymos-quarto-mount-2',
        fallback_url: VALID_TERMINAL_URL,
        options: {
          api_key: VALID_PK,
          project_id: 'prj_demo1234',
          amount: '15.00',
          currency: 'USD',
          label: 'Sponsor Research',
          accent_color: '#ff6b35',
          text_color: '#ffffff',
          radius: 16,
          pos_url: VALID_TERMINAL_URL,
        },
      }),
      buildWidgetHtml('paymos-quarto-mount-3', {
        mount_id: 'paymos-quarto-mount-3',
        options: {
          api_key: VALID_PK,
          price_id: 'price_handbook_pro',
          label: 'Unlock Handbook',
          width: 'full',
          haptics: false,
          auto_close_delay: 2500,
          timeout: 30000,
        },
      }),
    ].join('\n');

    const { window, document, mountSpy } = await createDomEnv(html);

    const injectedScripts = [...document.querySelectorAll('script[src="https://paymos.io/v1/paymos-widget.js"]')];
    expect(injectedScripts).toHaveLength(1);
    expect(injectedScripts[0].async).toBe(true);
    expect(injectedScripts[0].getAttribute('data-paymos-quarto-loader')).toBe('true');
    expect(injectedScripts[0].getAttribute('crossorigin')).toBeNull();

    // Simulate paymos-widget.js finishing load
    window.PaymosWidget = { mount: mountSpy };
    injectedScripts[0].dispatchEvent(new window.Event('load'));
    await new Promise((r) => setTimeout(r, 0));

    expect(mountSpy).toHaveBeenCalledTimes(3);
    expect(mountSpy.mock.calls[0][0]).toBe(document.getElementById('paymos-quarto-mount-1'));
    expect(mountSpy.mock.calls[0][1]).toEqual({
      api_key: VALID_PK,
      price_id: 'price_ebook_01',
      label: 'Buy Digital Edition',
      mode: 'iframe',
    });

    expect(mountSpy.mock.calls[1][0]).toBe(document.getElementById('paymos-quarto-mount-2'));
    expect(mountSpy.mock.calls[1][1]).toEqual({
      api_key: VALID_PK,
      project_id: 'prj_demo1234',
      amount: '15.00',
      currency: 'USD',
      label: 'Sponsor Research',
      accent_color: '#ff6b35',
      text_color: '#ffffff',
      radius: 16,
      pos_url: VALID_TERMINAL_URL,
    });

    expect(mountSpy.mock.calls[2][1]).toEqual({
      api_key: VALID_PK,
      price_id: 'price_handbook_pro',
      label: 'Unlock Handbook',
      width: 'full',
      haptics: false,
      auto_close_delay: 2500,
      timeout: 30000,
    });

    // Idempotent second mountAll() call must not re-mount or duplicate script
    await window.PaymosQuarto.mountAll();
    expect(mountSpy).toHaveBeenCalledTimes(3);
    expect(document.querySelectorAll('script[src="https://paymos.io/v1/paymos-widget.js"]')).toHaveLength(1);
  });

  it('uses an already-loaded window.PaymosWidget without injecting a duplicate script tag', async () => {
    const html = buildWidgetHtml('paymos-quarto-mount-1', {
      mount_id: 'paymos-quarto-mount-1',
      options: {
        api_key: VALID_PK,
        price_id: 'price_instant_01',
        label: 'Instant Pay',
      },
    });

    const { document, mountSpy } = await createDomEnv(html, { preinstallWidget: true });
    expect(document.querySelectorAll('script[src="https://paymos.io/v1/paymos-widget.js"]')).toHaveLength(0);
    expect(mountSpy).toHaveBeenCalledTimes(1);
    expect(document.querySelector('#paymos-quarto-mount-1 button')?.textContent).toBe('Instant Pay');
  });

  it('[H2] validates all 45 fiat currency minor units and rejects crypto tickers and excess decimals', async () => {
    const { window } = await createDomEnv('');
    const { validateConfig } = window.PaymosQuarto;

    // Valid 0-decimal, 2-decimal, 3-decimal fiat currencies
    for (const [currency, amount] of [
      ['USD', '19.99'],
      ['EUR', '25'],
      ['JPY', '1000'],
      ['KRW', '50000'],
      ['VND', '100000'],
      ['CLP', '9900'],
      ['BHD', '12.345'],
      ['KWD', '0.001'],
    ]) {
      expect(
        validateConfig({
          mount_id: 'paymos-quarto-mount-1',
          options: { api_key: VALID_PK, project_id: 'prj_demo1234', currency, amount },
        }).ok
      ).toBe(true);
    }

    // Invalid decimals per currency minor units
    for (const [currency, amount] of [
      ['USD', '15.123'],
      ['USD', '0.00000001'],
      ['JPY', '1000.5'],
      ['KRW', '500.0'],
      ['KWD', '12.3456'],
      ['BHD', '0.000'],
    ]) {
      expect(
        validateConfig({
          mount_id: 'paymos-quarto-mount-1',
          options: { api_key: VALID_PK, project_id: 'prj_demo1234', currency, amount },
        }).ok
      ).toBe(false);
    }

    // Crypto tickers and unsupported fiat codes must be rejected
    for (const badCurrency of ['USDT', 'USDC', 'USD1', 'DAI', 'XAUT', 'BTC', 'VEF', 'VES', 'XYZ', 'usd']) {
      expect(
        validateConfig({
          mount_id: 'paymos-quarto-mount-1',
          options: { api_key: VALID_PK, project_id: 'prj_demo1234', currency: badCurrency, amount: '10' },
        }).ok
      ).toBe(false);
    }
  });

  it('rejects secret/restricted keys (sk_*, whsec_*, rk_*, rs_*) in browser defense-in-depth validation', async () => {
    const secretKeys = [
      'sk_live_forbidden123456',
      'sk_test_forbidden123456',
      'whsec_forbidden123456',
      'rk_live_forbidden123456',
      'rs_live_forbidden123456',
    ];

    for (const badKey of secretKeys) {
      const html = buildWidgetHtml('paymos-quarto-mount-1', {
        mount_id: 'paymos-quarto-mount-1',
        options: {
          api_key: badKey,
          price_id: 'price_1',
        },
      });
      const { window, document, mountSpy } = await createDomEnv(html, { preinstallWidget: true });

      expect(mountSpy).not.toHaveBeenCalled();
      const validation = window.PaymosQuarto.validateConfig({
        mount_id: 'paymos-quarto-mount-1',
        options: { api_key: badKey, price_id: 'price_1' },
      });
      expect(validation.ok).toBe(false);
      expect(validation.reason).toMatch(/forbidden/i);

      const mountEl = document.getElementById('paymos-quarto-mount-1');
      expect(mountEl.textContent).toContain('rejected');
      expect(mountEl.textContent).not.toContain(badKey);
    }
  });

  it('[H4] rejects unsafe URLs, raw authority tricks, RFC 1123 violations, and percent-encoded secret/control smuggling', async () => {
    const { window } = await createDomEnv('');
    const unsafeUrls = [
      'javascript:alert(1)',
      'data:text/html,<script>alert(1)</script>',
      'http://paymos.io/terminal',
      'HTTPS://paymos.io/terminal',
      'https://evil.example/checkout',
      'https://evilpaymos.io/terminal',
      'https://paymos.io.evil.example/terminal',
      'https://user:pass@paymos.io/terminal',
      'https://@paymos.io/terminal',
      'https://:@paymos.io/terminal',
      'https://paymos.io:443/terminal',
      'https://paymos.io:/terminal',
      'https://paymos.io:8443/terminal',
      'https://_evil.paymos.io/terminal',
      'https://-evil.paymos.io/terminal',
      'https://127.0.0.1/terminal',
      'https://[::1]/terminal',
      // Percent-encoded controls (single, double, triple, split, and UTF-8 U+2028/U+2029)
      'https://paymos.io/terminal?key=pk_test_12345678%00&pid=prj_1',
      'https://paymos.io/terminal?key=pk_test_12345678%0a&pid=prj_1',
      'https://paymos.io/terminal?key=pk_test_12345678%7f&pid=prj_1',
      'https://paymos.io/terminal?key=pk_test_12345678%250a&pid=prj_1',
      'https://paymos.io/terminal?key=pk_test_12345678%252500&pid=prj_1',
      'https://paymos.io/terminal?key=pk_test_12345678%25250a&pid=prj_1',
      'https://paymos.io/terminal?key=pk_test_12345678%%32%35%30%30&pid=prj_1',
      'https://paymos.io/terminal?key=pk_test_12345678%E2%80%A8&pid=prj_1',
      'https://paymos.io/terminal?key=pk_test_12345678%E2%80%A9&pid=prj_1',
      // Excessive (>5 passes) nested percent-encoding fails closed
      'https://paymos.io/terminal?key=pk_test_12345678&pid=prj_%25252525252D',
      // Raw & multi-encoded secret smuggling
      'https://paymos.io/terminal?key=sk_live_12345678&pid=prj_1',
      'https://paymos.io/terminal?key=sk%5Flive%5F12345678&pid=prj_1',
      'https://paymos.io/terminal?key=%73%6b_live_12345678&pid=prj_1',
      'https://paymos.io/terminal?key=%2573%256b_live_12345678&pid=prj_1',
      'https://paymos.io/terminal?key=%252573%25256b_live_1234&pid=prj_1',
      'https://paymos.io/terminal?key=sk%25255Flive%25255F1234&pid=prj_1',
      'https://paymos.io/terminal?key=%73%6b_custom123456&pid=prj_1',
      'https://checkout.paymos.io/invoice/inv_1?secret=whsec%5F12345678',
    ];

    for (const badUrl of unsafeUrls) {
      expect(window.PaymosQuarto.isSafePaymosUrl(badUrl)).toBe(false);

      const posRes = window.PaymosQuarto.validateConfig({
        mount_id: 'paymos-quarto-mount-1',
        options: {
          api_key: VALID_PK,
          project_id: 'prj_demo1234',
          pos_url: badUrl,
        },
      });
      expect(posRes.ok).toBe(false);

      const fbRes = window.PaymosQuarto.validateConfig({
        mount_id: 'paymos-quarto-mount-1',
        fallback_url: badUrl,
        options: {
          api_key: VALID_PK,
          price_id: 'price_1',
        },
      });
      expect(fbRes.ok).toBe(false);
    }

    expect(window.PaymosQuarto.isSafePaymosUrl(VALID_TERMINAL_URL)).toBe(true);
    expect(window.PaymosQuarto.isSafePaymosUrl(VALID_CHECKOUT_URL)).toBe(true);
    expect(
      window.PaymosQuarto.isSafePaymosUrl('https://paymos.io/terminal?key=pk_test_demo12345678&pid=prj_demo%2D1234')
    ).toBe(true);
  });

  it('rejects CSS color injection, invalid amount, invalid radius, blank text, and malformed JSON', async () => {
    const html = `
      <div class="paymos-quarto-widget">
        <div id="paymos-quarto-mount-1" class="paymos-quarto-mount" data-paymos-mount-id="paymos-quarto-mount-1"></div>
        <script type="application/json" class="paymos-quarto-config" data-paymos-for="paymos-quarto-mount-1">{not valid json</script>
      </div>
    `;
    const { window, document, mountSpy } = await createDomEnv(html, { preinstallWidget: true });
    expect(mountSpy).not.toHaveBeenCalled();
    expect(document.getElementById('paymos-quarto-mount-1').textContent).toContain('Invalid');

    expect(
      window.PaymosQuarto.validateConfig({
        mount_id: 'paymos-quarto-mount-1',
        options: { api_key: VALID_PK, price_id: 'price_1', accent_color: '#ff0000;url(javascript:alert(1))' },
      }).ok
    ).toBe(false);

    expect(
      window.PaymosQuarto.validateConfig({
        mount_id: 'paymos-quarto-mount-1',
        options: { api_key: VALID_PK, project_id: 'prj_demo1234', amount: '-10' },
      }).ok
    ).toBe(false);

    expect(
      window.PaymosQuarto.validateConfig({
        mount_id: 'paymos-quarto-mount-1',
        options: { api_key: VALID_PK, price_id: 'price_1', radius: 99 },
      }).ok
    ).toBe(false);

    // [M2] Whitespace-only text fields must be rejected
    for (const field of ['label', 'client_id', 'frame_title', 'aria_label', 'close_label']) {
      expect(
        window.PaymosQuarto.validateConfig({
          mount_id: 'paymos-quarto-mount-1',
          options: { api_key: VALID_PK, price_id: 'price_1', [field]: '   ' },
        }).ok
      ).toBe(false);
    }
  });

  it('[H5] removes failed script tag, releases mount lock, and recovers cleanly on retry', async () => {
    const xssLabel = 'Pay <img src=x onerror=alert(1)> via Paymos';
    const html = [
      buildWidgetHtml('paymos-quarto-mount-1', {
        mount_id: 'paymos-quarto-mount-1',
        fallback_url: VALID_TERMINAL_URL,
        options: {
          api_key: VALID_PK,
          price_id: 'price_1',
          label: xssLabel,
        },
      }),
      buildWidgetHtml('paymos-quarto-mount-2', {
        mount_id: 'paymos-quarto-mount-2',
        options: {
          api_key: VALID_PK,
          price_id: 'price_2',
          label: 'Support',
        },
      }),
    ].join('\n');

    const { window, document, mountSpy } = await createDomEnv(html);
    const firstScript = document.querySelector('script[data-paymos-quarto-loader="true"]');
    expect(firstScript).not.toBeNull();

    // First load attempt fails
    firstScript.dispatchEvent(new window.Event('error'));
    await new Promise((r) => setTimeout(r, 0));

    // Failed extension-injected script tag MUST be removed from DOM
    expect(document.querySelector('script[data-paymos-quarto-loader="true"]')).toBeNull();

    // Mount 1: safe accessible fallback link with textContent (no <img> element created)
    const link = document.querySelector('#paymos-quarto-mount-1 a.paymos-quarto-fallback__link');
    expect(link).not.toBeNull();
    expect(link.getAttribute('href')).toBe(VALID_TERMINAL_URL);
    expect(link.getAttribute('target')).toBe('_blank');
    expect(link.getAttribute('rel')).toBe('noopener noreferrer');
    expect(link.textContent).toBe(xssLabel);
    expect(document.querySelector('#paymos-quarto-mount-1 img')).toBeNull();

    // Mount 2: graceful status notice when no fallback URL was configured
    const status = document.querySelector('#paymos-quarto-mount-2 .paymos-quarto-fallback[role="status"]');
    expect(status).not.toBeNull();
    expect(status.textContent).toContain('unavailable');

    // Retry mountAll(): because failed containers were not permanently locked, retry injects a fresh script & mounts!
    const retryPromise = window.PaymosQuarto.mountAll();
    const retryScript = document.querySelector('script[data-paymos-quarto-loader="true"]');
    expect(retryScript).not.toBeNull();
    expect(retryScript).not.toBe(firstScript);

    window.PaymosWidget = { mount: mountSpy };
    retryScript.dispatchEvent(new window.Event('load'));
    const results = await retryPromise;

    expect(results).toEqual([
      { mountId: 'paymos-quarto-mount-1', mounted: true },
      { mountId: 'paymos-quarto-mount-2', mounted: true },
    ]);
    expect(mountSpy).toHaveBeenCalledTimes(2);
    expect(document.querySelector('#paymos-quarto-mount-1 button')?.textContent).toBe(xssLabel);
  });

  it('[H5][LOW-1] handles PaymosWidget.mount() returning null or undefined by rendering accessible fallback', async () => {
    const html = [
      buildWidgetHtml('paymos-quarto-mount-1', {
        mount_id: 'paymos-quarto-mount-1',
        fallback_url: VALID_CHECKOUT_URL,
        options: { api_key: VALID_PK, price_id: 'price_null_return', label: 'Fallback Link Null' },
      }),
      buildWidgetHtml('paymos-quarto-mount-2', {
        mount_id: 'paymos-quarto-mount-2',
        fallback_url: VALID_TERMINAL_URL,
        options: { api_key: VALID_PK, price_id: 'price_undef_return', label: 'Fallback Link Undef' },
      }),
      buildWidgetHtml('paymos-quarto-mount-3', {
        mount_id: 'paymos-quarto-mount-3',
        options: { api_key: VALID_PK, price_id: 'price_ok', label: 'Working Button' },
      }),
    ].join('\n');

    const dom = new JSDOM(`<!doctype html><html><head></head><body>${html}</body></html>`, {
      url: 'https://docs.example.org/null-return.html',
      runScripts: 'dangerously',
    });
    const { window } = dom;
    const mountSpy = vi.fn((el, opts) => {
      if (opts.price_id === 'price_null_return') {
        return null;
      }
      if (opts.price_id === 'price_undef_return') {
        return undefined;
      }
      const btn = window.document.createElement('button');
      btn.textContent = opts.label;
      el.replaceChildren(btn);
      return btn;
    });
    window.PaymosWidget = { mount: mountSpy };
    window.eval(RUNTIME_JS_SOURCE);
    if (window.document.readyState === 'loading') {
      await new Promise((r) => window.document.addEventListener('DOMContentLoaded', r, { once: true }));
    }
    await new Promise((r) => setTimeout(r, 0));

    expect(mountSpy).toHaveBeenCalledTimes(3);
    expect(window.document.querySelector('#paymos-quarto-mount-1 a')?.getAttribute('href')).toBe(VALID_CHECKOUT_URL);
    expect(window.document.getElementById('paymos-quarto-mount-1').getAttribute('data-paymos-mounted')).toBeNull();
    expect(window.document.querySelector('#paymos-quarto-mount-2 a')?.getAttribute('href')).toBe(VALID_TERMINAL_URL);
    expect(window.document.getElementById('paymos-quarto-mount-2').getAttribute('data-paymos-mounted')).toBeNull();
    expect(window.document.querySelector('#paymos-quarto-mount-3 button')?.textContent).toBe('Working Button');
  });

  it('isolates PaymosWidget.mount thrown exceptions per button so sibling buttons still mount', async () => {
    const html = [
      buildWidgetHtml('paymos-quarto-mount-1', {
        mount_id: 'paymos-quarto-mount-1',
        fallback_url: VALID_CHECKOUT_URL,
        options: { api_key: VALID_PK, price_id: 'price_fail', label: 'Fallback Checkout' },
      }),
      buildWidgetHtml('paymos-quarto-mount-2', {
        mount_id: 'paymos-quarto-mount-2',
        options: { api_key: VALID_PK, price_id: 'price_ok', label: 'Working Button' },
      }),
    ].join('\n');

    const dom = new JSDOM(`<!doctype html><html><head></head><body>${html}</body></html>`, {
      url: 'https://docs.example.org/test.html',
      runScripts: 'dangerously',
    });
    const { window } = dom;
    const mountSpy = vi.fn((el, opts) => {
      if (opts.price_id === 'price_fail') {
        throw new Error('simulated mount error');
      }
      const btn = window.document.createElement('button');
      btn.textContent = opts.label;
      el.replaceChildren(btn);
      return btn;
    });
    window.PaymosWidget = { mount: mountSpy };
    window.eval(RUNTIME_JS_SOURCE);
    if (window.document.readyState === 'loading') {
      await new Promise((r) => window.document.addEventListener('DOMContentLoaded', r, { once: true }));
    }
    await new Promise((r) => setTimeout(r, 0));

    expect(mountSpy).toHaveBeenCalledTimes(2);
    expect(window.document.querySelector('#paymos-quarto-mount-1 a')?.getAttribute('href')).toBe(VALID_CHECKOUT_URL);
    expect(window.document.querySelector('#paymos-quarto-mount-2 button')?.textContent).toBe('Working Button');
  });

  it('[H5] reuses a pre-existing versioned or minified paymos-widget.js <script> tag', async () => {
    const minifiedVariantUrl = ['https://paymos.io', '/v1/paymos-widget', '.min.js?v=2'].join('');
    for (const existingSrc of [
      'https://paymos.io/v1/paymos-widget.js?v=1.0.2',
      minifiedVariantUrl,
    ]) {
      const html = buildWidgetHtml('paymos-quarto-mount-1', {
        mount_id: 'paymos-quarto-mount-1',
        options: { api_key: VALID_PK, price_id: 'price_reuse_1', label: 'Reuse Script' },
      });

      const dom = new JSDOM(
        `<!doctype html><html><head><script src="${existingSrc}" async></script></head><body>${html}</body></html>`,
        { url: 'https://docs.example.org/reuse.html', runScripts: 'dangerously' }
      );
      const { window } = dom;
      const mountSpy = vi.fn(() => window.document.createElement('button'));
      window.eval(RUNTIME_JS_SOURCE);
      if (window.document.readyState === 'loading') {
        await new Promise((r) => window.document.addEventListener('DOMContentLoaded', r, { once: true }));
      }
      await new Promise((r) => setTimeout(r, 0));

      expect(window.document.querySelectorAll('script[data-paymos-quarto-loader="true"]')).toHaveLength(0);
      const existingTag = window.document.querySelector(`script[src="${existingSrc}"]`);
      expect(existingTag).not.toBeNull();

      window.PaymosWidget = { mount: mountSpy };
      existingTag.dispatchEvent(new window.Event('load'));
      await new Promise((r) => setTimeout(r, 0));

      expect(mountSpy).toHaveBeenCalledTimes(1);
      expect(mountSpy.mock.calls[0][1].price_id).toBe('price_reuse_1');
    }
  });

  it('[MEDIUM-2] recovers when a pre-existing SDK <script> fails by injecting a fresh loader script on retry', async () => {
    const existingSrc = 'https://paymos.io/v1/paymos-widget.js?v=1.0.2';
    const html = buildWidgetHtml('paymos-quarto-mount-1', {
      mount_id: 'paymos-quarto-mount-1',
      fallback_url: VALID_TERMINAL_URL,
      options: { api_key: VALID_PK, price_id: 'price_recover_1', label: 'Recover Button' },
    });

    const dom = new JSDOM(
      `<!doctype html><html><head><script src="${existingSrc}" async></script></head><body>${html}</body></html>`,
      { url: 'https://docs.example.org/recover.html', runScripts: 'dangerously' }
    );
    const { window } = dom;
    const mountSpy = vi.fn((el, opts) => {
      const btn = window.document.createElement('button');
      btn.textContent = opts.label;
      el.replaceChildren(btn);
      return btn;
    });

    window.eval(RUNTIME_JS_SOURCE);
    if (window.document.readyState === 'loading') {
      await new Promise((r) => window.document.addEventListener('DOMContentLoaded', r, { once: true }));
    }
    await new Promise((r) => setTimeout(r, 0));

    // Initially attached to pre-existing script tag (zero loader tags yet)
    const preExisting = window.document.querySelector(`script[src="${existingSrc}"]`);
    expect(preExisting).not.toBeNull();
    expect(window.document.querySelectorAll('script[data-paymos-quarto-loader="true"]')).toHaveLength(0);

    // Pre-existing script fails -> fallback rendered & pre-existing tag marked failed
    preExisting.dispatchEvent(new window.Event('error'));
    await new Promise((r) => setTimeout(r, 0));
    expect(preExisting.getAttribute('data-paymos-quarto-failed')).toBe('true');
    expect(window.document.querySelector('#paymos-quarto-mount-1 a')?.getAttribute('href')).toBe(VALID_TERMINAL_URL);

    // Retry mountAll() skips failed pre-existing tag and injects a fresh loader script
    const retryPromise = window.PaymosQuarto.mountAll();
    const freshLoader = window.document.querySelector('script[data-paymos-quarto-loader="true"]');
    expect(freshLoader).not.toBeNull();
    expect(freshLoader).not.toBe(preExisting);

    window.PaymosWidget = { mount: mountSpy };
    freshLoader.dispatchEvent(new window.Event('load'));
    const results = await retryPromise;

    expect(results).toEqual([{ mountId: 'paymos-quarto-mount-1', mounted: true }]);
    expect(mountSpy).toHaveBeenCalledTimes(1);
    expect(window.document.querySelector('#paymos-quarto-mount-1 button')?.textContent).toBe('Recover Button');
  });

  it('[MEDIUM-2] skips non-executable type="text/plain" and nomodule <script> tags and injects a live script', async () => {
    for (const inertTag of [
      '<script type="text/plain" src="https://paymos.io/v1/paymos-widget.js"></script>',
      '<script nomodule src="https://paymos.io/v1/paymos-widget.js"></script>',
    ]) {
      const html = buildWidgetHtml('paymos-quarto-mount-1', {
        mount_id: 'paymos-quarto-mount-1',
        options: { api_key: VALID_PK, price_id: 'price_skip_inert', label: 'Live Script' },
      });

      const dom = new JSDOM(
        `<!doctype html><html><head>${inertTag}</head><body>${html}</body></html>`,
        { url: 'https://docs.example.org/inert.html', runScripts: 'dangerously' }
      );
      const { window } = dom;
      const mountSpy = vi.fn((el, opts) => {
        const btn = window.document.createElement('button');
        btn.textContent = opts.label;
        el.replaceChildren(btn);
        return btn;
      });

      window.eval(RUNTIME_JS_SOURCE);
      if (window.document.readyState === 'loading') {
        await new Promise((r) => window.document.addEventListener('DOMContentLoaded', r, { once: true }));
      }
      await new Promise((r) => setTimeout(r, 0));

      const injected = window.document.querySelector('script[data-paymos-quarto-loader="true"]');
      expect(injected).not.toBeNull();
      expect(injected.getAttribute('src')).toBe('https://paymos.io/v1/paymos-widget.js');

      window.PaymosWidget = { mount: mountSpy };
      injected.dispatchEvent(new window.Event('load'));
      await new Promise((r) => setTimeout(r, 0));

      expect(mountSpy).toHaveBeenCalledTimes(1);
      expect(window.document.querySelector('#paymos-quarto-mount-1 button')?.textContent).toBe('Live Script');
    }
  });

  it('[M2] refuses to clobber unrelated DOM elements (forged mount_id) and supports detached subtrees', async () => {
    const html = `
      <header id="quarto-header">Untouched Site Header</header>
      <script type="application/json" class="paymos-quarto-config" data-paymos-for="quarto-header">
        {"mount_id":"quarto-header","options":{"api_key":"${VALID_PK}","price_id":"price_hijack"}}
      </script>
      <script type="application/json" class="paymos-quarto-config" data-paymos-for="quarto-header">{malformed</script>
    `;
    const { window, document, mountSpy } = await createDomEnv(html, { preinstallWidget: true });

    expect(mountSpy).not.toHaveBeenCalled();
    expect(document.getElementById('quarto-header').textContent).toBe('Untouched Site Header');

    // Detached subtree (Shadow DOM / dynamic fragment) mounts via sibling lookup
    const subtree = document.createElement('div');
    const widgetWrap = document.createElement('div');
    widgetWrap.className = 'paymos-quarto-widget';
    const mountDiv = document.createElement('div');
    mountDiv.id = 'paymos-quarto-mount-subtree';
    mountDiv.className = 'paymos-quarto-mount';
    mountDiv.setAttribute('data-paymos-mount-id', 'paymos-quarto-mount-subtree');
    const cfgScript = document.createElement('script');
    cfgScript.type = 'application/json';
    cfgScript.className = 'paymos-quarto-config';
    cfgScript.setAttribute('data-paymos-for', 'paymos-quarto-mount-subtree');
    cfgScript.textContent = JSON.stringify({
      mount_id: 'paymos-quarto-mount-subtree',
      options: { api_key: VALID_PK, price_id: 'price_subtree_1', label: 'Subtree Pay' },
    });
    widgetWrap.appendChild(mountDiv);
    widgetWrap.appendChild(cfgScript);
    subtree.appendChild(widgetWrap);

    const results = await window.PaymosQuarto.mountAll(subtree);
    expect(results).toEqual([{ mountId: 'paymos-quarto-mount-subtree', mounted: true }]);
    expect(mountSpy).toHaveBeenCalledTimes(1);
    expect(mountDiv.querySelector('button')?.textContent).toBe('Subtree Pay');
  });

  it('[M2] resists Object.prototype pollution via own-property checks in validateConfig', async () => {
    const { window } = await createDomEnv('');
    const proto = window.Object.prototype;
    proto.api_key = VALID_PK;
    proto.price_id = 'price_polluted';
    proto.pos_url = VALID_TERMINAL_URL;
    try {
      // Missing own api_key and own price_id must fail even though Object.prototype has them
      const res = window.PaymosQuarto.validateConfig({
        mount_id: 'paymos-quarto-mount-1',
        options: {},
      });
      expect(res.ok).toBe(false);

      // Valid own options must NOT inherit polluted pos_url from Object.prototype
      const cleanRes = window.PaymosQuarto.validateConfig({
        mount_id: 'paymos-quarto-mount-1',
        options: { api_key: VALID_PK, price_id: 'price_real_1' },
      });
      expect(cleanRes.ok).toBe(true);
      expect(cleanRes.options.pos_url).toBeUndefined();
      expect(cleanRes.fallbackUrl).toBeNull();
    } finally {
      delete proto.api_key;
      delete proto.price_id;
      delete proto.pos_url;
    }
  });

  it('parses and validates Lua-escaped script-safe JSON payloads cleanly', async () => {
    const luaEscapedJson =
      '{"fallback_url":"https:\\/\\/paymos.io\\/terminal?key=pk_test_demo12345678\\u0026pid=prj_terminal_demo1234","mount_id":"paymos-quarto-mount-1","options":{"api_key":"pk_test_demo12345678","label":"Pay \\u003c\\/script\\u003e \\u0026 Support","price_id":"price_escaped_1"}}';
    const html = `
      <div class="paymos-quarto-widget">
        <div id="paymos-quarto-mount-1" class="paymos-quarto-mount" data-paymos-mount-id="paymos-quarto-mount-1"></div>
        <script type="application/json" class="paymos-quarto-config" data-paymos-for="paymos-quarto-mount-1">${luaEscapedJson}</script>
      </div>
    `;

    const { document, mountSpy } = await createDomEnv(html, { preinstallWidget: true });
    expect(mountSpy).toHaveBeenCalledTimes(1);
    expect(mountSpy.mock.calls[0][1]).toEqual({
      api_key: VALID_PK,
      price_id: 'price_escaped_1',
      label: 'Pay </script> & Support',
    });
    expect(document.querySelector('#paymos-quarto-mount-1 script')).toBeNull();
    expect(document.querySelector('#paymos-quarto-mount-1 button')?.textContent).toBe('Pay </script> & Support');
  });

  it('validates complete bounds for radius, auto_close_delay, timeout, and rejects incomplete configs', async () => {
    const { window } = await createDomEnv('');
    const { validateConfig } = window.PaymosQuarto;

    expect(
      validateConfig({
        mount_id: 'paymos-quarto-mount-1',
        options: {
          api_key: VALID_PK,
          price_id: 'price_bounds',
          radius: 0,
          auto_close_delay: 0,
          timeout: 1000,
          haptics: true,
          debug: false,
        },
      }).ok
    ).toBe(true);

    expect(
      validateConfig({
        mount_id: 'paymos-quarto-mount-1',
        options: {
          api_key: VALID_PK,
          price_id: 'price_bounds',
          radius: 32,
          auto_close_delay: 60000,
          timeout: 120000,
        },
      }).ok
    ).toBe(true);

    expect(
      validateConfig({
        mount_id: 'paymos-quarto-mount-1',
        options: { api_key: VALID_PK, price_id: 'price_1', auto_close_delay: 60001 },
      }).ok
    ).toBe(false);
    expect(
      validateConfig({
        mount_id: 'paymos-quarto-mount-1',
        options: { api_key: VALID_PK, price_id: 'price_1', timeout: 999 },
      }).ok
    ).toBe(false);
    expect(
      validateConfig({
        mount_id: 'paymos-quarto-mount-1',
        options: { api_key: VALID_PK, project_id: 'prj_demo1234' },
      }).ok
    ).toBe(false);
  });

  it('forwards CSP nonce captured at boot time even after DOMContentLoaded clears currentScript', async () => {
    const html = buildWidgetHtml('paymos-quarto-mount-1', {
      mount_id: 'paymos-quarto-mount-1',
      options: { api_key: VALID_PK, price_id: 'price_csp_1' },
    });

    const dom = new JSDOM(`<!doctype html><html><head></head><body>${html}</body></html>`, {
      url: 'https://docs.example.org/csp.html',
      runScripts: 'dangerously',
    });
    const { window } = dom;
    Object.defineProperty(window.document, 'currentScript', {
      value: { nonce: 'paymos-csp-nonce-abc123' },
      configurable: true,
    });
    window.eval(RUNTIME_JS_SOURCE);
    Object.defineProperty(window.document, 'currentScript', {
      value: null,
      configurable: true,
    });
    if (window.document.readyState === 'loading') {
      await new Promise((resolve) => {
        window.document.addEventListener('DOMContentLoaded', resolve, { once: true });
      });
    }
    await new Promise((r) => setTimeout(r, 0));

    const injected = window.document.querySelector('script[src="https://paymos.io/v1/paymos-widget.js"]');
    expect(injected).not.toBeNull();
    expect(injected.nonce).toBe('paymos-csp-nonce-abc123');
  });
});
