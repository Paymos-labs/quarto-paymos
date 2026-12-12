/*!
 * Paymos Crypto Payments — Quarto Extension Runtime v1.0.0
 * https://github.com/Paymos-labs/quarto-paymos
 * MIT License — Copyright (c) 2026 Paymos Labs
 *
 * CSP-friendly, zero-dependency browser loader for Paymos Low-Code SDK widgets
 * embedded by {{< paymos-button >}} and {{< paymos-card >}} Quarto shortcodes.
 * Uses safe DOM node APIs only, with strict defense-in-depth config validation.
 */
(function (global) {
  'use strict';

  var EXTENSION_VERSION = '1.0.0';
  var SDK_SCRIPT_URL = 'https://paymos.io/v1/paymos-widget.js';
  var SDK_SCRIPT_ORIGIN = 'https://paymos.io';
  var SDK_SCRIPT_PATH_RE = /^\/v1\/paymos-widget(?:\.min)?\.js$/;
  var SDK_LOAD_TIMEOUT_MS = 15000;
  var MAX_DECODE_PASSES = 5;
  var LOADER_ATTR = 'data-paymos-quarto-loader';
  var FAILED_SCRIPT_ATTR = 'data-paymos-quarto-failed';
  var EXECUTABLE_SCRIPT_TYPES = Object.freeze({
    '': true,
    'text/javascript': true,
    'application/javascript': true,
    'text/ecmascript': true,
    'application/ecmascript': true,
    module: true,
  });

  var MOUNT_ID_RE = /^[A-Za-z][A-Za-z0-9_-]{0,63}$/;
  var PUBLISHABLE_KEY_RE = /^pk_(live|test)_[A-Za-z0-9_-]{4,128}$/;
  var FORBIDDEN_KEY_PREFIX_RE = /^(?:sk_|whsec_|rk_|rs_)/i;
  var FORBIDDEN_URL_SECRET_RE = /(?:sk_live_|sk_test_|whsec_|rk_live_|rk_test_|rs_live_|rs_test_)/i;
  var FORBIDDEN_QUERY_KEY_RE = /[?&]key=(?:sk_|rk_|rs_|whsec_)/i;
  var PRICE_ID_RE = /^price_[A-Za-z0-9_-]{1,128}$/;
  var PROJECT_ID_RE = /^prj_[A-Za-z0-9_-]{1,128}$/;
  var DNS_LABEL_RE = /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/;
  var HEX_COLOR_RE = /^#(?:[0-9A-Fa-f]{3}|[0-9A-Fa-f]{6})$/;
  var CONTROL_CHAR_RE = /[\u0000-\u001f\u007f\u2028\u2029]/;
  var UTF8_LINE_SEP_BYTES_RE = /\u00e2\u0080[\u00a8\u00a9]/;
  var DISALLOWED_URL_CHAR_RE = /[\u0000-\u0020\u007f-\uffff\\<>"'`]/;
  var RAW_AUTHORITY_FORBIDDEN_RE = /[@:[\]\\]/;

  // Canonical 45 ISO 4217 fiat currencies supported by Paymos Low-Code SDK & API,
  // mapped to their exact ISO 4217 minor-unit decimal precision.
  var FIAT_MINOR_UNITS = Object.freeze({
    // Zero-decimal currencies (4)
    JPY: 0, KRW: 0, VND: 0, CLP: 0,
    // Three-decimal currencies (2)
    BHD: 3, KWD: 3,
    // Two-decimal currencies (39)
    USD: 2, EUR: 2, GBP: 2, CHF: 2, CAD: 2, AUD: 2, NZD: 2,
    PLN: 2, CZK: 2, DKK: 2, SEK: 2, NOK: 2, HUF: 2,
    RUB: 2, UAH: 2, GEL: 2,
    CNY: 2, HKD: 2, INR: 2, IDR: 2, MYR: 2, PHP: 2, THB: 2, PKR: 2, SGD: 2,
    BRL: 2, MXN: 2, ARS: 2,
    TRY: 2, AED: 2, ILS: 2, NGN: 2, ZAR: 2,
    BDT: 2, BMD: 2, LKR: 2, MMK: 2, SAR: 2, TWD: 2,
  });

  var hasOwnProp = Object.prototype.hasOwnProperty;
  var sdkLoadPromise = null;
  var mountedNodes = typeof WeakSet === 'function' ? new WeakSet() : null;
  var inFlightNodes = typeof WeakSet === 'function' ? new WeakSet() : null;
  var failedSdkScripts = typeof WeakSet === 'function' ? new WeakSet() : null;
  var capturedScriptNonce =
    global.document && global.document.currentScript && global.document.currentScript.nonce
      ? global.document.currentScript.nonce
      : '';

  function hasOwn(obj, key) {
    return obj !== null && obj !== undefined && hasOwnProp.call(obj, key);
  }

  function getOwn(obj, key) {
    return hasOwn(obj, key) ? obj[key] : undefined;
  }

  function isPlainObject(value) {
    return value !== null && typeof value === 'object' && !Array.isArray(value);
  }

  function hasPercentEncodedControl(raw) {
    var re = /%([0-9A-Fa-f]{2})/g;
    var match;
    while ((match = re.exec(raw)) !== null) {
      var code = Number.parseInt(match[1], 16);
      if (code <= 0x1f || code === 0x7f) {
        return true;
      }
    }
    return false;
  }

  function percentDecodeOnce(raw) {
    return raw.replace(/%([0-9A-Fa-f]{2})/g, function (_m, hex) {
      return String.fromCharCode(Number.parseInt(hex, 16));
    });
  }

  function containsSecretInUrl(candidate) {
    return FORBIDDEN_URL_SECRET_RE.test(candidate) || FORBIDDEN_QUERY_KEY_RE.test(candidate);
  }

  function isSafePaymosUrl(raw) {
    if (typeof raw !== 'string' || raw.length === 0 || raw.length > 2048) {
      return false;
    }
    if (DISALLOWED_URL_CHAR_RE.test(raw)) {
      return false;
    }
    if (raw.slice(0, 8) !== 'https://') {
      return false;
    }

    // Inspect raw authority BEFORE new URL() so empty userinfo (@), default port (:443),
    // empty port (:), IPv6 brackets, and backslashes cannot be silently normalized away.
    var afterScheme = raw.slice(8);
    var sepIdx = afterScheme.search(/[/?#]/);
    var rawAuthority = sepIdx === -1 ? afterScheme : afterScheme.slice(0, sepIdx);
    if (!rawAuthority || RAW_AUTHORITY_FORBIDDEN_RE.test(rawAuthority)) {
      return false;
    }

    var rawHost = rawAuthority.toLowerCase();
    if (
      rawHost.length > 253 ||
      rawHost.charAt(0) === '.' ||
      rawHost.charAt(rawHost.length - 1) === '.' ||
      rawHost.indexOf('..') !== -1
    ) {
      return false;
    }

    // Strict RFC 1123 DNS label validation and IP literal rejection.
    var labels = rawHost.split('.');
    var allNumeric = true;
    for (var i = 0; i < labels.length; i += 1) {
      var label = labels[i];
      if (!DNS_LABEL_RE.test(label)) {
        return false;
      }
      if (!/^[0-9]+$/.test(label)) {
        allNumeric = false;
      }
    }
    if (allNumeric) {
      return false;
    }

    // Bounded fixpoint percent-decoding (up to MAX_DECODE_PASSES = 5) to block
    // multi-encoded control chars, UTF-8 U+2028/U+2029 bytes, secret smuggling,
    // and excessive nested encoding (>5 passes fails closed).
    var cur = raw;
    for (var pass = 0; pass < MAX_DECODE_PASSES; pass += 1) {
      if (
        hasPercentEncodedControl(cur) ||
        CONTROL_CHAR_RE.test(cur) ||
        UTF8_LINE_SEP_BYTES_RE.test(cur) ||
        containsSecretInUrl(cur)
      ) {
        return false;
      }
      var nextVal = percentDecodeOnce(cur);
      if (nextVal === cur) {
        break;
      }
      cur = nextVal;
    }
    if (
      hasPercentEncodedControl(cur) ||
      CONTROL_CHAR_RE.test(cur) ||
      UTF8_LINE_SEP_BYTES_RE.test(cur) ||
      containsSecretInUrl(cur)
    ) {
      return false;
    }
    if (percentDecodeOnce(cur) !== cur) {
      return false;
    }

    var parsed;
    try {
      parsed = new URL(raw);
    } catch (_e) {
      return false;
    }
    if (parsed.protocol !== 'https:') {
      return false;
    }
    if (parsed.username !== '' || parsed.password !== '' || parsed.port !== '') {
      return false;
    }
    var host = parsed.hostname.toLowerCase();
    if (host !== rawHost) {
      return false;
    }
    return host === 'paymos.io' || (host.length > 10 && host.slice(-10) === '.paymos.io');
  }

  function isSafeText(value, maxLen) {
    return (
      typeof value === 'string' &&
      value.length <= maxLen &&
      /\S/.test(value) &&
      !CONTROL_CHAR_RE.test(value)
    );
  }

  function isIntegerInRange(value, min, max) {
    return typeof value === 'number' && Number.isInteger(value) && value >= min && value <= max;
  }

  function isValidFiatAmount(amount, currency) {
    if (typeof amount !== 'string' || !hasOwn(FIAT_MINOR_UNITS, currency)) {
      return false;
    }
    var minorUnits = FIAT_MINOR_UNITS[currency];
    var pattern =
      minorUnits === 0
        ? /^(?:0|[1-9][0-9]{0,11})$/
        : new RegExp('^(?:0|[1-9][0-9]{0,11})(?:\\.[0-9]{1,' + minorUnits + '})?$');
    if (!pattern.test(amount)) {
      return false;
    }
    var parsedAmount = Number(amount);
    return Number.isFinite(parsedAmount) && parsedAmount > 0 && /[1-9]/.test(amount);
  }

  /**
   * Defense-in-depth re-validation of serialized shortcode JSON payload.
   * All property reads use own-property guards to resist prototype pollution.
   * Returns `{ ok: true, mountId, fallbackUrl, options }` or `{ ok: false, reason }`.
   */
  function validateConfig(payload) {
    if (!isPlainObject(payload)) {
      return { ok: false, reason: 'Invalid Paymos widget configuration payload.' };
    }

    var mountId = getOwn(payload, 'mount_id');
    if (typeof mountId !== 'string' || !MOUNT_ID_RE.test(mountId)) {
      return { ok: false, reason: 'Invalid Paymos mount_id.' };
    }

    var fallbackUrl = null;
    var rawFallbackUrl = getOwn(payload, 'fallback_url');
    if (rawFallbackUrl !== undefined && rawFallbackUrl !== null) {
      if (!isSafePaymosUrl(rawFallbackUrl)) {
        return { ok: false, reason: 'Disallowed Paymos fallback_url.' };
      }
      fallbackUrl = rawFallbackUrl;
    }

    var rawOpts = getOwn(payload, 'options');
    if (!isPlainObject(rawOpts)) {
      return { ok: false, reason: 'Missing Paymos widget options.' };
    }

    var apiKey = getOwn(rawOpts, 'api_key');
    if (typeof apiKey !== 'string' || apiKey.length === 0) {
      return { ok: false, reason: 'Missing api_key.' };
    }
    if (FORBIDDEN_KEY_PREFIX_RE.test(apiKey)) {
      return { ok: false, reason: 'Secret or restricted keys are forbidden in browser pages.' };
    }
    if (!PUBLISHABLE_KEY_RE.test(apiKey)) {
      return { ok: false, reason: 'Invalid publishable api_key format.' };
    }

    var clean = Object.create(null);
    clean.api_key = apiKey;

    var priceId = getOwn(rawOpts, 'price_id');
    if (priceId !== undefined) {
      if (typeof priceId !== 'string' || !PRICE_ID_RE.test(priceId)) {
        return { ok: false, reason: 'Invalid price_id.' };
      }
      clean.price_id = priceId;
    }

    var projectId = getOwn(rawOpts, 'project_id');
    if (projectId !== undefined) {
      if (typeof projectId !== 'string' || !PROJECT_ID_RE.test(projectId)) {
        return { ok: false, reason: 'Invalid project_id.' };
      }
      clean.project_id = projectId;
    }

    // Validate currency BEFORE amount so amount minor-unit precision matches the currency.
    var rawCurrency = getOwn(rawOpts, 'currency');
    var effectiveCurrency = 'USD';
    if (rawCurrency !== undefined) {
      if (typeof rawCurrency !== 'string' || !hasOwn(FIAT_MINOR_UNITS, rawCurrency)) {
        return { ok: false, reason: 'Unsupported fiat currency.' };
      }
      clean.currency = rawCurrency;
      effectiveCurrency = rawCurrency;
    }

    var rawAmount = getOwn(rawOpts, 'amount');
    if (rawAmount !== undefined) {
      if (!isValidFiatAmount(rawAmount, effectiveCurrency)) {
        return { ok: false, reason: 'Invalid amount for currency ' + effectiveCurrency + '.' };
      }
      clean.amount = rawAmount;
    }

    var rawPosUrl = getOwn(rawOpts, 'pos_url');
    if (rawPosUrl !== undefined) {
      if (!isSafePaymosUrl(rawPosUrl)) {
        return { ok: false, reason: 'Disallowed pos_url.' };
      }
      clean.pos_url = rawPosUrl;
    }

    if (!clean.price_id) {
      if (!clean.project_id || (!clean.amount && !clean.pos_url)) {
        return { ok: false, reason: 'Incomplete payment target (price_id or project_id + amount/pos_url).' };
      }
    }

    var clientId = getOwn(rawOpts, 'client_id');
    if (clientId !== undefined) {
      if (!isSafeText(clientId, 128)) {
        return { ok: false, reason: 'Invalid client_id.' };
      }
      clean.client_id = clientId;
    }

    var label = getOwn(rawOpts, 'label');
    if (label !== undefined) {
      if (!isSafeText(label, 120)) {
        return { ok: false, reason: 'Invalid label.' };
      }
      clean.label = label;
    }

    var mode = getOwn(rawOpts, 'mode');
    if (mode !== undefined) {
      if (mode !== 'iframe' && mode !== 'redirect') {
        return { ok: false, reason: 'Invalid mode.' };
      }
      clean.mode = mode;
    }

    var width = getOwn(rawOpts, 'width');
    if (width !== undefined) {
      if (width !== 'auto' && width !== 'full') {
        return { ok: false, reason: 'Invalid width.' };
      }
      clean.width = width;
    }

    var target = getOwn(rawOpts, 'target');
    if (target !== undefined) {
      if (target !== '_self' && target !== '_blank') {
        return { ok: false, reason: 'Invalid target.' };
      }
      clean.target = target;
    }

    var accentColor = getOwn(rawOpts, 'accent_color');
    if (accentColor !== undefined) {
      if (typeof accentColor !== 'string' || !HEX_COLOR_RE.test(accentColor)) {
        return { ok: false, reason: 'Invalid accent_color.' };
      }
      clean.accent_color = accentColor.toLowerCase();
    }

    var textColor = getOwn(rawOpts, 'text_color');
    if (textColor !== undefined) {
      if (typeof textColor !== 'string' || !HEX_COLOR_RE.test(textColor)) {
        return { ok: false, reason: 'Invalid text_color.' };
      }
      clean.text_color = textColor.toLowerCase();
    }

    var radius = getOwn(rawOpts, 'radius');
    if (radius !== undefined) {
      if (!isIntegerInRange(radius, 0, 32)) {
        return { ok: false, reason: 'Invalid radius.' };
      }
      clean.radius = radius;
    }

    var frameTitle = getOwn(rawOpts, 'frame_title');
    if (frameTitle !== undefined) {
      if (!isSafeText(frameTitle, 160)) {
        return { ok: false, reason: 'Invalid frame_title.' };
      }
      clean.frame_title = frameTitle;
    }

    var ariaLabel = getOwn(rawOpts, 'aria_label');
    if (ariaLabel !== undefined) {
      if (!isSafeText(ariaLabel, 160)) {
        return { ok: false, reason: 'Invalid aria_label.' };
      }
      clean.aria_label = ariaLabel;
    }

    var closeLabel = getOwn(rawOpts, 'close_label');
    if (closeLabel !== undefined) {
      if (!isSafeText(closeLabel, 120)) {
        return { ok: false, reason: 'Invalid close_label.' };
      }
      clean.close_label = closeLabel;
    }

    var autoCloseDelay = getOwn(rawOpts, 'auto_close_delay');
    if (autoCloseDelay !== undefined) {
      if (!isIntegerInRange(autoCloseDelay, 0, 60000)) {
        return { ok: false, reason: 'Invalid auto_close_delay.' };
      }
      clean.auto_close_delay = autoCloseDelay;
    }

    var timeout = getOwn(rawOpts, 'timeout');
    if (timeout !== undefined) {
      if (!isIntegerInRange(timeout, 1000, 120000)) {
        return { ok: false, reason: 'Invalid timeout.' };
      }
      clean.timeout = timeout;
    }

    var haptics = getOwn(rawOpts, 'haptics');
    if (haptics !== undefined) {
      if (typeof haptics !== 'boolean') {
        return { ok: false, reason: 'Invalid haptics.' };
      }
      clean.haptics = haptics;
    }

    var debug = getOwn(rawOpts, 'debug');
    if (debug !== undefined) {
      if (typeof debug !== 'boolean') {
        return { ok: false, reason: 'Invalid debug.' };
      }
      clean.debug = debug;
    }

    return {
      ok: true,
      mountId: mountId,
      fallbackUrl: fallbackUrl || (hasOwn(clean, 'pos_url') ? clean.pos_url : null),
      options: clean,
    };
  }

  function clearNode(node) {
    if (typeof node.replaceChildren === 'function') {
      node.replaceChildren();
    } else {
      while (node.firstChild) {
        node.removeChild(node.firstChild);
      }
    }
  }

  function renderFallback(mountEl, fallbackUrl, label, message) {
    if (!mountEl || !global.document) {
      return;
    }
    var doc = global.document;
    clearNode(mountEl);

    var wrapper = doc.createElement('span');
    wrapper.className = 'paymos-quarto-fallback';
    wrapper.setAttribute('role', 'status');

    if (fallbackUrl && isSafePaymosUrl(fallbackUrl)) {
      var link = doc.createElement('a');
      link.className = 'paymos-quarto-fallback__link';
      link.setAttribute('href', fallbackUrl);
      link.setAttribute('target', '_blank');
      link.setAttribute('rel', 'noopener noreferrer');
      link.textContent = label || 'Pay with crypto via Paymos';
      wrapper.appendChild(link);
    } else {
      var text = doc.createElement('span');
      text.className = 'paymos-quarto-fallback__text';
      text.textContent = message || 'Paymos payment button is currently unavailable.';
      wrapper.appendChild(text);
    }

    mountEl.appendChild(wrapper);
  }

  function isMatchingSdkScriptUrl(src) {
    if (typeof src !== 'string' || src.length === 0) {
      return false;
    }
    var baseHref = global.location && global.location.href ? global.location.href : undefined;
    var parsed;
    try {
      parsed = baseHref ? new URL(src, baseHref) : new URL(src);
    } catch (_e) {
      return false;
    }
    return parsed.origin === SDK_SCRIPT_ORIGIN && SDK_SCRIPT_PATH_RE.test(parsed.pathname);
  }

  function isFailedSdkScript(el) {
    return Boolean(
      (failedSdkScripts && failedSdkScripts.has(el)) || el.getAttribute(FAILED_SCRIPT_ATTR) === 'true'
    );
  }

  function markFailedSdkScript(el) {
    if (!el) {
      return;
    }
    if (failedSdkScripts) {
      failedSdkScripts.add(el);
    }
    el.setAttribute(FAILED_SCRIPT_ATTR, 'true');
  }

  function isExecutableScriptElement(el) {
    if (el.noModule === true || (typeof el.hasAttribute === 'function' && el.hasAttribute('nomodule'))) {
      return false;
    }
    var rawType = typeof el.getAttribute === 'function' ? el.getAttribute('type') : '';
    var normalizedType = typeof rawType === 'string' ? rawType.trim().toLowerCase() : '';
    return hasOwn(EXECUTABLE_SCRIPT_TYPES, normalizedType);
  }

  function findExistingSdkScript(doc) {
    var scripts = doc.getElementsByTagName('script');
    for (var i = 0; i < scripts.length; i += 1) {
      var el = scripts[i];
      if (isFailedSdkScript(el) || !isExecutableScriptElement(el)) {
        continue;
      }
      var src = el.getAttribute('src');
      if (src && isMatchingSdkScriptUrl(src)) {
        return el;
      }
    }
    return null;
  }

  function getScriptNonce(doc) {
    if (capturedScriptNonce) {
      return capturedScriptNonce;
    }
    var current = doc.currentScript;
    if (current && current.nonce) {
      return current.nonce;
    }
    return '';
  }

  /**
   * Load https://paymos.io/v1/paymos-widget.js once per page with a single shared promise.
   * Removes extension-injected script elements on error/timeout so retries load cleanly.
   */
  function loadSdk() {
    if (global.PaymosWidget && typeof global.PaymosWidget.mount === 'function') {
      return Promise.resolve(global.PaymosWidget);
    }
    if (sdkLoadPromise) {
      return sdkLoadPromise;
    }
    if (!global.document) {
      return Promise.reject(new Error('Document is unavailable.'));
    }

    var doc = global.document;
    var nonce = getScriptNonce(doc);

    sdkLoadPromise = new Promise(function (resolve, reject) {
      var settled = false;
      var timer = null;
      var existing = findExistingSdkScript(doc);
      var script = existing || doc.createElement('script');

      function removeInjectedScript() {
        if (!existing && script.getAttribute(LOADER_ATTR) === 'true' && script.parentNode) {
          script.parentNode.removeChild(script);
        }
      }

      function handleLoadFailure() {
        if (existing) {
          markFailedSdkScript(existing);
        } else {
          removeInjectedScript();
        }
      }

      function finish(err) {
        if (settled) {
          return;
        }
        settled = true;
        if (timer !== null) {
          global.clearTimeout(timer);
          timer = null;
        }
        if (err) {
          sdkLoadPromise = null;
          handleLoadFailure();
          reject(err);
          return;
        }
        if (global.PaymosWidget && typeof global.PaymosWidget.mount === 'function') {
          resolve(global.PaymosWidget);
        } else {
          sdkLoadPromise = null;
          handleLoadFailure();
          reject(new Error('PaymosWidget.mount was not initialized after loading SDK.'));
        }
      }

      timer = global.setTimeout(function () {
        finish(new Error('Timed out loading Paymos Widget SDK.'));
      }, SDK_LOAD_TIMEOUT_MS);

      script.addEventListener(
        'load',
        function () {
          finish(null);
        },
        { once: true }
      );
      script.addEventListener(
        'error',
        function () {
          finish(new Error('Failed to load Paymos Widget SDK.'));
        },
        { once: true }
      );

      if (!existing) {
        script.setAttribute(LOADER_ATTR, 'true');
        script.src = SDK_SCRIPT_URL;
        script.async = true;
        if (nonce) {
          script.nonce = nonce;
        }
        var targetParent = doc.head || doc.body || doc.documentElement;
        if (!targetParent) {
          finish(new Error('Unable to append Paymos Widget SDK script.'));
          return;
        }
        targetParent.appendChild(script);
      }
    });

    return sdkLoadPromise;
  }

  function isValidMountContainer(node, targetId) {
    return Boolean(
      node &&
        node.nodeType === 1 &&
        node.classList &&
        node.classList.contains('paymos-quarto-mount') &&
        node.getAttribute('data-paymos-mount-id') === targetId
    );
  }

  /**
   * Resolve the mount container safely:
   *  1. Prefer a direct sibling inside scriptEl.parentElement (works in Shadow DOM & subtrees).
   *  2. Fall back to scoped lookup ONLY when the matched element is a genuine
   *     .paymos-quarto-mount[data-paymos-mount-id="<targetId>"] container.
   */
  function resolveMountElement(scriptEl, targetId, scope) {
    var parent = scriptEl && scriptEl.parentElement;
    if (parent && parent.children) {
      for (var i = 0; i < parent.children.length; i += 1) {
        var sibling = parent.children[i];
        if (sibling !== scriptEl && sibling.id === targetId && isValidMountContainer(sibling, targetId)) {
          return sibling;
        }
      }
    }

    var candidate = null;
    if (scope && typeof scope.getElementById === 'function') {
      candidate = scope.getElementById(targetId);
    } else if (scope && typeof scope.querySelector === 'function') {
      candidate = scope.querySelector('#' + targetId);
    }
    return isValidMountContainer(candidate, targetId) ? candidate : null;
  }

  function isAlreadyMounted(node) {
    if (mountedNodes && mountedNodes.has(node)) {
      return true;
    }
    return node.getAttribute('data-paymos-mounted') === 'true';
  }

  function markMounted(node) {
    if (mountedNodes) {
      mountedNodes.add(node);
    }
    node.setAttribute('data-paymos-mounted', 'true');
  }

  function isInFlight(node) {
    return Boolean(inFlightNodes && inFlightNodes.has(node));
  }

  function setInFlight(node, active) {
    if (!inFlightNodes) {
      return;
    }
    if (active) {
      inFlightNodes.add(node);
    } else {
      inFlightNodes.delete(node);
    }
  }

  /**
   * Discover all Paymos config blocks in the document or subtree, validate them,
   * load the SDK once, and mount every button safely.
   */
  function mountAll(root) {
    if (!global.document) {
      return Promise.resolve([]);
    }

    var scope = root && typeof root.querySelectorAll === 'function' ? root : global.document;
    var configNodes = scope.querySelectorAll('script.paymos-quarto-config[type="application/json"]');
    if (!configNodes || configNodes.length === 0) {
      return Promise.resolve([]);
    }

    var pending = [];
    for (var i = 0; i < configNodes.length; i += 1) {
      var scriptEl = configNodes[i];
      var parsed = null;
      try {
        parsed = JSON.parse(scriptEl.textContent || '');
      } catch (_parseErr) {
        var badTargetId = scriptEl.getAttribute('data-paymos-for');
        if (badTargetId && MOUNT_ID_RE.test(badTargetId)) {
          var badNode = resolveMountElement(scriptEl, badTargetId, scope);
          if (badNode && !isAlreadyMounted(badNode) && !isInFlight(badNode)) {
            markMounted(badNode);
            renderFallback(badNode, null, null, 'Invalid Paymos widget configuration.');
          }
        }
        continue;
      }

      var checked = validateConfig(parsed);
      var targetId = checked.ok
        ? checked.mountId
        : (typeof scriptEl.getAttribute === 'function' ? scriptEl.getAttribute('data-paymos-for') : null);
      if (!targetId || !MOUNT_ID_RE.test(targetId)) {
        continue;
      }

      var mountEl = resolveMountElement(scriptEl, targetId, scope);
      if (!mountEl || isAlreadyMounted(mountEl) || isInFlight(mountEl)) {
        continue;
      }

      if (!checked.ok) {
        markMounted(mountEl);
        if (global.console && typeof global.console.error === 'function') {
          global.console.error('[paymos-quarto] Rejected widget config:', checked.reason);
        }
        renderFallback(mountEl, null, null, 'Paymos widget configuration was rejected.');
        continue;
      }

      setInFlight(mountEl, true);
      pending.push({
        mountEl: mountEl,
        config: checked,
      });
    }

    if (pending.length === 0) {
      return Promise.resolve([]);
    }

    return loadSdk()
      .then(function (sdk) {
        var results = [];
        for (var j = 0; j < pending.length; j += 1) {
          var item = pending[j];
          try {
            var rendered = sdk.mount(item.mountEl, item.config.options);
            setInFlight(item.mountEl, false);
            if (rendered === null || rendered === undefined) {
              if (global.console && typeof global.console.error === 'function') {
                global.console.error('[paymos-quarto] PaymosWidget.mount returned no element for', item.config.mountId);
              }
              renderFallback(
                item.mountEl,
                item.config.fallbackUrl,
                item.config.options.label,
                'Paymos payment button is currently unavailable.'
              );
              results.push({ mountId: item.config.mountId, mounted: false });
            } else {
              markMounted(item.mountEl);
              results.push({ mountId: item.config.mountId, mounted: true });
            }
          } catch (mountErr) {
            setInFlight(item.mountEl, false);
            if (global.console && typeof global.console.error === 'function') {
              global.console.error(
                '[paymos-quarto] Failed to mount Paymos widget:',
                mountErr && mountErr.message ? mountErr.message : 'unknown error'
              );
            }
            renderFallback(
              item.mountEl,
              item.config.fallbackUrl,
              item.config.options.label,
              'Paymos payment button is currently unavailable.'
            );
            results.push({ mountId: item.config.mountId, mounted: false });
          }
        }
        return results;
      })
      .catch(function (loadErr) {
        if (global.console && typeof global.console.error === 'function') {
          global.console.error(
            '[paymos-quarto] Unable to load Paymos Widget SDK:',
            loadErr && loadErr.message ? loadErr.message : 'network error'
          );
        }
        var results = [];
        for (var k = 0; k < pending.length; k += 1) {
          var entry = pending[k];
          // Release in-flight lock without marking permanently mounted so retry succeeds cleanly.
          setInFlight(entry.mountEl, false);
          renderFallback(
            entry.mountEl,
            entry.config.fallbackUrl,
            entry.config.options.label,
            'Paymos payment button is currently unavailable.'
          );
          results.push({ mountId: entry.config.mountId, mounted: false });
        }
        return results;
      });
  }

  function resetLoaderForTests() {
    sdkLoadPromise = null;
  }

  function init() {
    if (!global.document) {
      return;
    }
    if (global.document.readyState === 'loading') {
      global.document.addEventListener(
        'DOMContentLoaded',
        function () {
          mountAll();
        },
        { once: true }
      );
    } else {
      mountAll();
    }
  }

  var api = Object.freeze({
    version: EXTENSION_VERSION,
    sdkScriptUrl: SDK_SCRIPT_URL,
    mountAll: mountAll,
    loadSdk: loadSdk,
    validateConfig: validateConfig,
    isSafePaymosUrl: isSafePaymosUrl,
    _resetLoaderForTests: resetLoaderForTests,
  });

  if (!global.PaymosQuarto) {
    try {
      Object.defineProperty(global, 'PaymosQuarto', {
        value: api,
        writable: false,
        configurable: true,
        enumerable: true,
      });
    } catch (_defineErr) {
      global.PaymosQuarto = api;
    }
  }

  init();
})(typeof window !== 'undefined' ? window : globalThis);
