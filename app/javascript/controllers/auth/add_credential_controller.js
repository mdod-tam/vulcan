import { Controller } from "@hotwired/stimulus"
import { railsRequest } from "../../services/rails_request"
import { registerWebAuthn, requiresReauthentication } from "../../auth.js"

class AddCredentialController extends Controller {
  static values = { callbackUrl: String, messages: Object }
  static targets = ["nicknameInput", "submitButton", "statusMessage", "reauthenticate"]

  connect() {
    if (process.env.NODE_ENV !== 'production') {
      console.log("AddCredentialController connected")
    }

    if (!this.hasCallbackUrlValue) {
      console.error("AddCredentialController requires a callback-url value.")
    }

    this.requestKey = `add-credential-${this.identifier}-${Date.now()}`

    // The form submits through the register action.
    this.form = this.element;
  }

  disconnect() {
    railsRequest.cancel(this.requestKey)
  }

  async register(event) {
    event.preventDefault();
    if (this.hasSubmitButtonTarget && this.submitButtonTarget.disabled) return
    this.clearNicknameError();

    if (process.env.NODE_ENV !== 'production') {
      console.log("Preparing your security key...")
    }
    if (this.hasSubmitButtonTarget) {
      this.submitButtonTarget.disabled = true;
    }

    const nickname = this.hasNicknameInputTarget ? this.nicknameInputTarget.value : null;
    if (!nickname) {
      this.showNicknameError(this.messagesValue.name)
      if (this.hasSubmitButtonTarget) {
        this.submitButtonTarget.disabled = false;
      }
      return;
    }

    try {
      if (process.env.NODE_ENV !== 'production') {
        console.log("Form action:", this.form.action)
      }

      const result = await railsRequest.perform({
        method: 'post',
        url: this.form.action,
        headers: { Accept: 'application/json' },
        body: {}, // Empty JSON body (server gets type from URL)
        key: this.requestKey
      })

      if (result.success) {
        const credentialOptions = result.data;
        if (process.env.NODE_ENV !== 'production') {
          console.log("Received credential options:", credentialOptions)
        }
        if (process.env.NODE_ENV !== 'production') {
          console.log("Please follow your browser's prompts to register your security key...")
        }

        if (!this.hasCallbackUrlValue) {
          console.error("Missing callback URL value. Check the data attribute in the view.");
          console.error("Configuration error. Please try again or contact support.");
          this.showRegistrationError(this.messagesValue.failed);
          if (this.hasSubmitButtonTarget) {
            this.submitButtonTarget.disabled = false;
          }
          return;
        }

        const callbackUrl = `${this.callbackUrlValue}?credential_nickname=${encodeURIComponent(nickname)}`;
        if (process.env.NODE_ENV !== 'production') {
          console.log("Using callback URL:", callbackUrl)
        }

        // This controller displays registration errors returned by auth.js.
        const webauthnResult = await registerWebAuthn(callbackUrl, credentialOptions, nickname, null, this.messagesValue);

        if (webauthnResult.reauthenticationRequired) return this.showReauthentication()

        if (!webauthnResult.success) {
          console.error("Security key registration failed:", webauthnResult.message || "Unknown error");
          console.error("Error details:", webauthnResult.details);
          this.showRegistrationError(webauthnResult.message);

          if (this.hasSubmitButtonTarget) {
            this.submitButtonTarget.disabled = false;
          }
        }
        // A successful registration redirects from auth.js.
      } else {
        this.showRegistrationError(this.messagesValue.failed || result.message)
        if (this.hasSubmitButtonTarget) {
          this.submitButtonTarget.disabled = false;
        }
      }

    } catch (error) {
      if (requiresReauthentication(error.status, error.data)) return this.showReauthentication()

      console.error("Error in WebAuthn flow:", error.name);
      this.showRegistrationError(this.messagesValue.failed || error.message);

      if (this.hasSubmitButtonTarget) {
        this.submitButtonTarget.disabled = false;
      }
    }
  }

  showReauthentication() {
    this.showRegistrationError(this.messagesValue.reauthenticate)
    this.nicknameInputTarget.readOnly = true
    this.submitButtonTarget.classList.add("hidden")
    this.reauthenticateTarget.classList.remove("hidden")
    this.reauthenticateTarget.focus()
  }

  clearNicknameError() {
    if (!this.hasNicknameInputTarget) return;

    this.nicknameInputTarget.classList.remove("border-danger-500");
    if (this.hasStatusMessageTarget) {
      this.statusMessageTarget.textContent = "";
      this.statusMessageTarget.classList.add("hidden");
    }
  }

  showNicknameError(message) {
    if (this.hasNicknameInputTarget) {
      this.nicknameInputTarget.focus();
      this.nicknameInputTarget.classList.add("border-danger-500");
    }

    this.showRegistrationError(message);
  }

  showRegistrationError(message) {
    if (this.hasStatusMessageTarget) {
      this.statusMessageTarget.textContent = message;
      this.statusMessageTarget.classList.remove("hidden");
    }
  }
}

export default AddCredentialController
