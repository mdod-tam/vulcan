import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["status", "destination", "constituent", "office", "confirmation"]
  static values = { lockedDestination: String }

  connect() {
    this.updateVisibility()
  }

  changeDestination() {
    this.clearConfirmation()
    this.updateVisibility()
    this.statusTarget.textContent = this.officeTarget.hidden ? "Constituent address fields shown." : "MAT office address shown."
  }

  clearConfirmation() {
    if (this.hasConfirmationTarget) this.confirmationTarget.checked = false
  }

  updateVisibility() {
    const destination = this.lockedDestinationValue || this.destinationTargets.find(field => field.checked)?.value
    this.constituentTarget.hidden = destination !== "constituent"
    this.constituentTarget.disabled = this.constituentTarget.hidden
    this.officeTarget.hidden = destination !== "mat_office"
    this.officeTarget.disabled = this.officeTarget.hidden
  }
}
