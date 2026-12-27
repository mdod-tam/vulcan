import { application } from "./application"

// Admin Controllers
import RoleSelectController from "./admin/role_select_controller"
import AdminUserSearchController from "./admin/user_search_controller"
import ProtectedVariablesController from "./admin/protected_variables_controller"
import EmailPreviewController from "./admin/email_preview_controller"
import NoteVisibilityController from "./admin/note_visibility_controller"
import AutosubmitController from "./admin/autosubmit_controller"
import ProductClassificationController from "./admin/product_classification_controller"
import ProductResourceController from "./admin/product_resource_controller"
import EquipmentSelectionController from "./admin/equipment_selection_controller"
import StockPurchaseController from "./admin/stock_purchase_controller"

// Auth Controllers
import AddCredentialController from "./auth/add_credential_controller"
import CredentialAuthenticatorController from "./auth/credential_authenticator_controller"
import SessionActivityController from "./auth/session_activity_controller"
import ReauthenticationController from "./auth/reauthentication_controller"
import AppCodeController from "./auth/app_code_controller"
import RegistrationResendController from "./auth/registration_resend_controller"

// Chart Controllers
import ChartController from "./charts/chart_controller"
import ChartToggleController from "./charts/toggle_controller"

// Form Controllers
import ApplicationFormController from "./forms/application_form_controller"
import EquipmentAddressController from "./forms/equipment_address_controller"
import AutosaveController from "./forms/autosave_controller"
import DeliveryPreferenceController from "./forms/delivery_preference_controller"
import OptionalPhoneTypeController from "./forms/optional_phone_type_controller"
import ContactFeedbackController from "./forms/contact_feedback_controller"
import CurrencyFormatterController from "./forms/currency_formatter_controller"
import DateRangeController from "./forms/date_range_controller"
import DependentFieldsController from "./forms/dependent_fields_controller"
import IncomeValidationController from "./forms/income_validation_controller"
import FinalSubmitGateController from "./forms/final_submit_gate_controller"
import PaperApplicationController from "./forms/paper_application_controller"
import RejectionFormController from "./forms/rejection_form_controller"
import TrainingDurationConfirmationController from "./forms/training_duration_confirmation_controller"
import TrainingOutcomeController from "./forms/training_outcome_controller"
import TrainingVisitController from "./forms/training_visit_controller"
import TrainingEquipmentController from "./forms/training_equipment_controller"
import VoucherRedemptionController from "./forms/voucher_redemption_controller"

// Review Controllers
import ReportProviderController from "./forms/report_provider_controller"
import RecommendationOutcomeController from "./evaluators/recommendation_outcome_controller"
import W9ReviewController from "./reviews/w9_review_controller"

// UI Controllers
import AccessibilityAnnouncerController from "./ui/accessibility_announcer_controller"
import ApplicationModalController from "./ui/application_modal_controller"
import PrintReleaseController from "./ui/print_release_controller"
import ErrorSummaryController from "./ui/error_summary_controller"
import MobileMenuController from "./ui/mobile_menu_controller"
import ModalController from "./ui/modal_controller"
import DocumentUploadController from "./ui/document_upload_controller"
import VisibilityController from "./ui/visibility_controller"
import StreamReadyController from "./ui/stream_ready_controller"

// User Controllers
import AdultPickerController from "./users/adult_picker_controller"
import ApplicantTypeController from "./users/applicant_type_controller"
import DocumentProofHandlerController from "./users/document_proof_handler_controller"
import GuardianPickerController from "./users/guardian_picker_controller"

// Admin Controllers
application.register("role-select", RoleSelectController)
application.register("admin-user-search", AdminUserSearchController)
application.register("protected-variables", ProtectedVariablesController)
application.register("email-preview", EmailPreviewController)
application.register("note-visibility", NoteVisibilityController)
application.register("autosubmit", AutosubmitController)
application.register("equipment-selection", EquipmentSelectionController)
application.register("stock-purchase", StockPurchaseController)
application.register("product-classification", ProductClassificationController)
application.register("product-resource", ProductResourceController)

// Auth Controllers
application.register("add-credential", AddCredentialController)
application.register("credential-authenticator", CredentialAuthenticatorController)
application.register("session-activity", SessionActivityController)
application.register("reauthentication", ReauthenticationController)
application.register("app-code", AppCodeController)
application.register("registration-resend", RegistrationResendController)

// Chart Controllers
application.register("chart", ChartController)
application.register("chart-toggle", ChartToggleController)

// Form Controllers
application.register("application-form", ApplicationFormController)
application.register("autosave", AutosaveController)
application.register("delivery-preference", DeliveryPreferenceController)
application.register("optional-phone-type", OptionalPhoneTypeController)
application.register("contact-feedback", ContactFeedbackController)
application.register("currency-formatter", CurrencyFormatterController)
application.register("date-range", DateRangeController)
application.register("dependent-fields", DependentFieldsController)
application.register("equipment-address", EquipmentAddressController)
application.register("income-validation", IncomeValidationController)
application.register("final-submit-gate", FinalSubmitGateController)
application.register("paper-application", PaperApplicationController)
application.register("rejection-form", RejectionFormController)
application.register("training-duration-confirmation", TrainingDurationConfirmationController)
application.register("training-outcome", TrainingOutcomeController)
application.register("training-visit", TrainingVisitController)
application.register("training-equipment", TrainingEquipmentController)
application.register("voucher-redemption", VoucherRedemptionController)

// Review Controllers
application.register("report-provider", ReportProviderController)
application.register("recommendation-outcome", RecommendationOutcomeController)
application.register("w9-review", W9ReviewController)

// UI Controllers
application.register("accessibility-announcer", AccessibilityAnnouncerController)
application.register("application-modal", ApplicationModalController)
application.register("print-release", PrintReleaseController)
application.register("error-summary", ErrorSummaryController)
application.register("mobile-menu", MobileMenuController)
application.register("modal", ModalController)
application.register("document-upload", DocumentUploadController)
application.register("visibility", VisibilityController)
application.register("stream-ready", StreamReadyController)

// User Controllers
application.register("adult-picker", AdultPickerController)
application.register("applicant-type", ApplicantTypeController)
application.register("document-proof-handler", DocumentProofHandlerController)
application.register("guardian-picker", GuardianPickerController)

import StockReceiptController from "./admin/stock_receipt_controller"
application.register("stock-receipt", StockReceiptController)
