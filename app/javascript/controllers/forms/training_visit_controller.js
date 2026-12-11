import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["start", "end", "duration", "travel", "trip", "details", "mileage", "travelTime"]

  connect() {
    this.updateDuration()
  }

  updateDuration() {
    const from = Date.parse(this.startTarget.value + "Z")
    const to = Date.parse(this.endTarget.value + "Z")
    const minutes = Math.round((to - from) / 60_000)
    this.durationTarget.textContent = minutes > 0 ? (minutes / 60).toLocaleString(undefined, { maximumFractionDigits: 2 }) : ""
  }

  updateTravel({ detail: options }) {
    const select = this.tripTarget
    const currentChoice = select.value
    for (const option of [...select.options]) {
      if (option.value && option.value !== "new") option.remove()
    }

    for (const { id, label } of options.trips) {
      select.add(new Option(label, id))
    }

    select.value = [...select.options].some(option => option.value === currentChoice) ? currentChoice : ""
    this.setGroup(this.travelTarget, options.mileage || options.travel_time)
    this.setGroup(this.mileageTarget, options.mileage)
    this.setGroup(this.travelTimeTarget, options.travel_time)
    this.toggleTrip()
  }

  toggleTrip() {
    this.setGroup(this.detailsTarget, !this.travelTarget.disabled && this.tripTarget.value === "new")
  }

  setGroup(group, visible) {
    group.hidden = !visible
    group.disabled = !visible
  }
}
