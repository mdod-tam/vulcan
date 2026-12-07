import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["status", "destination", "address", "confirmation"]

  connect() {
    this.previousDestination = this.destinationTarget.value
    this.updateVisibility()
  }

  changeDestination() {
    const fields = [...this.addressTarget.querySelectorAll("input")]
    if (this.destinationTarget.value === "mat_office") {
      fields.filter(field => "officeValue" in field.dataset).forEach(field => { field.value = field.dataset.officeValue })
      this.statusTarget.textContent = "MAT shipping address filled in."
    } else if (this.destinationTarget.value === "constituent" && this.previousDestination !== "constituent") {
      fields.forEach(field => { field.value = field.dataset.constituentValue || "" })
      this.statusTarget.textContent = "Review the constituent shipping address."
    }
    this.previousDestination = this.destinationTarget.value
    this.updateVisibility()
  }

  updateVisibility() {
    if (this.hasConfirmationTarget) {
      this.confirmationTarget.hidden = this.destinationTarget.value !== "constituent"
    }
  }
}
