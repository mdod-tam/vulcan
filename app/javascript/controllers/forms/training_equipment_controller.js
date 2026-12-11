import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["time", "status", "retry", "group", "option", "submit"]
  static values = {
    url: String,
    enterTime: String,
    checking: String,
    updated: String,
    unavailable: String
  }

  connect() {
    this.visitTime = this.timeTarget.value
    if (this.hasStatusTarget && this.submitTarget.disabled) this.refresh()
  }

  disconnect() {
    this.request?.abort()
  }

  change() {
    if (this.hasStatusTarget && this.timeTarget.value !== this.visitTime) this.refresh()
  }

  retry() {
    this.timeTarget.focus()
    this.refresh()
  }

  async refresh() {
    this.request?.abort()
    const visitTime = this.timeTarget.value
    this.visitTime = visitTime
    this.retryTarget.hidden = true

    if (!visitTime) {
      this.applyChoices({ delivered: [], used: [] })
      this.dispatch("travel", { detail: { mileage: false, travel_time: false, trips: [] } })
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
      const response = await fetch(url, { headers: { Accept: "application/json" }, signal: request.signal })
      if (!response.ok) throw new Error("Equipment choices unavailable")

      const choices = await response.json()
      if (request.signal.aborted) return

      this.applyChoices(choices)
      if (choices.travel) this.dispatch("travel", { detail: choices.travel })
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
