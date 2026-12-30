import { Controller } from "@hotwired/stimulus";
import { setVisible } from "../../utils/visibility";
import { documentUploadBlocker } from "../../utils/document_upload_state";
import {
  blockingCheckboxGroups,
  blockingRadioGroups,
  blockingRequiredControls,
  elementIsVisible as isElementVisible,
  controlLabel,
  incompleteRequirements
} from "../../utils/submit_gate_state";

export default class extends Controller {
  static values = { incompleteMessage: String };
  static targets = [
    "submitButton", "rejectionButton", "status", "applicantLocale", "languagePreferenceNotice"
  ];

  connect() {
    this._incomeExceedsThreshold = false;
    this._boundIncome = this.handleIncomeValidation.bind(this);
    this._boundSync = this.syncFormState.bind(this);
    this._boundScanStatus = this._applySubmitGating.bind(this);
    this.element.addEventListener("income-validation:validated", this._boundIncome);
    this.element.addEventListener("input", this._boundSync);
    this.element.addEventListener("change", this._boundSync);
    this.element.addEventListener("document-upload:status", this._boundScanStatus);
    this.updateLanguagePreferenceNotices();
    requestAnimationFrame(() => this.syncFormState());
  }

  disconnect() {
    this.preferenceRequest?.abort();
    this.element.removeEventListener("income-validation:validated", this._boundIncome);
    this.element.removeEventListener("input", this._boundSync);
    this.element.removeEventListener("change", this._boundSync);
    this.element.removeEventListener("document-upload:status", this._boundScanStatus);
  }

  applicantLocaleTargetConnected() { this.updateLanguagePreferenceNotices(); }

  handleIncomeValidation(event) {
    this._incomeExceedsThreshold = !!event.detail.exceedsThreshold;
    this._applySubmitGating();
  }

  syncAdultVerificationGate() { this._applySubmitGating(); }

  beforeSubmit() {
    const root = this.element.querySelector("[data-controller~='adult-picker']");
    const picker = root && this.application.getControllerForElementAndIdentifier(root, "adult-picker");
    picker?.highlightChanges();
  }

  _adultVerificationBlocker() {
    const idInput = this.element.querySelector('[name="existing_constituent_id"]');
    if (!idInput || idInput.disabled || !String(idInput.value || "").trim()) return null;

    const checkbox = this.element.querySelector(
      'input[type="checkbox"][name="contact_info_verified"][data-adult-picker-target="verificationCheckbox"]'
    );
    return checkbox && !checkbox.disabled && !checkbox.checked ? checkbox : null;
  }

  /**
   * @private
   */
  _applySubmitGating() {
    const incomeBlocks = !!this._incomeExceedsThreshold;
    const verificationBlocker = this._adultVerificationBlocker();
    const requiredControlBlocks = this._requiredControlsBlockSubmit();
    const proofActionBlocks = this._requiredRadioGroupBlocksSubmit();
    const checkboxGroupBlocks = this._checkboxGroupBlocksSubmit();
    const guardianSelectionBlocks = this._guardianSelectionBlocksSubmit();
    const uploadBlocker = documentUploadBlocker(this.element, field => this.elementIsVisible(field));
    const disable = incomeBlocks || !!verificationBlocker || requiredControlBlocks || proofActionBlocks ||
      checkboxGroupBlocks || uploadBlocker !== null || guardianSelectionBlocks;

    if (this.hasSubmitButtonTarget) {
      this.submitButtonTarget.disabled = disable;
      this.submitButtonTarget.setAttribute("aria-disabled", disable ? "true" : "false");
      if (disable) {
        this.submitButtonTarget.setAttribute("disabled", "disabled");
      } else {
        this.submitButtonTarget.removeAttribute("disabled");
      }
    }

    if (this.hasStatusTarget) {
      const requirements = disable && !uploadBlocker && !guardianSelectionBlocks
        ? incompleteRequirements(this.element, field => this.elementIsVisible(field))
        : [];
      if (verificationBlocker && !uploadBlocker && !guardianSelectionBlocks) {
        requirements.push({ label: controlLabel(verificationBlocker), control: verificationBlocker });
      }
      const message = uploadBlocker?.validationMessage || (guardianSelectionBlocks
        ? "Select or create a guardian before submitting this dependent's application."
        : (disable
          ? `${this.incompleteMessageValue}${requirements.length ? " Still needed:" : ""}`
          : "Paper application is ready to submit."));
      this._renderSubmitStatus(message, requirements);
    }

    if (this.hasRejectionButtonTarget) {
      setVisible(this.rejectionButtonTarget, incomeBlocks);
    } else if (incomeBlocks) {
      console.warn("Missing rejectionButton target - check HTML structure");
    }
  }

