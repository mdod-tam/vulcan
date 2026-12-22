import { Controller } from "@hotwired/stimulus"
import { verifyWebAuthn } from "../../auth"

class CredentialAuthenticatorController extends Controller {
  static targets = [
    "webauthnForm",
    "verificationButton",
    "intro",
    "incomplete",
    "feedback"
  ]
  static values = { messages: Object, verificationUrl: String, retry: String }

  async startVerification(event) {
    event.preventDefault()
    if (!this.hasWebauthnFormTarget) return

    const button = this.verificationButtonTarget
    if (button.disabled) return

    let failureMessage = this.messagesValue.optionsError
    try {
      button.disabled = true
      button.setAttribute("aria-disabled", "true")
      this.introTarget.hidden = true
      this.incompleteTarget.hidden = true
      this.feedbackTarget.textContent = this.messagesValue.preparing
      this.feedbackTarget.classList.remove("error")

      const form = this.webauthnFormTarget
      const formData = new FormData(form)
      let challenge = formData.get('challenge')
      let timeout = parseInt(formData.get('timeout')) || 30000
      let rpId = formData.get('rp_id')
      let allowCredentials

      try {
        allowCredentials = JSON.parse(formData.get('allow_credentials') || '[]')
      } catch {
        allowCredentials = []
      }

      if (!challenge) {
        const response = await fetch(form.action || '/two_factor_authentication/verification_options/webauthn', {
          headers: { "Accept": "application/json" },
          credentials: "same-origin"
        })
        if (!response.ok) {
          console.error(`Security-key options request failed with status ${response.status}`)
          this.feedbackTarget.classList.add("error")
          this.feedbackTarget.textContent = response.status === 401
            ? (this.messagesValue.user_session || this.messagesValue.optionsError)
            : this.messagesValue.optionsError
          return
        }
        const options = await response.json()

        challenge = options.challenge
        timeout = options.timeout || 30000
        rpId = options.rpId
        allowCredentials = options.allowCredentials || []
      }

      if (!challenge) {
        this.feedbackTarget.classList.add("error")
        this.feedbackTarget.textContent = this.messagesValue.optionsError
        return
      }

      failureMessage = this.messagesValue.failed
      const result = await verifyWebAuthn(
        { challenge, timeout, rpId, allowCredentials, userVerification: "required" },
        this.verificationUrlValue,
        this.feedbackTarget,
        this.messagesValue,
        () => {
          this.incompleteTarget.hidden = false
          button.textContent = this.retryValue
        }
      )
      if (result.success) this.feedbackTarget.textContent = this.messagesValue.verified
    } catch (error) {
      console.error("Security-key verification could not be completed:", error.name)
      if (this.hasFeedbackTarget) {
        this.feedbackTarget.classList.add("error")
        this.feedbackTarget.textContent = failureMessage
      }
    } finally {
      button.disabled = false
      button.setAttribute("aria-disabled", "false")
    }
  }

}

export default CredentialAuthenticatorController
