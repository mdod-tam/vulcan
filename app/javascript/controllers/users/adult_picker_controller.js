import { Controller } from "@hotwired/stimulus"
import { setVisible, setFieldValue } from "../../utils/visibility"

// Paper applicant selection, contact modes, and changes to on-file values.
export default class extends Controller {
  static targets = [
    "searchPane",
    "selectedPane",
    "selectedHeading",
    "constituentIdField",
    "selectedAdultDisplay",
    "displaySelection",
    "onFileSummary",
    "onFileSummaryContent",
    "incomeCopyButton",
    "certifyingProfessionalCopyButton",
    "contactModeRadio",
    "accountChoices",
    "largePrintField",
    "verificationCheckbox",
    "verificationSection",
    "contactModeSection"
  ]

  connect() {
    this.selectedValue = !!(this.hasConstituentIdFieldTarget && this.constituentIdFieldTarget.value)
    this._invalidateAdultContext()
    // On a failed submission, preserve staff edits instead of replacing them with database values.
    this._restoredFromSubmission = this.element.dataset.adultPickerRestoredValue === "true"
    this.togglePanes()

    if (this.selectedValue) {
      this.fetchAdultContext(this.constituentIdFieldTarget.value)
    }
  }

  disconnect() {
    this._invalidateAdultContext()
  }

  selectAdult(id, displayHTML, _userData) {
    this.clearSelection({ dispatch: false })
    if (this.hasConstituentIdFieldTarget) this.constituentIdFieldTarget.value = id

    const box = this.selectedPaneTarget.querySelector(".adult-details-container")
    if (box) box.innerHTML = displayHTML

    this.selectedValue = true
    this.togglePanes()
    this.fetchAdultContext(id)
    this.dispatchSelectionChange()
  }

  _fillSelectedCardIfEmpty(user) {
    if (!user || !this.hasSelectedPaneTarget) return
    const box = this.selectedPaneTarget.querySelector('.adult-details-container')
    if (!box || box.childElementCount > 0) return
    const name = [user.first_name, user.middle_initial, user.last_name].filter(Boolean).join(' ')
    if (name) this._renderSelectedCandidate({ name, date_of_birth: this._formatDateForInput(user.date_of_birth) })
  }

  _renderSelectedCandidate(candidate) {
    const box = this.selectedPaneTarget.querySelector('.adult-details-container')
    if (!box) return

    box.replaceChildren()
    const name = document.createElement('div')
    name.className = 'font-medium'
    name.textContent = String(candidate.name || '')
    box.appendChild(name)

    if (candidate.date_of_birth) {
      const dob = document.createElement('div')
      dob.className = 'text-sm text-gray-600'
      dob.textContent = String(candidate.date_of_birth)
      box.appendChild(dob)
    }
  }

  clearSelection({ dispatch = true } = {}) {
    if (this.hasConstituentIdFieldTarget) this.constituentIdFieldTarget.value = ""

    // Clear the retry guard so a replacement adult can populate the fields.
    this._restoredFromSubmission = false
    this._invalidateAdultContext()
    this.selectedValue = false
    this.togglePanes()
    this._clearPrefillFields()
    this._hideOnFileSummary()
    this._hideContactMode()
    this._hideVerification()
    this._resetContactMode()
    if (dispatch) this.dispatchSelectionChange()
  }

  createNewApplicant() {
    this.clearSelection({ dispatch: false })
    this.dispatch("createNew", { detail: { createNew: true } })
  }

  contactModeChanged(event) {
    const mode = event.target.value
    const contactFields = this._getContactFieldElements()

    if (mode === "on_file") {
      contactFields.forEach(el => {
        const key = this._fieldKey(el)
        if (key && this._onFileData[key] !== undefined) {
          el.value = this._onFileData[key] || ""
        }
        el.readOnly = true
        el.classList.add("bg-gray-100", "text-gray-500")
      })
      this._lockDeliveryPreference(true)
    } else {
      contactFields.forEach(el => {
        el.readOnly = false
        el.classList.remove("bg-gray-100", "text-gray-500")
      })
      this._lockDeliveryPreference(false)
    }

    if (this.hasLargePrintFieldTarget) {
      const onFile = mode === "on_file"
      this.largePrintFieldTarget.disabled = onFile
      if (onFile) this._setLargePrintCheckbox(this._onFileData.large_print_letters)
    }
    this.element.dataset.onFileDeliveryPreference = mode === "on_file" ? this._onFileData.communication_preference || "" : ""
    this.dispatch("contactModeChange")
  }

