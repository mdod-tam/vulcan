import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["source", "linkFields", "pdfFields"]

  connect() {
    this.update()
  }

  chooseSource() {
    this.sourceChosen = true
    this.update()
  }

  restorePdf() {
    if (this.sourceChosen) return

    this.sourceTarget.value = "pdf"
    this.update()
  }

  update() {
    const pdfSelected = this.sourceTarget.value === "pdf"
    const inactiveFields = pdfSelected ? this.linkFieldsTarget : this.pdfFieldsTarget
    if (inactiveFields.contains(document.activeElement)) this.sourceTarget.focus()

    // Keep the URL draft available across PDF validation retries.
    this.linkFieldsTarget.hidden = pdfSelected
    this.pdfFieldsTarget.hidden = !pdfSelected
    this.pdfFieldsTarget.disabled = !pdfSelected
  }
}
