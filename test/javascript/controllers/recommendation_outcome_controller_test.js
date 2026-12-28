import { Application } from "@hotwired/stimulus"
import RecommendationOutcomeController from "controllers/evaluators/recommendation_outcome_controller"
import ReportProviderController from "controllers/forms/report_provider_controller"
import EquipmentAddressController from "controllers/forms/equipment_address_controller"

describe("RecommendationOutcomeController", () => {
  let application
  let form

  async function restore({ catalog = false, tried = false, provider = "self" } = {}) {
    document.body.innerHTML = `
      <form data-controller="recommendation-outcome" data-action="change->recommendation-outcome#update">
        <div data-controller="report-provider" data-action="change->report-provider#update">
          <input type="radio" name="evaluation[provider_choice]" value="self" ${provider === "self" ? "checked" : ""}>
          <input type="radio" name="evaluation[provider_choice]" value="other" ${provider === "other" ? "checked" : ""}>
          <div data-report-provider-target="picker">
            <select data-report-provider-target="select" name="evaluation[provider_id]"><option value="7">Jordan</option></select>
          </div>
        </div>
        <input name="evaluation[location]" value="Restored location" data-recommendation-outcome-target="location">
        <span data-recommendation-outcome-target="locationRequired">Required location</span>
        <span data-recommendation-outcome-target="triedRequired">Required trial</span>
        <input id="tried" type="checkbox" name="evaluation[products_tried_inputs][12][selected]" value="1" ${tried ? "checked" : ""} data-trial-choice>
        <input id="catalogChoice" type="radio" name="evaluation[recommendation_outcome]" value="catalog_products" checked data-recommendation-outcome-target="outcome">
        <input id="outside" type="radio" name="evaluation[recommendation_outcome]" value="outside_catalog" data-recommendation-outcome-target="outcome">
        <input id="none" type="radio" name="evaluation[recommendation_outcome]" value="no_suitable_product" data-recommendation-outcome-target="outcome">
        <fieldset data-recommendation-outcome-target="catalogGroup">
          <input id="catalog" type="checkbox" name="evaluation[recommended_product_ids][]" value="31" ${catalog ? "checked" : ""} data-recommendation-outcome-target="catalog">
        </fieldset>
        <span data-recommendation-outcome-target="notesRequired">Required details</span>
        <textarea name="evaluation[recommendation_notes]" data-recommendation-outcome-target="notes">Restored non-catalog details</textarea>
      </form>
    `
    application = Application.start()
    application.register("recommendation-outcome", RecommendationOutcomeController)
    application.register("report-provider", ReportProviderController)
    application.register("equipment-address", EquipmentAddressController)
    form = document.querySelector("form")
    await new Promise(resolve => setTimeout(resolve, 0))
  }

  function change(element, value) {
    if (element.type === "checkbox") element.checked = value
    else element.value = value
    element.dispatchEvent(new Event("change", { bubbles: true }))
  }

  afterEach(() => {
    application?.stop()
    document.body.innerHTML = ""
  })

  test("changing the outcome keeps draft products but submits only the active choice", async () => {
    await restore({ catalog: true })
    const notes = form.querySelector("textarea")
    const group = form.querySelector("fieldset")
    expect(notes.required).toBe(false)
    for (const choice of ["#outside", "#none"]) {
      form.querySelector(choice).click()
      expect(group.hidden).toBe(true)
      expect(group.disabled).toBe(true)
      expect(notes.required).toBe(true)
      expect(new FormData(form).has("evaluation[recommended_product_ids][]")).toBe(false)
    }
    form.querySelector("#catalogChoice").click()
    expect(notes.required).toBe(false)
    expect(group.hidden).toBe(false)
    expect(new FormData(form).get("evaluation[recommended_product_ids][]")).toBe("31")
  })

  test("restored trials and recommendation selections survive provider changes", async () => {
    await restore({ catalog: true, tried: true, provider: "other" })
    const provider = form.querySelector("select")
    const location = form.querySelector("[name='evaluation[location]']")
    expect(location.required).toBe(false)
    expect(provider.required).toBe(true)
    form.querySelector('[value="self"]').click()
    expect(provider.disabled).toBe(true)
    expect(new FormData(form).has("evaluation[provider_id]")).toBe(false)
    expect(location.required).toBe(true)
    expect(location.getAttribute("aria-required")).toBe("true")
    expect(form.querySelector('[data-recommendation-outcome-target="triedRequired"]')).not.toHaveClass("hidden")
    form.querySelector('[value="other"]').click()
    expect(new FormData(form).get("evaluation[provider_id]")).toBe("7")
    change(location, "")
    expect(location.required).toBe(false)
    expect(form.querySelector("#tried").checked).toBe(true)
    expect(new FormData(form).get("evaluation[products_tried_inputs][12][selected]")).toBe("1")
  })
  test("catalog discovery follows explicit groups without dropping checked rows", async () => {
    await restore()
    form.insertAdjacentHTML("beforeend", `
      <style>.flex { display: flex; } .hidden { display: none; }</style>
      <input type="checkbox" value="deaf" checked data-recommendation-outcome-target="group">
      <input type="checkbox" value="deafblind" data-recommendation-outcome-target="group">
      <input type="search" data-recommendation-outcome-target="search" data-action="input->recommendation-outcome#filter">
      <input type="checkbox" data-recommendation-outcome-target="showAll">
      <div id="deaf-model" class="flex" data-recommendation-outcome-target="productRow" data-product-groups="deaf" data-product-search="apple phone"><input type="checkbox"></div>
      <div id="braille-model" class="flex" data-recommendation-outcome-target="productRow" data-product-groups="deafblind" data-product-search="braille display"><input type="checkbox"></div>
    `)
    await new Promise(resolve => setTimeout(resolve, 0))
    const controller = application.getControllerForElementAndIdentifier(form, "recommendation-outcome")
    controller.filter()
    expect(form.querySelector("#deaf-model").hidden).toBe(false)
    expect(form.querySelector("#braille-model").hidden).toBe(true)
    expect(form.querySelector("#braille-model")).not.toBeVisible()
    change(form.querySelector('[data-recommendation-outcome-target="showAll"]'), true)
    expect(form.querySelector("#braille-model").hidden).toBe(false)
    expect(form.querySelector("#braille-model")).toBeVisible()
    change(form.querySelector("#braille-model input"), true)
    change(form.querySelector('[data-recommendation-outcome-target="showAll"]'), false)
    expect(form.querySelector("#braille-model").hidden).toBe(false)
    change(form.querySelector("#braille-model input"), false)
    expect(form.querySelector("#braille-model").hidden).toBe(true)
    change(form.querySelector('[data-recommendation-outcome-target="group"][value="deafblind"]'), true)
    expect(form.querySelector("#braille-model").hidden).toBe(false)
  })

  async function addShippingDraft({ confirmed = false } = {}) {
    form.insertAdjacentHTML("beforeend", `
      <fieldset id="shipping" hidden disabled data-recommendation-outcome-target="shipping" data-controller="equipment-address"
                data-equipment-address-confirmation-cleared-value="Review the revised address.">
        <p role="status" data-equipment-address-target="status"></p>
        <input type="radio" id="constituent" name="evaluation[shipping_destination]" value="constituent" required
               data-equipment-address-target="destination" data-action="change->equipment-address#changeDestination" ${confirmed ? "checked" : ""}>
        <input type="radio" id="mat-office" name="evaluation[shipping_destination]" value="mat_office" required
               data-equipment-address-target="destination" data-action="change->equipment-address#changeDestination">
        <fieldset hidden disabled data-equipment-address-target="constituent">
          <div data-action="input->equipment-address#clearConfirmation">
            <input id="address" name="evaluation[shipping_address_1]" value="Verified address" data-equipment-address-target="requiredField">
            <input id="address-2" name="evaluation[shipping_address_2]">
          </div>
          <input id="confirmed" type="checkbox" value="1" name="evaluation[shipping_confirmed]" ${confirmed ? "checked" : ""}
                 data-equipment-address-target="confirmation" data-action="change->equipment-address#updateRequirements">
        </fieldset>
        <p id="office" hidden data-equipment-address-target="office">MAT address</p>
      </fieldset>
    `)
    await new Promise(resolve => setTimeout(resolve, 0))
  }

  test("only the selected catalog shipping route submits and returning from MAT requires fresh confirmation", async () => {
    await restore()
    await addShippingDraft()
    const catalog = form.querySelector("#catalog")
    change(catalog, true)
    expect(form.querySelector("#shipping")).toBeVisible()
    form.querySelector("#constituent").click()
    expect(form.querySelector("#address").required).toBe(false)
    change(form.querySelector("#confirmed"), true)
    expect(form.querySelector("#address").required).toBe(true)
    expect(form.querySelector("#address-2").required).toBe(false)
    expect(new FormData(form).get("evaluation[shipping_address_1]")).toBe("Verified address")

    form.querySelector("#mat-office").click()
    expect(form.querySelector("#office")).toBeVisible()
    expect(new FormData(form).has("evaluation[shipping_address_1]")).toBe(false)
    expect(new FormData(form).has("evaluation[shipping_confirmed]")).toBe(false)

    change(catalog, false)
    expect(form.querySelector("#shipping")).not.toBeVisible()
    expect(new FormData(form).has("evaluation[shipping_destination]")).toBe(false)
    change(catalog, true)
    expect(new FormData(form).get("evaluation[shipping_destination]")).toBe("mat_office")
    form.querySelector("#constituent").click()
    expect(new FormData(form).get("evaluation[shipping_address_1]")).toBe("Verified address")
    expect(new FormData(form).has("evaluation[shipping_confirmed]")).toBe(false)
    expect(form.querySelector("#address").required).toBe(false)
  })

  test("an address restored with confirmation keeps it until an address input changes", async () => {
    await restore()
    await addShippingDraft({ confirmed: true })
    const catalog = form.querySelector("#catalog")
    const address = form.querySelector("#address")
    change(catalog, true)
    expect(address.required).toBe(true)
    expect(new FormData(form).get("evaluation[shipping_confirmed]")).toBe("1")
    change(catalog, false)
    expect(address.willValidate).toBe(false)
    change(catalog, true)
    expect(new FormData(form).get("evaluation[shipping_confirmed]")).toBe("1")
    address.value = "Corrected address"
    address.dispatchEvent(new Event("input", { bubbles: true }))

    expect(address.required).toBe(false)
    expect(form.querySelector("[role=status]").textContent).toBe("Review the revised address.")
    expect(new FormData(form).get("evaluation[shipping_address_1]")).toBe("Corrected address")
    expect(new FormData(form).has("evaluation[shipping_confirmed]")).toBe(false)
    expect(form.checkValidity()).toBe(true)
  })

})