  verificationChanged(event) {
    this.dispatch("verificationChange", { detail: { verified: event.target.checked } })
  }

  async fetchAdultContext(userId) {
    this._invalidateAdultContext()
    const generation = this._contextGeneration

    try {
      const response = await fetch(`/admin/users/${userId}/adult_application_context`, {
        headers: { 'Accept': 'application/json' },
        credentials: 'same-origin'
      })
      if (!response.ok) return

      const data = await response.json()
      if (generation !== this._contextGeneration || !this.selectedValue ||
          !this.hasConstituentIdFieldTarget || this.constituentIdFieldTarget.value !== String(userId)) return
      if (!data.success) return

      this._applyAdultContext(data)
    } catch (e) {
      if (generation === this._contextGeneration) console.warn('fetchAdultContext failed', e)
    }
  }

  _invalidateAdultContext() {
    this._contextGeneration = (this._contextGeneration || 0) + 1
    this._adultApplicationContext = null
    this._onFileData = {}
    this._hideOnFileSummary()
  }

  /**
   * Applies fetched applicant context after a search selection or a restored retry.
   * @private
   */
  _applyAdultContext(data) {
    this._adultApplicationContext = data
    this._storeOnFileData(data.user)
    // A retry can have no search-result card. Fill that empty card without replacing richer search markup.
    this._fillSelectedCardIfEmpty(data.user)
    // Only editable fields can come from a retry. Refresh protected contacts and their feedback.
    this._setAccountContacts(this._onFileData)
    if (!this._restoredFromSubmission) this._autopopulateFields(data.user)
    this._showOnFileSummary(data)
    this._showContactMode()
    this._showVerification()
    this._applyCurrentContactMode()
    this._toggleCopyButtons(data)
  }

  useLastApplicationIncomeInfo() {
    const data = this._adultApplicationContext
    if (!data) return

    setFieldValue('input[name="application[household_size]"]', data.household_size)
    setFieldValue('input[name="application[annual_income]"]', data.annual_income)
  }

  useLastApplicationCertifyingProfessional() {
    const data = this._adultApplicationContext
    if (!data) return

    setFieldValue('input[name="application[certifying_professional_name]"]', data.certifying_professional_name)
    setFieldValue('input[name="application[certifying_professional_phone]"]', data.certifying_professional_phone)
    setFieldValue('input[name="application[certifying_professional_fax]"]', data.certifying_professional_fax)
    setFieldValue('input[name="application[certifying_professional_email]"]', data.certifying_professional_email)
  }

  highlightChanges() {
    const contactFields = this._getContactFieldElements()
    contactFields.forEach(el => {
      const key = this._fieldKey(el)
      if (!key || this._onFileData[key] === undefined) return

      const changed = el.value !== (this._onFileData[key] || "")
      el.classList.toggle("border-l-4", changed)
      el.classList.toggle("border-warning-400", changed)
      el.classList.toggle("pl-2", changed)
    })
  }

  togglePanes() {
    this.accountChoicesTargets.forEach(group => { group.disabled = this.selectedValue })
    if (this.selectedValue) this._setAccountContacts({})
    const hideSearch = this.selectedValue
    if (this.hasSearchPaneTarget) setVisible(this.searchPaneTarget, !hideSearch)
    if (this.hasSelectedPaneTarget) setVisible(this.selectedPaneTarget, hideSearch)
  }

  _setAccountContacts(data) {
    for (const key of ["email", "phone"]) {
      const field = this.element.querySelector(`input[name="constituent[${key}]"]`)
      if (!field) continue

      const checkbox = this.element.querySelector(key === "email" ? "#no_email_address_checkbox" : "#no_phone_number_checkbox")
      const missing = data[key] === ""
      if (checkbox && checkbox.checked !== missing) {
        checkbox.checked = missing
        checkbox.dispatchEvent(new Event("change", { bubbles: true }))
      }
      field.value = data[key] || ""
      field.readOnly = this.selectedValue
      field.classList.toggle("bg-gray-100", this.selectedValue)
      field.dispatchEvent(new Event("input", { bubbles: true }))
    }
    const radios = this.element.querySelectorAll('input[name="constituent[phone_type]"]')
    radios.forEach(radio => { radio.checked = radio.value === data.phone_type })
    radios[0]?.dispatchEvent(new Event("change", { bubbles: true }))
  }

