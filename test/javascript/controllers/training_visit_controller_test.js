import { Application } from "@hotwired/stimulus"
import TrainingVisitController from "controllers/forms/training_visit_controller"

describe("training visit errors after a rejected report", () => {
  let application
  let form

  beforeEach(async () => {
    document.body.innerHTML = `
      <form data-controller="training-visit" data-action="training-equipment:visit->training-visit#updateVisit">
        <div data-controller="error-summary"><ul>
          <li><a href="#miles">Enter miles</a></li>
          <li><a href="#hours">Enter hours</a></li>
          <li><a href="#summary">Enter a summary</a></li>
        </ul></div>
        <output data-training-visit-target="duration"></output>
        <fieldset data-training-visit-target="travel">
          <select data-training-visit-target="trip" data-action="change->training-visit#changeTrip">
            <option value="">No travel</option><option value="new" selected>New trip</option>
          </select>
          <fieldset data-training-visit-target="details">
            <p data-training-visit-target="amountsHelp"></p>
            <div data-training-visit-target="mileage">
              <input id="miles" aria-invalid="true" aria-describedby="hint miles-error">
              <p id="hint">Miles</p><p id="miles-error">Enter miles</p>
            </div>
            <div data-training-visit-target="travelTime">
              <input id="hours" aria-invalid="true" aria-describedby="hours-error">
              <p id="hours-error">Enter hours</p>
            </div>
          </fieldset>
        </fieldset>
        <textarea id="summary" aria-invalid="true" aria-describedby="summary-error"></textarea>
        <p id="summary-error">Enter a summary</p>
      </form>`
    form = document.querySelector("form")
    application = Application.start()
    application.register("training-visit", TrainingVisitController)
    await new Promise(resolve => setTimeout(resolve, 0))
  })

  afterEach(() => {
    application.stop()
    document.body.innerHTML = ""
  })

  it("drops only errors for costs that no longer apply and keeps unrelated hints and errors", () => {
    form.dispatchEvent(new CustomEvent("training-equipment:visit", {
      detail: { travel: { mileage: false, travel_time: true, trips: [] }, duration: "1 hour" }
    }))
    expect(form.querySelector("#miles")).not.toHaveAttribute("aria-invalid")
    expect(form.querySelector("#miles")).toHaveAttribute("aria-describedby", "hint")
    expect(form.querySelector('#miles-error, a[href="#miles"]')).toBeNull()
    expect(form.querySelector("#hours")).toHaveAttribute("aria-invalid", "true")
    expect(form.querySelector('a[href="#hours"]')).toBeVisible()

    const trip = form.querySelector("select")
    trip.value = ""
    trip.dispatchEvent(new Event("change", { bubbles: true }))
    expect(form.querySelector('#hours-error, a[href="#hours"]')).toBeNull()
    expect(form.querySelector("#hours")).not.toHaveAttribute("aria-describedby")
    expect(form.querySelector("li")).toHaveTextContent("Enter a summary")
    expect(form.querySelector("#summary")).toHaveAttribute("aria-invalid", "true")
    expect(form.querySelector("#summary-error")).toBeVisible()
  })
})
