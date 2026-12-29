import { Application } from "@hotwired/stimulus"
import TrainingEquipmentController from "controllers/forms/training_equipment_controller"

const flush = () => new Promise(resolve => setTimeout(resolve, 0))

describe("training equipment choices", () => {
  let application
  let originalFetch
  let time
  let submit
  let checkbox
  let status
  let retry

  beforeEach(async () => {
    originalFetch = global.fetch
    document.body.innerHTML = `
      <form data-controller="training-equipment" data-training-equipment-url-value="/training/1/equipment_choices"
            data-training-equipment-checking-value="Checking devices." data-training-equipment-updated-value="Equipment choices updated."
            data-training-equipment-removed-value="Cleared." data-training-equipment-unavailable-value="Could not check devices.">
        <input type="radio" name="provider_choice" checked value="self">
        <div data-training-equipment-target="time" data-action="change->training-equipment#change">
          <input name="completed_at" type="date" required>
          <input name="appointment_time" value="1:00"><input name="appointment_period" value="PM">
        </div>
        <p role="status" data-training-equipment-target="status"></p>
        <button hidden type="button" data-training-equipment-target="retry" data-action="training-equipment#retry">Check again</button>
        <fieldset data-training-equipment-target="group">
          <div data-training-equipment-target="option" data-purpose="used">
            <legend>Used</legend><span id="label">Phone</span><input type="checkbox" aria-labelledby="label" value="1" disabled>
            <span data-after-visit hidden>Arrived after this visit</span>
          </div>
        </fieldset>
        <button type="submit" data-training-equipment-target="submit">Save report</button>
      </form>`
    application = Application.start()
    application.register("training-equipment", TrainingEquipmentController)
    await flush()
    time = document.querySelector("input[type=date]")
    submit = document.querySelector("button[type=submit]")
    checkbox = document.querySelector("input[type=checkbox]")
    status = document.querySelector("[role=status]")
    retry = document.querySelector("[data-training-equipment-target=retry]")
  })

  afterEach(() => {
    application.stop()
    global.fetch = originalFetch
    document.body.innerHTML = ""
  })

  function enterTime(value) {
    time.value = value
    time.dispatchEvent(new Event("change", { bubbles: true }))
  }

  test("uses the latest visit time and keeps focus on the date field", async () => {
    const responses = []
    global.fetch = jest.fn(() => new Promise(resolve => responses.push(resolve)))
    time.focus()
    enterTime("2026-12-07")
    enterTime("2026-12-08")
    expect(submit).toBeDisabled()
    expect(global.fetch.mock.calls[0][1].signal.aborted).toBe(true)

    responses[1]({ ok: true, json: async () => ({ delivered: [], used: [1] }) })
    await flush()
    expect(checkbox).not.toBeDisabled()
    expect(submit).not.toBeDisabled()
    expect(document.activeElement).toBe(time)

    responses[0]({ ok: true, json: async () => ({ delivered: [], used: [] }) })
    await flush()
    expect(checkbox).not.toBeDisabled()
    expect(status).toHaveTextContent("Equipment choices updated.")
  })

  test("identifies a removed selection when visit time changes", async () => {
    global.fetch = jest.fn().mockResolvedValue({ ok: true, json: async () => ({ delivered: [], used: [] }) })
    checkbox.checked = true
    enterTime("2026-12-07")
    await flush()
    expect(checkbox).not.toBeChecked()
    expect(status).toHaveTextContent("Cleared. Used – Phone")
  })

  test("explains a failed check and lets the trainer retry the same time", async () => {
    global.fetch = jest.fn()
      .mockRejectedValueOnce(new Error("Network failure"))
      .mockResolvedValueOnce({ ok: true, json: async () => ({ delivered: [], used: [] }) })

    enterTime("2026-12-07")
    await flush()
    expect(status).toHaveTextContent("Could not check devices.")
    expect(retry).toBeVisible()
    expect(submit).toBeDisabled()

    retry.click()
    await flush()
    expect(retry).not.toBeVisible()
    expect(checkbox).toBeDisabled()
    expect(submit).not.toBeDisabled()
    expect(document.activeElement).toBe(time)
    expect(document.querySelector("[data-after-visit]")).toBeVisible()
  })
})
