import * as WebAuthnJSON from "@github/webauthn-json";

const FETCH_TIMEOUT = 15000; // ms

const DEBUG = false;

const ENDPOINTS = {
  verify: type => `/two_factor_authentication/verify/${type}`,
  options: type => `/two_factor_authentication/verification_options/${type}`,
  create: type => `/two_factor_authentication/credentials/${type}`,
  success: type => `/two_factor_authentication/credentials/${type}/success`,
  destroy: (type, id) => `/two_factor_authentication/credentials/${type}/${id}`,
  smsVerify: () => "/two_factor_authentication/credentials/sms/verify",
  smsConfirm: () => "/two_factor_authentication/credentials/sms/confirm",
  smsResend: () => "/two_factor_authentication/credentials/sms/resend"
};

// Only log and warn are gated by DEBUG; errors always print
const Logger = {
  log: (...args) => { if (DEBUG) console.log(...args); },
  warn: (...args) => { if (DEBUG) console.warn(...args); },
  error: (...args) => console.error(...args)
};

export function requiresReauthentication(status, data) {
  return status === 403 && typeof data?.redirect_url === "string" &&
    data.redirect_url.startsWith("/reauthentication/new?")
}

const Auth = {
  debug: DEBUG,

  // Turbo can replace the page token without reloading this module.
  getCSRFToken() {
    return document.querySelector('meta[name="csrf-token"]')?.getAttribute("content") || null;
  },

  getEndpointUrl(operation, type, id = null) {
    const fn = ENDPOINTS[operation];
    return fn ? fn(type, id) : '/two_factor_authentication';
  },

  // Fetch with a timeout; retries 502/503 responses with backoff
  async sendRequest(url, method, body = null, messages = {}) {
    const controller = new AbortController();
    const timeoutId = setTimeout(() => controller.abort(), FETCH_TIMEOUT);

    const options = {
      method,
      headers: {
        Accept: "application/json",
        "X-CSRF-Token": this.getCSRFToken()
      },
      credentials: 'same-origin',
      signal: controller.signal
    };
    if (body) {
      options.headers["Content-Type"] = "application/json";
      options.body = JSON.stringify(body);
    }

    const maxRetries = 3;
    let attempt = 0;
    let backoff = 500;

    while (attempt <= maxRetries) {
      try {
        const response = await fetch(url, options);
        if ([502, 503].includes(response.status) && attempt < maxRetries) {
          Logger.warn(`Transient ${response.status}, retry #${attempt + 1} in ${backoff}ms`);
          attempt++;
          await new Promise(res => setTimeout(res, backoff));
          backoff *= 2;
          continue;
        }
        clearTimeout(timeoutId);
        return this.handleResponse(response, messages);
      } catch (error) {
        if (error.name === 'AbortError') {
          clearTimeout(timeoutId);
          return this.formatError(messages.timedOut || "Request timed out. Please try again.");
        }
        clearTimeout(timeoutId);
        Logger.error("Network request failed:", error.name);
        return this.formatError(messages.networkError || "Network error. Please check your connection and try again.");
      }
    }

    clearTimeout(timeoutId);
    return this.formatError(messages.failed || "Operation failed after multiple attempts.");
  },

  async handleResponse(response, messages = {}) {
    if (response.ok) {
      const data = await response.json();
      Logger.log("Operation successful:", data);
      if (data.redirect_url) window.location.replace(data.redirect_url);
      return { success: true, data };
    } else {
      try {
        const errorData = await response.json();
        if (messages.reauthenticate && requiresReauthentication(response.status, errorData)) {
          return { ...this.formatError(messages.reauthenticate), reauthenticationRequired: true };
        }
        Logger.error(`Operation failed with status ${response.status}`);
        return {
          success: false,
          message: messages[errorData.error_code] || messages.failed || errorData.error || 'Operation failed',
          details: ''
        };
      } catch (_) {
        Logger.error(`Operation failed with status ${response.status}: invalid JSON response`);
        return this.formatError(messages.failed || `Operation failed (HTTP ${response.status}). Please try again.`);
      }
    }
  },

  formatError(message, details = "") {
    return { success: false, message, details };
  },

  // Target may be a DOM element or a callback(message, isError)
  updateFeedback(target, message, isError = true) {
    if (typeof target === 'function') {
      target(message, isError);
      return;
    }
    if (!target) return;
    target.textContent = message;
    target.classList.remove('hidden');
    isError ? target.classList.add('error') : target.classList.remove('error');
  },

  getErrorMessage(error) {
    const map = {
      NotAllowedError: "The operation was cancelled or timed out.",
      NotSupportedError: "Your browser doesn't support this feature or device.",
      SecurityError: "The operation was blocked for security reasons.",
      AbortError: "The operation was aborted.",
      InvalidStateError: "The device is not in a valid state for this operation."
    };
    return map[error.name] || "Failed to complete operation.";
  },

  async registerWebAuthnCredential(callbackUrl, credentialOptions, nickname, feedback, messages = {}) {
    this.updateFeedback(feedback, messages.preparing || "Preparing to register security key...", false);
    try {
      Logger.log("Requesting credential creation with options:", credentialOptions);
      const credential = await WebAuthnJSON.create({ publicKey: credentialOptions });
      Logger.log("Credential creation successful:", credential);

      const urlObj = new URL(callbackUrl, window.location.origin);
      const postUrl = urlObj.pathname;
      if (nickname) credential.credential_nickname = nickname;
      else Logger.warn("No nickname provided");

      const postData = { ...credential, credential_nickname: nickname };
      const result = await this.sendRequest(postUrl, 'POST', postData, messages);
      if (!result.success) this.updateFeedback(feedback, result.message);
      return result;
    } catch (error) {
      Logger.error("Registration failed:", error.name);
      const msg = messages[error.name] || messages.failed || this.getErrorMessage(error);
      this.updateFeedback(feedback, msg);
      return this.formatError(msg);
    }
  },

  async verifyWebAuthnCredential(credentialOptions, callbackUrl, feedback, messages = {}, onPromptClosed) {
    this.updateFeedback(feedback, messages.preparing || "Preparing to verify security key...", false);
    try {
      Logger.log("Requesting credential assertion with options:", credentialOptions);
      const credential = await WebAuthnJSON.get({ publicKey: credentialOptions });
      Logger.log("Assertion successful:", credential);

      const wrapped = { two_factor_authentication: credential };
      const url = callbackUrl || this.getEndpointUrl('verify', 'webauthn');
      const result = await this.sendRequest(url, 'POST', wrapped, messages);
      if (!result.success) this.updateFeedback(feedback, result.message);
      return result;
    } catch (error) {
      Logger.error("Verification failed:", error.name);
      if (["NotAllowedError", "AbortError", "TimeoutError"].includes(error.name)) onPromptClosed?.();
      const msg = messages[error.name] || messages.failed || this.getErrorMessage(error);
      this.updateFeedback(feedback, msg);
      return this.formatError(msg);
    }
  }
};

const registerWebAuthn = (callbackUrl, credentialOptions, nickname, feedback, messages) =>
  Auth.registerWebAuthnCredential(callbackUrl, credentialOptions, nickname, feedback, messages);

const verifyWebAuthn = (credentialOptions, callbackUrl, feedback, messages, onPromptClosed) =>
  Auth.verifyWebAuthnCredential(credentialOptions, callbackUrl, feedback, messages, onPromptClosed);

export {
  Auth as default,
  registerWebAuthn,
  verifyWebAuthn
};