  _guardianSelectionBlocksSubmit() {
    const type = this.element.querySelector('[name="applicant_type"]:checked');
    if (type?.value !== "dependent") return false;

    const guardian = this.element.querySelector('[name="guardian_id"]');
    return !String(guardian?.value || "").trim();
  }

  /**
   * Hides provider fields and removes their required state when the no-provider option is selected.
   */
  toggleCertifyingProfessional(event) {
    this.syncFormState(event);
  }

  syncFormState(event = null) {
    this.syncCertifyingProfessionalRequirement(event);
    this._applySubmitGating();
  }

  syncCertifyingProfessionalRequirement(event = null) {
    if (event?.target && !this._isCertifyingProfessionalControl(event.target)) return;

    const checkbox = this.element.querySelector('input[name="no_certifying_professional_information"]');
    if (!checkbox) return;

    const fieldset = checkbox.closest('fieldset');
    if (!fieldset) return;

    const isChecked = checkbox.checked;
    const certifyingProfessionalFields = Array.from(fieldset.querySelectorAll('input, select, textarea'))
      .filter((field) => field.name?.startsWith("application[certifying_professional_"));
    const requiredProviderFields = Array.from(certifyingProfessionalFields)
      .filter((field) => this._isApplicationCertifyingProfessionalField(field));
    const hasProviderInfo = certifyingProfessionalFields
      .some((field) => String(field.value || "").trim() !== "");
    const description = fieldset.querySelector('p.text-sm');
    const fieldsContainer = fieldset.querySelector('.grid');
    const disabilityInformationRelease = fieldset.querySelector('input[type="checkbox"][name="application[disability_information_release_authorized]"]');

    if (isChecked) {
      if (description) description.classList.add('hidden');
      if (fieldsContainer) fieldsContainer.classList.add('hidden');

      this._setRequired(requiredProviderFields, false);
      this._setRequired([disabilityInformationRelease], false);
      checkbox.required = false;
      checkbox.setCustomValidity("");
      return;
    }

    if (description) description.classList.remove('hidden');
    if (fieldsContainer) fieldsContainer.classList.remove('hidden');

    this._setRequired(requiredProviderFields, hasProviderInfo);
    this._setRequired([disabilityInformationRelease], hasProviderInfo);
    checkbox.required = !hasProviderInfo;
    checkbox.setCustomValidity(hasProviderInfo ? "" : "Check this box if no certifying professional information was provided.");
  }

  _isApplicationCertifyingProfessionalField(field) {
    return field.name.startsWith("application[certifying_professional_") && !field.name.includes("fax");
  }

  _isCertifyingProfessionalControl(field) {
    return field.name === "no_certifying_professional_information" ||
      field.name?.startsWith("application[certifying_professional_");
  }

  _setRequired(fields, required) {
    fields.filter(Boolean).forEach((field) => {
      if (required) {
        field.setAttribute('required', 'required');
        field.setAttribute('aria-required', 'true');
      } else {
        field.removeAttribute('required');
        field.removeAttribute('aria-required');
      }
    });
  }

  _requiredControlsBlockSubmit() {
    return this._blockingRequiredControls().length > 0;
  }

  _requiredRadioGroupBlocksSubmit() {
    return this._blockingRadioGroups().length > 0;
  }

  _checkboxGroupBlocksSubmit() {
    return this._blockingCheckboxGroups().length > 0;
  }

  _blockingRequiredControls() {
    return blockingRequiredControls(this.element, (field) => this.elementIsVisible(field));
  }

  _blockingRadioGroups() {
    return blockingRadioGroups(this.element, (field) => this.elementIsVisible(field));
  }

  _blockingCheckboxGroups() {
    return blockingCheckboxGroups(this.element, (field) => this.elementIsVisible(field));
  }

  _renderSubmitStatus(message, requirements) {
    requirements.forEach(({ control }) => {
      control.classList.add("scroll-mt-24");
      if (control.id) return;
      let id;
      do {
        this._nextMissingFieldId = (this._nextMissingFieldId || 0) + 1;
        id = `paper-required-${this._nextMissingFieldId}`;
      } while (document.getElementById(id));
      control.id = id;
    });

    const signature = JSON.stringify([message, requirements.map(({ label, control }) => [label, control.id])]);
    // Keep focus and live announcements stable when an input event changes no blocker.
    if (signature === this._submitStatusSignature) return;
    this._submitStatusSignature = signature;

    const explanation = document.createElement("p");
    explanation.textContent = message;
    const content = [explanation];
    if (requirements.length) {
      const list = document.createElement("ul");
      list.className = "mt-2 list-disc space-y-1 pl-5";
      requirements.forEach(({ label, control }) => {
        const item = document.createElement("li");
        const link = document.createElement("a");
        link.href = `#${encodeURIComponent(control.id)}`;
        link.className = "text-primary-700 underline hover:text-primary-900 rounded";
        link.textContent = label;
        item.append(link);
        list.append(item);
      });
      content.push(list);
    }
    this.statusTarget.replaceChildren(...content);
  }

