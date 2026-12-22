import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["code", "hint"]

  retry({ detail: { fetchResponse } }) {
    if (fetchResponse?.statusCode !== 422) return

    this.hintTarget.hidden = false
    this.codeTarget.setAttribute("aria-describedby", "app-help app-retry")
    this.codeTarget.setAttribute("aria-invalid", "true")
    this.codeTarget.focus()
    this.codeTarget.select()
  }

  clear() {
    this.hintTarget.hidden = true
    this.codeTarget.setAttribute("aria-describedby", "app-help")
    this.codeTarget.removeAttribute("aria-invalid")
  }
}