  _storeOnFileData(user) {
    if (!user) return
    this._onFileData = {
      email: user.email || "",
      phone: user.phone || "",
      phone_type: user.phone_type || "",
      physical_address_1: user.physical_address_1 || "",
      physical_address_2: user.physical_address_2 || "",
      city: user.city || "",
      state: user.state || "",
      zip_code: user.zip_code || "",
      communication_preference: user.communication_preference || "",
      large_print_letters: user.large_print_letters,
      preferred_means_of_communication: user.preferred_means_of_communication || "",
      locale: user.locale || ""
    }
  }

  _autopopulateFields(user) {
    if (!user) return

    this._setLargePrintCheckbox(user.large_print_letters)

    const fieldMap = {
      'constituent[first_name]': user.first_name,
      'constituent[middle_initial]': user.middle_initial,
      'constituent[last_name]': user.last_name,
      'constituent[date_of_birth]': this._formatDateForInput(user.date_of_birth),
      'constituent[physical_address_1]': user.physical_address_1,
      'constituent[physical_address_2]': user.physical_address_2,
      'constituent[city]': user.city,
      'constituent[state]': user.state,
      'constituent[zip_code]': user.zip_code,
      'constituent[locale]': user.locale,
      'constituent[preferred_means_of_communication]': user.preferred_means_of_communication,
      'constituent[referral_source]': user.referral_source
    }

    Object.entries(fieldMap).forEach(([name, value]) => {
      if (value === undefined || value === null) return
      const el = document.querySelector(`[name="${name}"]`)
      if (!el) return
      el.value = value
      el.dispatchEvent(new Event('input', { bubbles: true }))
      el.dispatchEvent(new Event('change', { bubbles: true }))
    })

    if (user.communication_preference) {
      const radio = document.querySelector(`input[name="constituent[communication_preference]"][value="${user.communication_preference}"]`)
      if (radio) {
        radio.checked = true
        radio.dispatchEvent(new Event('change', { bubbles: true }))
      }
    }
  }

  _showOnFileSummary(data) {
    if (!this.hasOnFileSummaryTarget) return
    setVisible(this.onFileSummaryTarget, true)

    if (this.hasOnFileSummaryContentTarget) {
      const u = data.user
      const products = data.product_names?.length ? data.product_names.join(', ') : 'No product on file'
      const lastDate = data.last_application_date
        ? new Date(data.last_application_date).toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' })
        : 'None'

      const address = [u.physical_address_1, u.city, u.state].filter(Boolean).join(', ')
        + (u.zip_code ? ` ${u.zip_code}` : '')

      const rows = [
        ['Name', `${u.first_name || ''} ${u.last_name || ''}`],
        ['DOB', this._formatDateForInput(u.date_of_birth) || 'N/A'],
        ['Email', u.email || 'N/A'],
        ['Phone', u.phone || 'N/A'],
        ['Address', address || 'N/A'],
        ['Last App', lastDate],
        ['Products', products]
      ]

      const grid = document.createElement('div')
      grid.className = 'grid grid-cols-2 gap-x-4 gap-y-1 text-sm'
      rows.forEach(([label, value], _i) => {
        const cell = document.createElement('div')
        if (label === 'Address') cell.className = 'col-span-2'
        const bold = document.createElement('span')
        bold.className = 'font-medium text-gray-700'
        bold.textContent = `${label}: `
        cell.appendChild(bold)
        cell.appendChild(document.createTextNode(value))
        grid.appendChild(cell)
      })
      this.onFileSummaryContentTarget.replaceChildren(grid)
    }
  }

  _formatDateForInput(value) {
    if (!value) return ""
    const match = String(value).match(/^(\d{4})-(\d{2})-(\d{2})$/)
    if (!match) return value

    return `${match[2]}/${match[3]}/${match[1]}`
  }

  _hideOnFileSummary() {
    if (this.hasOnFileSummaryTarget) setVisible(this.onFileSummaryTarget, false)
    this._toggleCopyButtons()
  }

  _showContactMode() {
    if (!this.hasContactModeSectionTarget) return

    setVisible(this.contactModeSectionTarget, true)
    this._toggleSectionFieldsDisabled(this.contactModeSectionTarget, false)
  }

  _hideContactMode() {
    if (!this.hasContactModeSectionTarget) return

    setVisible(this.contactModeSectionTarget, false)
    this._toggleSectionFieldsDisabled(this.contactModeSectionTarget, true)
  }

