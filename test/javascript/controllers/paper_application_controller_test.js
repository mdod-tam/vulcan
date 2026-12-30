import { Application } from "@hotwired/stimulus"
import PaperApplicationController from "controllers/forms/paper_application_controller"

describe("PaperApplicationController", () => {
  let application
  let controller
  let element
  let incomeProofInput
  let residencyProofInput
  let incomeProofSignedId
  let residencyProofSignedId
  
  beforeEach(() => {
    document.body.innerHTML = `
      <form data-controller="paper-application">
        <!-- Income proof radio buttons -->
        <input type="radio" id="accept_income_proof" name="income_proof_action" value="accept">
        <input type="radio" id="reject_income_proof" name="income_proof_action" value="reject">
        
        <!-- Residency proof radio buttons -->
        <input type="radio" id="accept_residency_proof" name="residency_proof_action" value="accept">
        <input type="radio" id="reject_residency_proof" name="residency_proof_action" value="reject">
        
        <!-- File inputs -->
        <input type="file" name="income_proof">
        <input type="file" name="residency_proof">
        
        <!-- Hidden signed_id fields -->
        <input type="hidden" name="income_proof_signed_id" value="">
        <input type="hidden" name="residency_proof_signed_id" value="">

        <!-- Existing adult verification controls -->
        <input type="hidden" name="existing_constituent_id" value="">
        <input type="checkbox" name="contact_info_verified" data-adult-picker-target="verificationCheckbox">
        
        <!-- Status text elements -->
        <div id="income_proof_upload">
          <div data-upload-target="statusText">No file selected</div>
        </div>
        <div id="residency_proof_upload">
          <div data-upload-target="statusText">No file selected</div>
        </div>
        
        <!-- Rejection sections -->
        <div id="income_proof_rejection">
          <select name="income_proof_rejection_reason">
            <option value="">Select a reason</option>
            <option value="address_mismatch">Address Mismatch</option>
          </select>
        </div>
        <div id="residency_proof_rejection">
          <select name="residency_proof_rejection_reason">
            <option value="">Select a reason</option>
            <option value="address_mismatch">Address Mismatch</option>
          </select>
        </div>
        
        <!-- Submit button -->
        <button type="submit" data-paper-application-target="submitButton">Submit</button>
      </form>
    `

    application = Application.start()
    application.register("paper-application", PaperApplicationController)

    element = document.querySelector("[data-controller='paper-application']")
    incomeProofInput = document.querySelector("input[name='income_proof']")
    residencyProofInput = document.querySelector("input[name='residency_proof']")
    incomeProofSignedId = document.querySelector("input[name='income_proof_signed_id']")
    residencyProofSignedId = document.querySelector("input[name='residency_proof_signed_id']")
    
    controller = application.getControllerForElementAndIdentifier(element, "paper-application")
  })

  describe("rejection delivery lookup", () => {
    const originalFetch = global.fetch
    let dialog
    let lookup
    let methods
    let confirmed

    beforeEach(() => {
      dialog = document.createElement("dialog")
      dialog.innerHTML = `<form>
        <input type="radio" name="communication_preference" value="email" required>
        <input type="radio" name="communication_preference" value="letter" required>
        <input type="checkbox" id="rejection_recipient_confirmed">
        <div id="rejection-existing-preference"><span id="rejection-preference-value"></span></div>
      </form>`
      lookup = new PaperApplicationController()
      methods = dialog.querySelector("form").elements.namedItem("communication_preference")
      confirmed = dialog.querySelector("#rejection_recipient_confirmed")
      global.fetch = jest.fn()
    })

    afterEach(() => { global.fetch = originalFetch })

    const result = preference => ({
      ok: true, json: async () => ({ found: true, communication_preference: preference })
    })

    test("reopening the dialog clears the previous refusal, choice and confirmation", () => {
      const form = dialog.querySelector("form")
      form.insertAdjacentHTML("afterbegin", `
        <div data-modal-errors><p role="alert">Unable to queue a letter</p></div>
        <span id="rejection-applicant"></span>
        <input name="id"><input name="email"><input name="dependent_email">
        <input name="first_name"><input name="last_name"><input name="phone">
        <input name="household_size"><input name="annual_income">
      `)
      const paperForm = application.getControllerForElementAndIdentifier(element, "paper-application")
      methods.value = "letter"
      confirmed.checked = true
      paperForm._populateRejectionModalFields(dialog)
      expect(dialog.querySelector('[role="alert"]')).toBeNull()
      expect(methods.value).toBe("")
      expect(confirmed.checked).toBe(false)
    })

    test("an explicit choice and confirmation survive a late response", async () => {
      global.fetch.mockResolvedValue(result("letter"))
      const request = lookup._loadExistingRecipientPreference(dialog, "1", "")
      methods.value = "email"
      confirmed.checked = true
      await request
      expect(methods.value).toBe("email")
      expect(confirmed.checked).toBe(true)
    })

    test("an earlier recipient cannot set the channel, and a default clears premature confirmation", async () => {
      global.fetch.mockResolvedValueOnce(result("letter")).mockResolvedValueOnce(result("email"))
      confirmed.checked = true
      await Promise.all(["1", "2"].map(id => lookup._loadExistingRecipientPreference(dialog, id, "")))
      expect(methods.value).toBe("email")
      expect(confirmed.checked).toBe(false)
    })

    test("failed lookup leaves the required choice empty", async () => {
      global.fetch.mockRejectedValue(new Error("offline"))
      await lookup._loadExistingRecipientPreference(dialog, "1", "")
      expect(methods.value).toBe("")
      expect(dialog.querySelector("form").checkValidity()).toBe(false)
    })
  })

  test("PaperApplicationController connects successfully", () => {
    expect(controller).toBeDefined();
    expect(element).toBeDefined();
  });

  test("existing adult verification has a field link and inactive controls do not block submit", () => {
    const directController = new PaperApplicationController()
    const submitButton = document.querySelector("[data-paper-application-target='submitButton']")
    const existingAdultField = document.querySelector("input[name='existing_constituent_id']")
    const verificationCheckbox = document.querySelector("input[name='contact_info_verified']")

    Object.defineProperty(directController, "element", {
      value: element,
      writable: false,
      configurable: true
    })

    Object.defineProperty(directController, "hasSubmitButtonTarget", {
      value: true,
      writable: false,
      configurable: true
    })

    Object.defineProperty(directController, "submitButtonTarget", {
      value: submitButton,
      writable: false,
      configurable: true
    })

    Object.defineProperty(directController, "hasRejectionButtonTarget", {
      value: false,
      writable: false,
      configurable: true
    })
    const status = document.createElement("div")
    element.append(status)
    Object.defineProperty(directController, "hasStatusTarget", { value: true, configurable: true })
    Object.defineProperty(directController, "statusTarget", { value: status, configurable: true })
    const label = document.createElement("label")
    verificationCheckbox.before(label)
    label.append(verificationCheckbox, "I verified contact info against the paper application")

    existingAdultField.value = "42"
    existingAdultField.disabled = true
    verificationCheckbox.checked = false
    verificationCheckbox.disabled = true

    directController.syncAdultVerificationGate()

    expect(submitButton.disabled).toBe(false)

    existingAdultField.disabled = false
    verificationCheckbox.disabled = false
    directController.syncAdultVerificationGate()
    expect(submitButton.disabled).toBe(true)
    expect(status.querySelector('a').textContent).toBe("I verified contact info against the paper application")
    expect(document.getElementById(status.querySelector('a').hash.slice(1))).toBe(verificationCheckbox)
    verificationCheckbox.checked = true
    directController.syncAdultVerificationGate()
    expect(submitButton.disabled).toBe(false)
    expect(status.querySelector('a')).toBeNull()
  })

  test("certifying professional toggle manages provider and release requirements", () => {
    document.body.innerHTML = `
      <form data-controller="paper-application">
        <fieldset>
          <input
            type="checkbox"
            name="no_certifying_professional_information"
            data-action="change->paper-application#toggleCertifyingProfessional"
          >
          <p class="text-sm">Provider description</p>
          <div class="grid">
            <input type="text" name="application[certifying_professional_name]" required>
            <input type="tel" name="application[certifying_professional_phone]" required>
            <input type="email" name="application[certifying_professional_email]" required>
            <input type="text" name="application[certifying_professional_fax]">
          </div>
          <input type="hidden" name="application[disability_information_release_authorized]" value="0">
          <input type="checkbox" name="application[disability_information_release_authorized]" value="1" required>
        </fieldset>
      </form>
    `

    const form = document.querySelector("[data-controller='paper-application']")
    const directController = new PaperApplicationController()
    const checkbox = document.querySelector("input[name='no_certifying_professional_information']")
    const providerName = document.querySelector("input[name='application[certifying_professional_name]']")
    const providerPhone = document.querySelector("input[name='application[certifying_professional_phone]']")
    const providerEmail = document.querySelector("input[name='application[certifying_professional_email]']")
    const providerFax = document.querySelector("input[name='application[certifying_professional_fax]']")
    const hiddenDisabilityInformationRelease = document.querySelector("input[type='hidden'][name='application[disability_information_release_authorized]']")
    const disabilityInformationRelease = document.querySelector("input[type='checkbox'][name='application[disability_information_release_authorized]']")

    Object.defineProperty(directController, "element", {
      value: form,
      writable: false,
      configurable: true
    })

    checkbox.checked = true
    directController.toggleCertifyingProfessional({ target: checkbox })

    expect(providerName.hasAttribute("required")).toBe(false)
    expect(providerPhone.hasAttribute("required")).toBe(false)
    expect(providerEmail.hasAttribute("required")).toBe(false)
    expect(providerFax.hasAttribute("required")).toBe(false)
    expect(hiddenDisabilityInformationRelease.hasAttribute("required")).toBe(false)
    expect(disabilityInformationRelease.hasAttribute("required")).toBe(false)
    expect(checkbox.hasAttribute("required")).toBe(false)

    checkbox.checked = false
    providerName.value = "Dr. Test"
    directController.syncCertifyingProfessionalRequirement({ target: providerName })

    expect(providerName.hasAttribute("required")).toBe(true)
    expect(providerPhone.hasAttribute("required")).toBe(true)
    expect(providerEmail.hasAttribute("required")).toBe(true)
    expect(providerFax.hasAttribute("required")).toBe(false)
    expect(hiddenDisabilityInformationRelease.hasAttribute("required")).toBe(false)
    expect(disabilityInformationRelease.hasAttribute("required")).toBe(true)
    expect(checkbox.hasAttribute("required")).toBe(false)
  })

  test("blank provider info requires the no-provider checkbox instead of provider fields", () => {
    document.body.innerHTML = `
      <form data-controller="paper-application">
        <fieldset>
          <input type="checkbox" name="no_certifying_professional_information">
          <p class="text-sm">Provider description</p>
          <div class="grid">
            <input type="text" name="application[certifying_professional_name]" required>
            <input type="tel" name="application[certifying_professional_phone]" required>
            <input type="email" name="application[certifying_professional_email]" required>
            <input type="text" name="application[certifying_professional_fax]">
          </div>
          <input type="hidden" name="application[disability_information_release_authorized]" value="0">
          <input type="checkbox" name="application[disability_information_release_authorized]" value="1" required>
        </fieldset>
      </form>
    `

    const form = document.querySelector("[data-controller='paper-application']")
    const directController = new PaperApplicationController()
    const checkbox = document.querySelector("input[name='no_certifying_professional_information']")
    const providerName = document.querySelector("input[name='application[certifying_professional_name]']")
    const providerPhone = document.querySelector("input[name='application[certifying_professional_phone]']")
    const providerEmail = document.querySelector("input[name='application[certifying_professional_email]']")
    const hiddenDisabilityInformationRelease = document.querySelector("input[type='hidden'][name='application[disability_information_release_authorized]']")
    const disabilityInformationRelease = document.querySelector("input[type='checkbox'][name='application[disability_information_release_authorized]']")

    Object.defineProperty(directController, "element", {
      value: form,
      writable: false,
      configurable: true
    })

    directController.syncCertifyingProfessionalRequirement()

    expect(providerName.hasAttribute("required")).toBe(false)
    expect(providerPhone.hasAttribute("required")).toBe(false)
    expect(providerEmail.hasAttribute("required")).toBe(false)
    expect(hiddenDisabilityInformationRelease.hasAttribute("required")).toBe(false)
    expect(disabilityInformationRelease.hasAttribute("required")).toBe(false)
    expect(checkbox.hasAttribute("required")).toBe(true)
    expect(checkbox.validationMessage).toBe("Check this box if no certifying professional information was provided.")

    providerName.value = "Dr. Test"
    providerPhone.value = "555-111-2222"
    providerEmail.value = "dr.test@example.com"
    directController.syncCertifyingProfessionalRequirement({ target: providerEmail })

    expect(providerName.hasAttribute("required")).toBe(true)
    expect(providerPhone.hasAttribute("required")).toBe(true)
    expect(providerEmail.hasAttribute("required")).toBe(true)
    expect(hiddenDisabilityInformationRelease.hasAttribute("required")).toBe(false)
    expect(disabilityInformationRelease.hasAttribute("required")).toBe(true)
    expect(checkbox.hasAttribute("required")).toBe(false)
    expect(checkbox.validationMessage).toBe("")
  })

  test("submit gate combines required attestations, proof actions, disability, and provider choices", () => {
    document.body.innerHTML = `
      <form data-controller="paper-application">
        <fieldset data-requires-one-checkbox="true">
          <legend>Disability type</legend>
          <label><input type="checkbox" name="constituent[hearing_disability]"> Hearing</label>
          <label><input type="checkbox" name="constituent[vision_disability]"> Vision</label>
        </fieldset>
        <div>
          <input type="checkbox" id="application_maryland_resident" name="application[maryland_resident]" required aria-describedby="maryland_resident_hint">
          <label for="application_maryland_resident">Confirm the applicant marked Maryland residency on the paper form.</label>
          <p id="maryland_resident_hint">Required. Uploading proof of residency does not check this box.</p>
        </div>
        <label><input type="checkbox" name="application[information_verified]" required> I verify that the information entered from the paper application is accurate and complete</label>
        <label>First Name <input type="text" name="constituent[first_name]" required></label>
        <fieldset>
          <legend>Income proof</legend>
          <label>Upload <input type="radio" name="income_proof_action" value="upload_only" required></label>
          <label>Accept <input type="radio" name="income_proof_action" value="accept" required></label>
          <label>Reject <input type="radio" name="income_proof_action" value="reject" required></label>
        </fieldset>
        <label>Income proof file <input type="file" name="income_proof" required></label>
        <fieldset>
          <legend>Certifying Professional Information</legend>
          <label><input type="checkbox" name="no_certifying_professional_information"> No certifying professional information provided</label>
          <p class="text-sm">Provider description</p>
          <div class="grid">
            <label>Provider Name <input type="text" name="application[certifying_professional_name]"></label>
            <label>Provider Phone <input type="tel" name="application[certifying_professional_phone]"></label>
            <label>Provider Email <input type="email" name="application[certifying_professional_email]"></label>
          </div>
          <input type="hidden" name="application[disability_information_release_authorized]" value="0">
          <div>
            <input type="checkbox" id="application_disability_information_release_authorized" name="application[disability_information_release_authorized]" value="1" aria-describedby="disability_release_hint">
            <label for="application_disability_information_release_authorized">I authorize the release and sharing of my disability-related information.</label>
            <p id="disability_release_hint">The program may contact this provider to verify my disability certification.</p>
          </div>
        </fieldset>
        <div data-paper-application-target="status"></div>
        <button type="submit" data-paper-application-target="submitButton">Submit</button>
      </form>
    `

    const form = document.querySelector("[data-controller='paper-application']")
    const submitButton = document.querySelector("[data-paper-application-target='submitButton']")
    const status = document.querySelector("[data-paper-application-target='status']")
    const directController = new PaperApplicationController()

    Object.defineProperty(directController, "element", {
      value: form,
      writable: false,
      configurable: true
    })
    Object.defineProperty(directController, "hasSubmitButtonTarget", {
      value: true,
      writable: false,
      configurable: true
    })
    Object.defineProperty(directController, "submitButtonTarget", {
      value: submitButton,
      writable: false,
      configurable: true
    })
    Object.defineProperty(directController, "hasStatusTarget", {
      value: true,
      writable: false,
      configurable: true
    })
    Object.defineProperty(directController, "statusTarget", {
      value: status,
      writable: false,
      configurable: true
    })
    Object.defineProperty(directController, "hasRejectionButtonTarget", {
      value: false,
      writable: false,
      configurable: true
    })
    directController.elementIsVisible = () => true
    const missingLabels = () => Array.from(status.querySelectorAll('a')).map(link => link.textContent)

    directController.syncFormState()
    expect(submitButton.disabled).toBe(true)
    expect(missingLabels()).toEqual([
      "Confirm the applicant marked Maryland residency on the paper form.",
      "I verify that the information entered from the paper application is accurate and complete",
      "First Name", "Income proof file", "No certifying professional information provided", "Income proof", "Disability type"
    ])
    const residencyLink = status.querySelector('a[href="#application_maryland_resident"]')
    expect(residencyLink).not.toBeNull()
    residencyLink.focus()
    directController.syncFormState()
    expect(document.activeElement).toBe(residencyLink)
    expect(status.querySelector('a')).toBe(residencyLink)
    status.querySelectorAll('a').forEach(link => {
      expect(document.getElementById(decodeURIComponent(link.hash.slice(1)))).not.toBeNull()
    })

    document.querySelector('input[name="constituent[hearing_disability]"]').checked = true
    document.querySelector('input[name="application[maryland_resident]"]').checked = true
    document.querySelector('input[name="application[information_verified]"]').checked = true
    document.querySelector('input[name="income_proof_action"][value="upload_only"]').checked = true
    document.querySelector('input[name="no_certifying_professional_information"]').checked = true

    directController.syncFormState()
    expect(submitButton.disabled).toBe(true)
    expect(missingLabels()).toEqual(["First Name", "Income proof file"])
    expect(status.querySelector('a[href="#application_maryland_resident"]')).toBeNull()

    document.querySelector('input[name="constituent[first_name]"]').value = "Ada"
    directController.syncFormState()
    expect(submitButton.disabled).toBe(true)
    expect(missingLabels()).toEqual(["Income proof file"])

    const incomeProof = document.querySelector('input[name="income_proof"]')
    Object.defineProperty(incomeProof, "files", {
      value: [new File(["proof"], "income.pdf", { type: "application/pdf" })],
      configurable: true
    })
    directController.syncFormState()
    expect(submitButton.disabled).toBe(false)
    expect(status.textContent).toBe("Paper application is ready to submit.")

    document.querySelector('input[name="no_certifying_professional_information"]').checked = false
    document.querySelector('input[name="application[certifying_professional_name]"]').value = "Dr. Test"
    directController.syncFormState()

    expect(submitButton.disabled).toBe(true)
    expect(missingLabels()).toEqual([
      "Provider Phone", "Provider Email", "I authorize the release and sharing of my disability-related information."
    ])

    document.querySelector('input[name="application[certifying_professional_phone]"]').value = "555-111-2222"
    document.querySelector('input[name="application[certifying_professional_email]"]').value = "dr.test@example.com"
    directController.syncFormState()

    expect(submitButton.disabled).toBe(true)
    expect(missingLabels()).toEqual(["I authorize the release and sharing of my disability-related information."])

    // The form renders a hidden "0" companion before the checkbox, so scope by type like the real markup.
    document.querySelector('input[type="checkbox"][name="application[disability_information_release_authorized]"]').checked = true
    directController.syncFormState()

    expect(submitButton.disabled).toBe(false)
    expect(status.textContent).toBe("Paper application is ready to submit.")
  })

  test("dependent submit gate names a missing guardian and preserves upload priority", () => {
    document.body.innerHTML = `
      <form data-controller="paper-application">
        <input type="radio" name="applicant_type" value="dependent" checked>
        <input type="hidden" name="guardian_id" value="">
        <div data-paper-application-target="status"></div>
        <button type="submit" data-paper-application-target="submitButton">Submit</button>
      </form>
    `

    const form = document.querySelector("[data-controller='paper-application']")
    const guardianId = form.querySelector('[name="guardian_id"]')
    const submitButton = form.querySelector('[data-paper-application-target="submitButton"]')
    const status = form.querySelector('[data-paper-application-target="status"]')
    const directController = new PaperApplicationController()

    Object.defineProperty(directController, "element", { value: form, configurable: true })
    Object.defineProperty(directController, "hasSubmitButtonTarget", { value: true, configurable: true })
    Object.defineProperty(directController, "submitButtonTarget", { value: submitButton, configurable: true })
    Object.defineProperty(directController, "hasStatusTarget", { value: true, configurable: true })
    Object.defineProperty(directController, "statusTarget", { value: status, configurable: true })
    Object.defineProperty(directController, "hasRejectionButtonTarget", { value: false, configurable: true })
    directController.elementIsVisible = () => true

    directController._applySubmitGating()
    expect(submitButton.disabled).toBe(true)
    expect(status.textContent).toBe("Select or create a guardian before submitting this dependent's application.")

    guardianId.value = "42"
    directController._applySubmitGating()
    expect(submitButton.disabled).toBe(false)
    expect(status.textContent).toBe("Paper application is ready to submit.")

    guardianId.value = ""
    const widget = document.createElement("div")
    widget.dataset.scanState = "pending"
    widget.innerHTML = '<input type="file">'
    widget.querySelector("input").setCustomValidity("Wait for the document virus checks before submitting.")
    form.append(widget)
    directController._applySubmitGating()
    expect(submitButton.disabled).toBe(true)
    expect(status.textContent).toBe("Wait for the document virus checks before submitting.")

    widget.dataset.scanState = "blocked"
    widget.querySelector("input").setCustomValidity("This file did not pass. Choose another file.")
    directController._applySubmitGating()
    expect(status.textContent).toBe("This file did not pass. Choose another file.")

    widget.hidden = true
    directController._applySubmitGating()
    expect(status.textContent).toBe("Select or create a guardian before submitting this dependent's application.")
  })
})
