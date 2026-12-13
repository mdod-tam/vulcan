import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["time", "start", "status", "retry", "group", "option", "submit"]
  static values = {
    url: String,
    enterTime: String,
    checking: String,
    updated: String,
    unavailable: String,
    incomplete: String
  }

  connect() {
    this.visitTime = this.timeTarget.value
    this.visitStart = this.startTargetValue
    if (this.hasStatusTarget && this.submitTarget.disabled) this.refresh()
  }

  disconnect() {
    this.request?.abort()
  }

  change() {
    if (!this.hasStatusTarget) return

    if (this.timeTarget.value !== this.visitTime || this.startTargetValue !== this.visitStart) this.refresh()
  }

  retry() {
    this.timeTarget.focus()
    this.refresh()
  }

  get startTargetValue() {
    return this.hasStartTarget ? this.startTarget.value : ""
  }

  async refresh() {
    this.request?.abort()
    const visitTime = this.timeTarget.value
    this.visitTime = visitTime
    this.visitStart = this.startTargetValue
    this.retryTarget.hidden = true

    if (!visitTime) {
      this.applyChoices({ delivered: [], used: [] })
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
      url.searchParams.set("completed_at", visitTime)
      if (this.hasStartTarget) url.searchParams.set("actual_started_at", this.visitStart)
      const response = await fetch(url, { headers: { Accept: "application/json" }, signal: request.signal })
      if (!response.ok) throw new Error("Equipment choices unavailable")

      const choices = await response.json()
      if (request.signal.aborted) return

      this.applyChoices(choices)
      if (choices.travel) this.dispatch("visit", { detail: choices })
      this.setBlocked(false)
      this.announce(this.updatedValue, true)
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

  applyChoices({ delivered, used }) {
    const choices = { delivered: new Set(delivered.map(String)), used: new Set(used.map(String)) }
    for (const option of this.optionTargets) {
      const checkbox = option.querySelector("input")
      checkbox.disabled = !choices[option.dataset.purpose].has(checkbox.value)
      const afterVisit = Boolean(this.visitTime && checkbox.disabled)
      if (afterVisit) checkbox.checked = false

      option.querySelector("[data-after-visit]").hidden = !afterVisit
    }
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