  /**
   * Copies form values into the rejection modal and opens it.
   * Native <dialog> uses showModal() for modal focus behavior.
   */
  openRejectionModal() {
    const dialog = document.getElementById('rejection-modal');
    if (!dialog) {
      console.error('Rejection modal not found');
      return;
    }

    this._populateRejectionModalFields(dialog);

    if (dialog.tagName === 'DIALOG') {
      dialog.showModal();
    } else {
      console.warn('rejection-modal is not a <dialog> element');
      setVisible(dialog, true);
    }
  }

  updateLanguagePreferenceNotices() {
    if (!this.hasLanguagePreferenceNoticeTarget) return;

    const locale = this.currentApplicantLocale();
    const message = locale === 'es'
      ? 'Applicant prefers to receive Spanish communications. Please ensure any custom rejection reason is translated.'
      : 'Applicant prefers to receive English communications.';

    this.languagePreferenceNoticeTargets.forEach((target) => {
      target.textContent = message;
    });
  }

  currentApplicantLocale() {
    if (!this.hasApplicantLocaleTarget) return 'en';

    const visibleSelect = this.applicantLocaleTargets.find((target) => this.elementIsVisible(target));
    if (visibleSelect && visibleSelect.value) return visibleSelect.value;

    return this.applicantLocaleTargets[0]?.value || 'en';
  }

  elementIsVisible(element) {
    return isElementVisible(element);
  }

  /**
   * @private
   */
  _populateRejectionModalFields(dialog) {
    // The dialog owns a separate form outside this controller. Only read enabled
    // fields from the active applicant section, never a previous selection.
    const form = dialog.querySelector("form");
    const errors = dialog.querySelector("[data-modal-errors]");
    form.reset();
    errors.replaceChildren();
    const input = new FormData(this.element);
    const fields = form.elements;
    const dependent = input.get("applicant_type") === "dependent";
    const recipientId = input.get(dependent ? "dependent_id" : "existing_constituent_id") || "";
    const dependentEmail = dependent ? input.get("constituent[dependent_email]") || "" : "";
    const email = input.get("constituent[email]") || dependentEmail || "";
    fields.namedItem("id").value = recipientId;
    fields.namedItem("email").value = email;
    fields.namedItem("dependent_email").value = dependentEmail;
    for (const key of ["first_name", "last_name", "phone"]) {
      fields.namedItem(key).value = input.get("constituent[" + key + "]") || "";
    }
    for (const key of ["household_size", "annual_income"]) {
      fields.namedItem(key).value = input.get("application[" + key + "]") || "";
    }
    dialog.querySelector("#rejection-applicant").textContent = [fields.first_name.value, fields.last_name.value].join(" ").trim();
    const confirmation = dialog.querySelector("#rejection_recipient_confirmed");
    confirmation.checked = false;
    form.onchange = event => {
      if (event.target.name === "communication_preference") {
        confirmation.checked = false;
        errors.replaceChildren();
      }
    };
    this._loadExistingRecipientPreference(dialog, recipientId, email);
  }

  async _loadExistingRecipientPreference(dialog, id, email) {
    const notice = dialog.querySelector("#rejection-existing-preference");
    notice.classList.add("hidden");
    this.preferenceRequest?.abort();
    if (!id && !email) return;

    const request = new AbortController();
    this.preferenceRequest = request;
    try {
      const response = await fetch("/admin/paper_applications/recipient_preference", {
        method: "POST",
        body: new URLSearchParams({ id, email }),
        headers: { Accept: "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "" },
        signal: request.signal
      });
      if (!response.ok) return;

      const data = await response.json();
      const preference = data.communication_preference;
      if (request.signal.aborted || !data.found || !["email", "letter"].includes(preference)) return;

      // An explicit choice wins even if the profile lookup finishes later.
      const choices = dialog.querySelector("form").elements.namedItem("communication_preference");
      if (!choices.value) {
        choices.value = preference;
        dialog.querySelector("#rejection_recipient_confirmed").checked = false;
      }
      dialog.querySelector("#rejection-preference-value").textContent = preference === "letter" ? "Printed Letter" : "Email";
      notice.classList.remove("hidden");
    } catch (_error) {
      // The required radio group stays unset until staff choose a method.
    }
  }
}
