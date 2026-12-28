import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["time", "start", "status", "retry", "group", "option", "submit"]
  static values = {
    url: String,
    enterTime: String,
    checking: String,
    updated: String,
    removed: String,
    unavailable: String,
    incomplete: String
  }

  connect() {
    if (this.hasStatusTarget && this.submitTarget.disabled) this.refresh()
  }

  disconnect() {
    this.request?.abort()
  }

  change() {
    if (this.hasStatusTarget) this.refresh()
  }

  retry() {
    this.timeTarget.querySelector("input").focus()
    this.refresh()
  }

  async refresh() {
    this.request?.abort()
    this.retryTarget.hidden = true
    const fields = [...this.timeTarget.querySelectorAll("input")]
    if (fields.some(input => !input.validity.valid)) {
      this.applyChoices({ delivered: [], used: [] }, false)
      if (this.hasStartTarget) {
        this.dispatch("visit", { detail: {
          duration: this.incompleteValue,
          travel: { mileage: false, travel_time: false, trips: [], pendingDate: true }
        } })
      }
      this.setBlocked(false)
      this.announce(this.enterTimeValue)
      return
    }

    const request = new AbortController()
    this.request = request
    this.setBlocked(true)
    this.announce(this.checkingValue)

    try {
      const url = new URL(this.urlValue, window.location.origin)
      const inputs = new FormData(this.element)
      for (const key of ["completed_at", "appointment_time", "appointment_period", "actual_started_at", "start_time", "start_period", "provider_choice", "provider_id"]) {
        if (inputs.has(key)) url.searchParams.set(key, inputs.get(key))
      }
      const response = await fetch(url, { headers: { Accept: "application/json" }, signal: request.signal })
      if (!response.ok) throw new Error("Equipment choices unavailable")

      const choices = await response.json()
      if (request.signal.aborted) return

      if (choices.invalid_time) {
        this.setBlocked(false)
        this.announce(choices.invalid_time)
        return
      }
      const removed = this.applyChoices(choices)
      if (choices.travel) this.dispatch("visit", { detail: choices })
      this.setBlocked(false)
      if (removed.length) {
        this.announce(this.removedValue + " " + removed.join(", "))
      } else {
        this.announce(this.updatedValue, true)
      }
    } catch {
      if (request.signal.aborted) return

      this.retryTarget.hidden = false
      this.announce(this.unavailableValue)
    }
  }

  preventWhileChecking(event) {
    if (!this.hasStatusTarget || !this.submitTarget.disabled) return

    event.preventDefault()
    event.stopImmediatePropagation()
  }

  applyChoices({ delivered, used }, complete = true) {
    const removed = []
    const choices = { delivered: new Set(delivered.map(String)), used: new Set(used.map(String)) }
    for (const option of this.optionTargets) {
      const checkbox = option.querySelector("input")
      checkbox.disabled = !choices[option.dataset.purpose].has(checkbox.value)
      const afterVisit = complete && checkbox.disabled
      if (afterVisit && checkbox.checked) {
        checkbox.checked = false
        const group = option.closest("fieldset").querySelector("legend").textContent
        const name = document.getElementById(checkbox.getAttribute("aria-labelledby")).textContent
        removed.push(group + " – " + name)
      }

      option.querySelector("[data-after-visit]").hidden = !afterVisit
    }
    return removed
  }

  setBlocked(blocked) {
    for (const group of this.groupTargets) group.disabled = blocked
    this.submitTarget.disabled = blocked
  }

  announce(message, screenReaderOnly = false) {
    this.statusTarget.classList.toggle("sr-only", screenReaderOnly)
    this.statusTarget.textContent = message
  }
}
