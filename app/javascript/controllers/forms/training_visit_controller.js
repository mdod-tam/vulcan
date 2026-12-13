import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["duration", "travel", "trip", "details", "route", "mileage", "travelTime", "amountsHelp"]

  connect() {
    this.tripChoice = this.tripTarget.value
  }

  updateVisit({ detail: { travel, duration } }) {
    if (this.durationTarget.textContent !== duration) this.durationTarget.textContent = duration

    const select = this.tripTarget
    for (const option of [...select.options]) {
      if (option.value && option.value !== "new") option.remove()
    }

    const { mileage, travel_time: travelTime, trips, pendingDate } = travel
    for (const { id, label } of trips) {
      select.add(new Option(label, id))
    }

    select.value = [...select.options].some(option => option.value === this.tripChoice) ? this.tripChoice : ""
    if (!pendingDate) this.tripChoice = mileage || travelTime ? select.value : ""

    this.setGroup(this.travelTarget, mileage || travelTime)
    this.setAmount(this.mileageTarget, mileage)
    this.setAmount(this.travelTimeTarget, travelTime)
    this.amountsHelpTarget.hidden = !(mileage && travelTime)
    if (mileage && travelTime) {
      this.detailsTarget.setAttribute("aria-describedby", this.amountsHelpTarget.id)
    } else {
      this.detailsTarget.removeAttribute("aria-describedby")
    }
    this.toggleTrip()
  }

  changeTrip() {
    this.tripChoice = this.tripTarget.value
    this.toggleTrip()
  }

  toggleTrip() {
    const showNewTrip = !this.travelTarget.disabled && this.tripTarget.value === "new"
    this.setGroup(this.detailsTarget, showNewTrip)
    for (const input of this.routeTargets) {
      input.required = showNewTrip
      if (showNewTrip) {
        input.setAttribute("aria-required", "true")
      } else {
        input.removeAttribute("aria-required")
      }
    }
  }

  setAmount(container, visible) {
    container.hidden = !visible
    container.querySelector("input").disabled = !visible
  }

  setGroup(group, visible) {
    group.hidden = !visible
    group.disabled = !visible
  }
}
