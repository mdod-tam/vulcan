# frozen_string_literal: true

# Resolves attribution for unauthenticated security/rate-limit audits.
# Never creates or promotes privileged users from public requests, and never
# substitutes a real human admin when the configured system audit actor is absent.
module PublicAuditActor
  SYSTEM_AUDIT_EMAIL = 'system@mdmat.org'
  PUBLIC_AUDIT_ACTOR_METADATA = 'public_unauthenticated'
  ALERT_KEY = 'public_audit_failure'

  module_function

  def system_audit_actor
    User.admins.find_by(email: SYSTEM_AUDIT_EMAIL)
  end

  # The system actor for a routine audit record, or nil after reporting that it is missing.
  # Recording an event never creates or promotes an account.
  def system_audit_actor_or_report(purpose)
    actor = system_audit_actor
    return actor if actor

    report_failure('system_audit_actor_missing', purpose)
  end

  class MissingSystemActor < StandardError; end

  # Mandatory domain audits must roll back their writer if attribution is unavailable.
  def system_audit_actor!
    system_audit_actor_or_report('required audit') || raise(MissingSystemActor, 'A configured system audit actor is required')
  end

  def log_audit(action:, auditable: nil, metadata: {})
    actor = system_audit_actor_or_report(action)
    return unless actor

    # A failed optional insert must not leave its caller's PostgreSQL transaction aborted.
    Event.transaction(requires_new: true) do
      AuditEventService.log(
        action: action,
        actor: actor,
        auditable: auditable,
        metadata: metadata.reverse_merge(public_audit_actor: PUBLIC_AUDIT_ACTOR_METADATA)
      )
    end
  rescue StandardError => e
    report_write_failure(action, e)
  end

  def report_write_failure(action, error)
    report_failure('public_audit_write_failed', action, error)
  end

  def recent_failure?
    Rails.cache.read(ALERT_KEY) == true
  end

  # An ordinary notification needs the very actor that may be missing. Keep one shared warning
  # and an independent log signal, including when a mandatory audit rolls its transaction back.
  def report_failure(reason, purpose, error = nil)
    details = { purpose: purpose, error_class: error&.class&.name }.compact
    Rails.logger.error(details.merge(event: ALERT_KEY, reason: reason).to_json)
    ActiveSupport::Notifications.instrument(reason, details)
    Rails.cache.write(ALERT_KEY, true, expires_in: 1.hour)
    nil
  rescue StandardError => e
    Rails.logger.error("Public audit alert unavailable (#{e.class})")
    nil
  end
  private_class_method :report_failure
end
