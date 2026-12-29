import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["picker", "select"]

  connect() {
    this.update()
  }

  update() {
    const other = !!this.element.querySelector('input[value="other"]:checked, input[type="hidden"][value="other"]')
    this.pickerTarget.hidden = !other
    this.selectTarget.disabled = !other
    this.selectTarget.required = other
  }
}
