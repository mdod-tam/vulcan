import { Controller } from "@hotwired/stimulus"
import { setVisible } from "../../utils/visibility"

class MobileMenuController extends Controller {
  static targets = ["menu", "button"]

  toggle() {
    this.setOpen(this.menuTarget.classList.contains("hidden"))
  }

  close(event) {
    if (this.buttonTarget.getAttribute("aria-expanded") !== "true") return
    if (event.target !== this.buttonTarget && !this.menuTarget.contains(event.target)) return

    this.setOpen(false)
    this.buttonTarget.focus()
  }

  setOpen(open) {
    setVisible(this.menuTarget, open)
    this.buttonTarget.setAttribute("aria-expanded", open)
  }
}

export default MobileMenuController
