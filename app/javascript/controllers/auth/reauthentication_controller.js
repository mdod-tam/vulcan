import { Controller } from "@hotwired/stimulus"
import * as WebAuthnJSON from "@github/webauthn-json"

export default class extends Controller {
  static targets = ["password", "method", "methodButton", "code", "codePanel", "credential", "feedback"]
  static values = { optionsUrl: String, smsUrl: String, error: String, preparing: String, sending: String, chooseMethod: String }

  connect() {
    this.clearProof()
  }

  async useMethod(event) {
    const method = event.currentTarget.dataset.verificationMethod
    if (method === "webauthn" && !this.passwordTarget.reportValidity()) return

    this.methodTarget.value = method
    this.clearProof()
    let activePanel
    this.codePanelTargets.forEach(panel => {
      const selected = panel.dataset.verificationMethod === method
      panel.hidden = !selected
      panel.disabled = !selected
      if (selected) activePanel = panel
    })
    this.methodButtonTargets.forEach(button => {
      button.hidden = button.dataset.verificationMethod === activePanel?.dataset.verificationMethod
    })

    if (activePanel) {
      activePanel.querySelector("select, input").focus()
    } else {
      await this.verifyDevice()
    }
  }

  clearProof() {
    this.codeTargets.forEach(code => { code.value = "" })
    this.credentialTarget.value = ""
    this.feedbackTarget.textContent = ""
  }

  submit(event) {
    const method = this.methodTarget.value
    if (method && (method !== "webauthn" || this.credentialTarget.value)) return

    event.preventDefault()
    if (this.methodButtonTargets.some(button => button.disabled)) return

    this.feedbackTarget.textContent = this.chooseMethodValue
    this.feedbackTarget.focus()
  }

  async verifyDevice() {
    this.methodButtonTargets.forEach(button => { button.disabled = true })
    this.feedbackTarget.textContent = this.preparingValue
    try {
      const options = await this.request(this.optionsUrlValue)
      const credential = await WebAuthnJSON.get({ publicKey: options })
      this.credentialTarget.value = JSON.stringify(credential)
      this.element.requestSubmit()
    } catch {
      this.feedbackTarget.textContent = this.errorValue
      this.feedbackTarget.focus()
    } finally {
      this.methodButtonTargets.forEach(button => { button.disabled = false })
    }
  }

  async sendSms(event) {
    if (!this.passwordTarget.reportValidity()) return

    const button = event.currentTarget
    button.disabled = true
    this.feedbackTarget.textContent = this.sendingValue
    try {
      const result = await this.request(this.smsUrlValue)
      if (this.methodTarget.value !== "sms") return

      this.feedbackTarget.textContent = result.message
      button.closest("fieldset").querySelector('input[name="code"]').focus()
    } catch {
      if (this.methodTarget.value !== "sms") return

      this.feedbackTarget.textContent = this.errorValue
      this.feedbackTarget.focus()
    } finally {
      button.disabled = false
    }
  }

  async request(url) {
    const controller = new AbortController()
    const timeout = setTimeout(() => controller.abort(), 15000)
    try {
      const response = await fetch(url, {
        method: "POST", credentials: "same-origin", body: new FormData(this.element), signal: controller.signal,
        headers: { Accept: "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content }
      })
      if (!response.ok) throw new Error("reauthentication_refused")

      return await response.json()
    } finally {
      clearTimeout(timeout)
    }
  }
}
