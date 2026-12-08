import { Controller } from "@hotwired/stimulus"
import { setVisible } from "../../utils/visibility"

export default class extends Controller {
  static targets = ["category", "type", "modelConfirmed", "modelField", "modelRequiredMarker"]
  static values = { choices: Object }

  connect() {
    this.update()
    this.updateModelRequirements()
  }

  updateModelRequirements() {
    const required = this.modelConfirmedTarget.checked
    this.modelRequiredMarkerTargets.forEach(marker => { marker.hidden = !required })
    this.modelFieldTargets.forEach(field => field.setAttribute("aria-required", String(required)))
  }

  update() {
    const choices = this.choicesValue[this.categoryTarget.value]
    this.typeTargets.forEach(row => {
      const input = row.querySelector("input[type=checkbox]")
      const allowed = !choices || choices.includes(row.dataset.deviceType)
      row.hidden = !allowed && !input.checked
      setVisible(row, !row.hidden, { inlineStyleFallback: false })
      input.disabled = !allowed && !input.checked
    })
  }
}
