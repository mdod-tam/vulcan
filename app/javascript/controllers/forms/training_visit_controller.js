import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["duration", "travel", "trip", "details", "route", "mileage", "travelTime", "amountsHelp"]

  connect() {
    this.tripChoice = this.tripTarget.value
    this.clearInactiveErrors()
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
    this.clearInactiveErrors()
  }

  clearInactiveErrors() {
    const summary = this.element.querySelector('[data-controller~="error-summary"]')
    for (const field of this.travelTarget.querySelectorAll(':disabled[aria-invalid="true"]')) {
      field.removeAttribute("aria-invalid")
      const hints = []
      for (const id of field.getAttribute("aria-describedby")?.split(/\s+/) || []) {
        if (id.endsWith("-error")) document.getElementById(id)?.remove()
        else hints.push(id)
      }
      if (hints.length) field.setAttribute("aria-describedby", hints.join(" "))
      else field.removeAttribute("aria-describedby")
      summary?.querySelectorAll(`a[href="#${field.id}"]`).forEach(link => link.closest("li").remove())
    }
    if (summary && !summary.querySelector("li")) summary.remove()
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
