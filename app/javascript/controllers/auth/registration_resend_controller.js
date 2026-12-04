import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["button", "clock", "waiting", "status"]
  static values = { seconds: Number, readyMessage: String }

  connect() {
    if (this.secondsValue <= 0) return

    this.readyAt = Date.now() + this.secondsValue * 1000
    this.tick()
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  tick() {
    const remainingMs = this.readyAt - Date.now()
    if (remainingMs <= 0) {
      this.buttonTarget.disabled = false
      this.buttonTarget.removeAttribute("aria-describedby")
      this.waitingTarget.hidden = true
      this.statusTarget.textContent = this.readyMessageValue
      return
    }

    const seconds = Math.ceil(remainingMs / 1000)
    const minutes = Math.floor(seconds / 60)
    this.clockTarget.textContent = `${minutes}:${String(seconds % 60).padStart(2, "0")}`
    this.timer = setTimeout(() => this.tick(), remainingMs - (seconds - 1) * 1000)
  }
}