  _showVerification() {
    if (!this.hasVerificationSectionTarget) return

    setVisible(this.verificationSectionTarget, true)
    this._toggleSectionFieldsDisabled(this.verificationSectionTarget, false)
  }

  _hideVerification() {
    if (this.hasVerificationSectionTarget) {
      setVisible(this.verificationSectionTarget, false)
      this._toggleSectionFieldsDisabled(this.verificationSectionTarget, true)
    }
    if (this.hasVerificationCheckboxTarget) this.verificationCheckboxTarget.checked = false
  }

  _resetContactMode() {
    if (!this.hasContactModeRadioTarget) return
    this.contactModeRadioTargets.forEach(radio => {
      radio.checked = radio.value === "update"
    })
    this._getContactFieldElements().forEach(el => {
      el.readOnly = false
      el.classList.remove("bg-gray-100", "text-gray-500")
    })
    this._lockDeliveryPreference(false)
    delete this.element.dataset.onFileDeliveryPreference
    this.dispatch("contactModeChange")
  }

  _applyCurrentContactMode() {
    const selectedMode = this.contactModeRadioTargets.find(radio => radio.checked) || this.contactModeRadioTargets[0]
    if (selectedMode) this.contactModeChanged({ target: selectedMode })
  }

  _toggleCopyButtons(data = null) {
    const context = data || this._adultApplicationContext
    const hasIncomeData = !!(context && (context.household_size || context.annual_income))
    const hasCertifyingProfessionalData = !!(context && (
      context.certifying_professional_name ||
      context.certifying_professional_phone ||
      context.certifying_professional_fax ||
      context.certifying_professional_email
    ))

    if (this.hasIncomeCopyButtonTarget) setVisible(this.incomeCopyButtonTarget, hasIncomeData)
    if (this.hasCertifyingProfessionalCopyButtonTarget) setVisible(this.certifyingProfessionalCopyButtonTarget, hasCertifyingProfessionalData)
  }

  _toggleSectionFieldsDisabled(section, disabled) {
    const fields = section?.querySelectorAll('input, select, textarea')
    if (!fields) return

    fields.forEach(field => {
      field.disabled = disabled
    })
  }

  _clearPrefillFields() {
    this._setAccountContacts({})
    this._setLargePrintCheckbox(false)
    if (this.hasLargePrintFieldTarget) this.largePrintFieldTarget.disabled = false

    const fields = [
      'constituent[first_name]', 'constituent[middle_initial]', 'constituent[last_name]',
      'constituent[date_of_birth]',
      'constituent[physical_address_1]', 'constituent[physical_address_2]',
      'constituent[city]', 'constituent[state]', 'constituent[zip_code]',
      'constituent[locale]', 'constituent[preferred_means_of_communication]',
      'constituent[referral_source]'
    ]

    fields.forEach(name => {
      const el = document.querySelector(`[name="${name}"]`)
      if (el) {
        el.value = ''
        el.readOnly = false
        el.classList.remove("bg-gray-100", "text-gray-500", "border-l-4", "border-warning-400", "pl-2")
      }
    })

    ;['constituent[phone_type]', 'constituent[communication_preference]'].forEach(name => {
      document.querySelectorAll(`input[name="${name}"]`).forEach(radio => {
        radio.checked = false
        radio.disabled = false
      })
    })

    const stateEl = document.querySelector('[name="constituent[state]"]')
    if (stateEl) stateEl.value = 'MD'
  }

  _getContactFieldElements() {
    const contactFieldNames = [
      'constituent[physical_address_1]', 'constituent[physical_address_2]',
      'constituent[city]', 'constituent[state]', 'constituent[zip_code]',
      'constituent[locale]', 'constituent[preferred_means_of_communication]'
    ]
    return contactFieldNames
      .map(name => document.querySelector(`[name="${name}"]`))
      .filter(Boolean)
  }

  _setLargePrintCheckbox(value) {
    if (this.hasLargePrintFieldTarget) {
      this.largePrintFieldTarget.querySelector('input[type="checkbox"]').checked = value === true
    }
  }

  _lockDeliveryPreference(lock) {
    this.element.querySelectorAll('input[name="constituent[communication_preference]"]').forEach(radio => {
      radio.disabled = lock
    })
  }

  _fieldKey(el) {
    const match = el.name?.match(/constituent\[(\w+)\]/)
    return match ? match[1] : null
  }

  dispatchSelectionChange() {
    this.dispatch("selectionChange", { detail: { selectedValue: this.selectedValue } })
  }
}
