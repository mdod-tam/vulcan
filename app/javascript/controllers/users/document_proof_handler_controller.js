import { Controller } from "@hotwired/stimulus"
import { setVisible } from "../../utils/visibility"

/**
 * Controls acceptance, later review, or rejection of one document.
 * The document-upload control owns the pending file.
 * This controller clears that file on rejection.
 */
class DocumentProofHandlerController extends Controller {
  static targets = [
    "decision",
    "approveActions",
    "rejectActions",
    "acceptRadio",
    "uploadOnlyRadio",
    "rejectRadio",
    "noneProvidedCheckbox",
    "uploadSection",
    "rejectionSection",
    "fileInput",
    "rejectionReasonSelect",
    "reasonPreview",
    "languageNotice",
    "customReasonSection",
    "customReasonField"
  ]

  connect() {
    this.restoreStateFromFormData();
    this.updateVisibility();
    this.syncNoneProvidedCheckbox();
    
    if (this.hasRejectRadioTarget && this.rejectRadioTarget.checked) {
      this.previewRejectionReason();
      this.updateReasonInputMode();
    }
  }

  /**
   * Shows the sections for the review action restored by the server.
   */
  restoreStateFromFormData() {
    if (!this.hasAcceptRadioTarget || !this.hasRejectRadioTarget) {
      return;
    }

    const isAccepted = this.acceptRadioTarget.checked;
    const isUploadOnly = this.hasUploadOnlyRadioTarget && this.uploadOnlyRadioTarget.checked;
    const isRejected = this.rejectRadioTarget.checked;

    if (isAccepted || isUploadOnly || isRejected) {
      this.updateVisibility();
    }
  }

  /**
   * Updates sections for the selected review action.
   * @param {Event} event The change event from radio buttons
   */
  toggleProofAction(event) {
    this.updateVisibility();
    this.syncNoneProvidedCheckbox();
  }

  /**
   * Selects rejection with the none_provided reason.
   * @param {Event} event The change event from the none-provided checkbox
   */
  handleNoneProvided(event) {
    if (!this.hasRejectRadioTarget || !this.hasRejectionReasonSelectTarget) {
      return;
    }

    if (event.currentTarget.checked) {
      this.rejectRadioTarget.checked = true;
      this.rejectionReasonSelectTarget.value = 'none_provided';

      this.updateVisibility();
      this.previewRejectionReason();
      this.updateReasonInputMode();
      this.rejectRadioTarget.dispatchEvent(new Event('change', { bubbles: true }));
    } else if (this.rejectionReasonSelectTarget.value === 'none_provided') {
      this.rejectionReasonSelectTarget.value = '';
      this.updateVisibility();
    }
  }

  /**
   * Shows file controls for acceptance or later review, and reason controls for rejection.
   */
  updateVisibility() {
    if (!this.hasUploadSectionTarget || !this.hasRejectionSectionTarget) return
    if (!this.hasDecisionTarget && !this.hasAcceptRadioTarget) return

    const isAccepted = this.hasDecisionTarget ? this.decisionTarget.value === "approved" : this.acceptRadioTarget.checked
    const isUploadOnly = this.hasUploadOnlyRadioTarget && this.uploadOnlyRadioTarget.checked
    const isRejected = this.hasDecisionTarget ? !isAccepted : this.rejectRadioTarget.checked
    if (this.hasDecisionTarget) {
      setVisible(this.approveActionsTarget, isAccepted)
      setVisible(this.rejectActionsTarget, isRejected)
      this.approveActionsTarget.querySelector('[type="submit"]').disabled = !isAccepted
      this.rejectActionsTarget.querySelector('[type="submit"]').disabled = !isRejected
      this.rejectionReasonSelectTarget.disabled = !isRejected
    }

    const needsUpload = isAccepted || isUploadOnly
    setVisible(this.uploadSectionTarget, needsUpload)
    setVisible(this.rejectionSectionTarget, isRejected)

    if (this.hasFileInputTarget) {
      this.fileInputTarget.disabled = !needsUpload

      // Rejection must submit no file, including a pending upload reference.
      if (isRejected) {
        this.clearUpload()
      }
    }

    if (this.hasRejectionReasonSelectTarget) {
      const target = this.rejectionReasonSelectTarget;
      if (isRejected) {
        target.setAttribute('required', 'required');
      } else {
        target.removeAttribute('required');
      }
    }

    if (isRejected) {
      this.previewRejectionReason();
      this.updateReasonInputMode();
    } else {
      this._hideCustomReasonAndNotice();
    }
  }


  reject() {
    this.decisionTarget.value = "rejected"
    this.updateVisibility()
    this.rejectionReasonSelectTarget.focus()
  }

  approve() {
    this.decisionTarget.value = "approved"
    this.updateVisibility()
    this.fileInputTarget.focus()
  }

  resetDecision() {
    this.decisionTarget.form.reset()
    this.clearUpload()
    this.decisionTarget.value = "approved"
    this.updateVisibility()
  }

  clearUpload() {
    this.uploadSectionTarget.querySelector('[data-controller~="document-upload"]')
      ?.dispatchEvent(new CustomEvent("document-upload:clear"))
  }

  handleReasonSelectionChanged() {
    this.syncNoneProvidedCheckbox();
    this.previewRejectionReason();
    this.updateReasonInputMode();
  }

  syncNoneProvidedCheckbox() {
    if (!this.hasNoneProvidedCheckboxTarget || !this.hasRejectionReasonSelectTarget) return;

    this.noneProvidedCheckboxTarget.checked =
      this.hasRejectRadioTarget &&
      this.rejectRadioTarget.checked &&
      this.rejectionReasonSelectTarget.value === 'none_provided';
  }

  /**
   * data-reason-text supplies the text the review will store, from the database reason body. The applicant's
   * address is not known at intake, so a reason that states it shows a stand-in.
   */
  previewRejectionReason() {
    if (!this.hasReasonPreviewTarget || !this.hasRejectionReasonSelectTarget) return

    const selectTarget = this.rejectionReasonSelectTarget
    const previewTarget = this.reasonPreviewTarget
    const selectedOption = selectTarget.options[selectTarget.selectedIndex]
    const reasonText = selectedOption?.dataset.reasonText

    if (reasonText) {
      previewTarget.textContent = reasonText
      setVisible(previewTarget, true)
    } else {
      setVisible(previewTarget, false)
    }
  }

  updateReasonInputMode() {
    if (!this.hasRejectionReasonSelectTarget) return

    const isOther = this.rejectionReasonSelectTarget.value === 'other'

    if (this.hasLanguageNoticeTarget) {
      setVisible(this.languageNoticeTarget, isOther)
    }

    if (this.hasCustomReasonSectionTarget) {
      setVisible(this.customReasonSectionTarget, isOther)
    }
    if (this.hasCustomReasonFieldTarget) {
      this.customReasonFieldTarget.disabled = !isOther
      if (isOther) {
        this.customReasonFieldTarget.setAttribute('required', 'required')
      } else {
        this.customReasonFieldTarget.removeAttribute('required')
        this.customReasonFieldTarget.value = ''
      }
    }
  }

  _hideCustomReasonAndNotice() {
    if (this.hasLanguageNoticeTarget) {
      setVisible(this.languageNoticeTarget, false)
    }
    if (this.hasCustomReasonSectionTarget) {
      setVisible(this.customReasonSectionTarget, false)
    }
    if (this.hasCustomReasonFieldTarget) {
      this.customReasonFieldTarget.removeAttribute('required')
      this.customReasonFieldTarget.disabled = true
      this.customReasonFieldTarget.value = ''
    }
  }
}

export default DocumentProofHandlerController
