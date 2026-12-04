import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["shared"]
  static values = { message: String }

  connect() {
    this.sharedTarget.disabled = false
  }

  prepare() {
    if (this.sharedTarget.checked) {
      this.element.dataset.turboConfirm = this.messageValue
    } else {
      delete this.element.dataset.turboConfirm
    }
  }
}
