import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["status", "destination", "constituent", "office", "confirmation", "requiredField"]
  static values = {
    lockedDestination: String,
    constituentShown: { type: String, default: "Constituent address fields shown." },
    officeShown: { type: String, default: "MAT office address shown." },
    confirmationCleared: { type: String, default: "Address confirmation cleared. Review the address before confirming it again." }
  }

  connect() {
    this.updateVisibility()
  }

  changeDestination() {
    this.clearConfirmation()
    this.updateVisibility()
    this.statusTarget.textContent = this.officeTarget.hidden ? this.constituentShownValue : this.officeShownValue
  }

  clearConfirmation() {
    if (!this.hasConfirmationTarget || !this.confirmationTarget.checked) return

    this.confirmationTarget.checked = false
    this.updateRequirements()
    this.statusTarget.textContent = this.confirmationClearedValue
  }

  updateRequirements() {
    const required = !this.constituentTarget.disabled && this.hasConfirmationTarget && this.confirmationTarget.checked
    this.requiredFieldTargets.forEach(field => { field.required = required })
  }

  updateVisibility() {
    const destination = this.lockedDestinationValue || this.destinationTargets.find(field => field.checked)?.value
    this.constituentTarget.hidden = destination !== "constituent"
    this.constituentTarget.disabled = this.constituentTarget.hidden
    this.officeTarget.hidden = destination !== "mat_office"
    if ("disabled" in this.officeTarget) this.officeTarget.disabled = this.officeTarget.hidden
    this.updateRequirements()
  }
}
