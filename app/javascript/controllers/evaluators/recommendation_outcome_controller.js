import { Controller } from "@hotwired/stimulus"
import { setVisible } from "../../utils/visibility"

export default class extends Controller {
  static targets = [
    "catalog", "outcome", "catalogGroup", "notes", "triedRequired", "notesRequired", "source", "location",
    "locationRequired", "group", "search", "showAll", "productRow", "shipping"
  ]

  connect() {
    this.update()
  }

  filter() {
    const groups = this.groupTargets.filter(input => input.checked).map(input => input.value)
    const search = this.hasSearchTarget ? this.searchTarget.value.toLocaleLowerCase().trim() : ""
    const showAll = this.hasShowAllTarget && this.showAllTarget.checked
    this.productRowTargets.forEach(row => {
      const selected = row.querySelector("input[type=checkbox]").checked
      const eligible = showAll || row.dataset.productGroups.split(" ").some(group => groups.includes(group))
      row.hidden = !selected && (!eligible || !row.dataset.productSearch.includes(search))
      setVisible(row, !row.hidden, { inlineStyleFallback: false })
    })
  }

  update() {
    this.filter()
    const outcome = this.outcomeTargets.find(input => input.checked)?.value
    const catalog = outcome === "catalog_products"
    this.catalogGroupTarget.hidden = !catalog
    this.catalogGroupTarget.disabled = !catalog
    const outsideSpecialist = this.hasSourceTarget && this.sourceTarget.value !== "direct_assessment"
    const needsDetails = !!outcome && !catalog
    this.notesTarget.required = needsDetails
    this.notesTarget.setAttribute("aria-required", String(needsDetails))
    setVisible(this.triedRequiredTarget, catalog && !outsideSpecialist)
    setVisible(this.notesRequiredTarget, needsDetails)
    if (this.hasShippingTarget) {
      const showShipping = catalog && this.catalogTargets.some(input => input.checked)
      this.shippingTarget.hidden = !showShipping
      this.shippingTarget.disabled = !showShipping
    }

    if (this.hasLocationTarget) {
      this.locationTarget.required = !outsideSpecialist
      this.locationTarget.setAttribute("aria-required", String(!outsideSpecialist))
      setVisible(this.locationRequiredTarget, !outsideSpecialist)
    }
  }
}
