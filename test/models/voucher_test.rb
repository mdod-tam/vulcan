# frozen_string_literal: true

require 'test_helper'

class VoucherTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    ActionMailer::Base.deliveries.clear

    create_voucher_email_templates

    Current.user = create(:admin)
    constituent = create(:constituent, email: "unique_setup_#{Time.now.to_i}_#{rand(1000)}@example.com")
    @application = create(:application, user: constituent)
    @voucher = create(:voucher, application: @application)
    FeatureFlag.find_or_create_by(name: 'vouchers_enabled', enabled: true)
  end

  test 'valid voucher' do
    assert @voucher.valid?
  end

  test 'status audit failure rolls back the voucher update' do
    AuditEventService.stubs(:log).raises(RuntimeError, 'audit unavailable')
    assert_raises(RuntimeError) { @voucher.update!(status: :cancelled) }
    assert_equal 'active', @voucher.reload.status
  end

  test 'cancellation audit failure rolls back status and both required events' do
    original = AuditEventService.method(:log)
    writer = lambda do |**attributes|
      raise 'cancellation audit unavailable' if attributes[:action] == 'voucher_cancelled'

      original.call(**attributes)
    end
    actor = create(:admin)
    assert_no_difference('Event.count') do
      AuditEventService.stub(:log, writer) do
        assert_raises(RuntimeError) { @voucher.cancel!(actor: actor) }
      end
    end
    assert_equal 'active', @voucher.reload.status
    assert_nil @voucher.notes
    assert @voucher.cancel!(actor: actor)
    assert_equal actor, @voucher.events.find_by!(action: 'voucher_cancelled').user
    assert_equal actor, @voucher.events.find_by!(action: 'status_changed_to_cancelled').user
  end

  test 'voucher deletion cannot erase its audit history' do
    @voucher.update!(status: :cancelled)
    assert_no_difference ['Voucher.count', 'Event.count'] do
      assert_not @voucher.destroy
    end
    assert @voucher.reload.events.exists?
  end

  test 'requires application' do
    @voucher.application = nil
    assert_not @voucher.valid?
    assert_includes @voucher.errors[:application], 'must exist'
  end

  test 'requires code' do
    @voucher.code = nil
    assert_not @voucher.valid?
    assert_includes @voucher.errors[:code], "can't be blank"
  end

  test 'requires unique code' do
    constituent = create(:constituent, email: "unique_dupe_check_#{Time.now.to_i}@example.com")
    application = create(:application, user: constituent)

    duplicate = build(:voucher, code: @voucher.code, application: application)
    assert_not duplicate.valid?
    assert_includes duplicate.errors[:code], 'has already been taken'
  end

  test 'requires initial value' do
    @voucher.initial_value = nil
    assert_not @voucher.valid?
    assert_includes @voucher.errors[:initial_value], "can't be blank"
  end

  test 'requires non-negative initial value' do
    @voucher.initial_value = -100
    assert_not @voucher.valid?
    assert_includes @voucher.errors[:initial_value], 'must be greater than or equal to 0'
  end

  test 'requires remaining value' do
    @voucher.remaining_value = nil
    assert_not @voucher.valid?
    assert_includes @voucher.errors[:remaining_value], "can't be blank"
  end

  test 'requires non-negative remaining value' do
    @voucher.remaining_value = -50
    assert_not @voucher.valid?
    assert_includes @voucher.errors[:remaining_value], 'must be greater than or equal to 0'
  end

  test 'remaining value cannot exceed initial value' do
    @voucher.initial_value = 100
    @voucher.remaining_value = 150
    assert_not @voucher.valid?
    assert_includes @voucher.errors[:remaining_value], 'cannot exceed initial value'
  end

  test 'generates unique code on create' do
    voucher = build(:voucher, code: nil)
    assert voucher.save
    assert_match(/\A[A-Z0-9]{12}\z/, voucher.code)
  end

  test 'calculates initial values based on disabilities' do
    admin = create(:admin)
    Current.user = admin

    # Mock the log_change method to avoid User validation error
    Policy.any_instance.stubs(:log_change).returns(true)

    Policy.set('voucher_value_hearing_disability', 100)
    Policy.set('voucher_value_vision_disability', 200)
    Policy.set('voucher_value_mobility_disability', 300)
    Policy.set('voucher_value_speech_disability', 400)
    Policy.set('voucher_value_cognition_disability', 500)

    constituent = create(:constituent,
                         email: "unique_disability_test_#{Time.now.to_i}_#{rand(10_000)}@example.com",
                         hearing_disability: true,   # 100
                         vision_disability: true,    # 200
                         mobility_disability: false, # 0
                         speech_disability: false,   # 0
                         cognition_disability: false) # 0
    application = create(:application, user: constituent)

    voucher = build(:voucher, application: application, initial_value: nil, remaining_value: nil)
    assert voucher.save

    assert_equal 300, voucher.initial_value # 100 + 200
    assert_equal voucher.initial_value, voucher.remaining_value
    assert_not_nil voucher.issued_at
  end

  test 'a voucher created with its values given is still stamped with issued_at, so it can expire' do
    voucher = create(:voucher, issued_at: nil, initial_value: 100)

    assert_not_nil voucher.issued_at, 'a voucher without issued_at never expires'
    assert_in_delta Time.current, voucher.issued_at, 5.seconds
    assert_equal voucher.issued_at + Policy.voucher_validity_period, voucher.expiration_date
    assert_not voucher.expired?
    travel_to(voucher.expiration_date + 1.minute) { assert_predicate voucher, :expired? }
  end

  test 'an issued_at given on create is kept' do
    issued_at = 2.months.ago.change(usec: 0)

    given_values = create(:voucher, issued_at: issued_at)
    derived_values = create(:voucher, issued_at: issued_at, initial_value: nil, remaining_value: nil)

    assert_equal issued_at, given_values.issued_at
    assert_equal issued_at, derived_values.issued_at
  end

  test 'sends notification when assigned' do
    FeatureFlag.find_by!(name: 'vouchers_enabled').update!(enabled: true)
    constituent = create(:constituent, email: "unique_#{Time.now.to_i}@example.com")
    application = create(:application, :completed, :voucher_fulfillment, user: constituent)

    perform_enqueued_jobs do
      Vouchers::IssuanceService.new(application, actor: create(:admin)).call
    end

    assert_equal 1, ActionMailer::Base.deliveries.size
  end

  test 'creates event when assigned' do
    FeatureFlag.find_by!(name: 'vouchers_enabled').update!(enabled: true)
    constituent = create(:constituent, email: "unique_event_test_#{Time.now.to_i}_#{rand(1000)}@example.com")
    application = create(:application, :completed, :voucher_fulfillment, user: constituent)

    assert_difference -> { Event.where(action: 'voucher_assigned').count }, 1 do
      Vouchers::IssuanceService.new(application, actor: create(:admin)).call
    end

    event = Event.where(action: 'voucher_assigned').last
    assert_equal application.id, event.metadata['application_id']
    assert_not_nil event.metadata['voucher_id']
    assert_not event.metadata.key?('voucher_code')
    assert_not_nil event.metadata['initial_value']
    assert_not_nil event.metadata['issued_at']
    assert_equal 'manual', event.metadata['assignment_method']
    assert_not_nil event.metadata['timestamp']
  end

  test 'cancelled or no-show voucher evaluation does not block voucher assignment' do
    FeatureFlag.find_by!(name: 'vouchers_enabled').update!(enabled: true)

    %i[cancelled no_show].each do |evaluation_status|
      constituent = create(:constituent, email: "unique_voucher_eval_#{evaluation_status}_#{Time.now.to_i}_#{rand(1000)}@example.com")
      application = create(:application, :completed, :voucher_fulfillment, user: constituent)
      create(:evaluation, application: application, constituent: constituent, status: evaluation_status)

      assert application.can_create_voucher?

      assert_difference -> { application.vouchers.count }, 1 do
        assert_predicate Vouchers::IssuanceService.new(application, actor: create(:admin)).call, :success?
      end
    end
  end

  test 'can be redeemed when active' do
    @voucher.update!(status: :active)
    assert @voucher.can_redeem?(50)
  end

  test 'cannot be redeemed when not active' do
    @voucher.update!(status: :cancelled)
    assert_not @voucher.can_redeem?(50)
  end

  test 'cannot be redeemed for more than remaining value' do
    @voucher.update!(
      status: :active,
      remaining_value: 100
    )
    assert_not @voucher.can_redeem?(150)
  end

  test 'cannot be redeemed when expired' do
    @voucher.update!(
      status: :active,
      issued_at: 7.months.ago
    )
    assert_not @voucher.can_redeem?(50)
  end

  test 'successful redemption creates transaction and updates status' do
    vendor = create(:vendor, email: "unique_vendor_#{Time.now.to_i}@example.com")

    @voucher.update!(
      status: :active,
      initial_value: 100,
      remaining_value: 100
    )

    assert_difference -> { @voucher.transactions.count }, 1 do
      @voucher.redeem!(75, vendor)
    end

    assert_equal 25, @voucher.remaining_value
    assert_equal vendor, @voucher.vendor
    assert_not_nil @voucher.last_used_at
  end

  test 'full redemption marks voucher as redeemed' do
    vendor = create(:vendor, email: "unique_vendor_redeem_#{Time.now.to_i}@example.com")

    @voucher.update!(
      status: :active,
      initial_value: 100,
      remaining_value: 100
    )

    @voucher.redeem!(100, vendor)
    assert @voucher.voucher_redeemed?
  end

  test 'sends notification when redeemed' do
    vendor = create(:vendor, email: "unique_vendor_notify_#{Time.now.to_i}@example.com")

    @voucher.update!(
      status: :active,
      initial_value: 100,
      remaining_value: 100
    )

    perform_enqueued_jobs do
      @voucher.redeem!(100, vendor)
    end

    assert_equal 1, ActionMailer::Base.deliveries.size
  end

  test 'can be cancelled when issued' do
    # "issued" is not a voucher status, so this uses active.
    @voucher.update!(status: :active)
    assert @voucher.can_cancel?
  end

  test 'can be cancelled when active' do
    @voucher.update!(status: :active)
    assert @voucher.can_cancel?
  end

  test 'cannot be cancelled when redeemed' do
    @voucher.update!(status: :redeemed)
    assert_not @voucher.can_cancel?
  end

  test 'successful cancellation updates status and notes' do
    @voucher.update!(status: :active)
    freeze_time do
      @voucher.cancel!(actor: create(:admin))
      assert @voucher.voucher_cancelled?
      assert_includes @voucher.notes, "Cancelled at #{Time.current}"
    end
  end

  test 'cancelling a copy loaded before the voucher was redeemed leaves it redeemed' do
    stale = Voucher.find(@voucher.id)
    @voucher.update!(status: :redeemed, remaining_value: 0)

    assert_not stale.cancel!(actor: create(:admin))

    assert_predicate @voucher.reload, :voucher_redeemed?
    assert_nil @voucher.notes
  end

  test 'cancelling a copy loaded before the voucher expired leaves it expired' do
    stale = Voucher.find(@voucher.id)
    @voucher.update!(status: :expired)

    assert_not stale.cancel!(actor: create(:admin))

    assert_predicate @voucher.reload, :voucher_expired?
    assert_nil @voucher.notes
  end

  test 'cancellation appends to the notes saved since the voucher was loaded' do
    stale = Voucher.find(@voucher.id)
    @voucher.update!(notes: 'Saved first')

    assert stale.cancel!(actor: create(:admin))

    assert_match(/\ASaved first\nCancelled at /, @voucher.reload.notes)
  end

  test 'writing the expired status delivers no mail; the expiration processor sends the notice' do
    perform_enqueued_jobs do
      @voucher.update!(status: :expired)
    end

    assert_empty ActionMailer::Base.deliveries
  end

  private

  def create_voucher_email_templates
    # Create voucher_assigned template (no header/footer required)
    unless EmailTemplate.exists?(name: 'voucher_notifications_voucher_assigned', format: :text)
      EmailTemplate.create!(
        name: 'voucher_notifications_voucher_assigned',
        format: :text,
        subject: 'Your Voucher Has Been Assigned',
        body: "Dear {{ user_first_name }},\n\nYour voucher {{ voucher_code }} with value {{ initial_value_formatted }} has been assigned.\n\nExpires: {{ expiration_date_formatted }}\n\nValid for {{ validity_period_months }} months.\nMinimum redemption: {{ minimum_redemption_amount_formatted }}",
        description: 'Sent when a voucher is assigned to a constituent.'
      )
    end

    # Create voucher_expired template (requires header/footer)
    unless EmailTemplate.exists?(name: 'voucher_notifications_voucher_expired', format: :text)
      EmailTemplate.create!(
        name: 'voucher_notifications_voucher_expired',
        format: :text,
        subject: 'Your Voucher Has Expired',
        body: "{{ header_text }}\n\nDear {{ user_first_name }},\n\nYour voucher {{ voucher_code }} has expired.\n\nInitial Value: {{ initial_value_formatted }}\nUnused Value: {{ unused_value_formatted }}\nExpiration Date: {{ expiration_date_formatted }}\n\n{{ footer_text }}",
        description: 'Sent when a voucher expires.'
      )
    end

    # Create voucher_redeemed template (no header/footer required)
    return if EmailTemplate.exists?(name: 'voucher_notifications_voucher_redeemed', format: :text)

    EmailTemplate.create!(
      name: 'voucher_notifications_voucher_redeemed',
      format: :text,
      subject: 'Voucher Successfully Redeemed',
      body: "Dear {{ vendor_business_name }},\n\nVoucher {{ voucher_code }} has been redeemed by {{ user_first_name }}.\n\nTransaction Date: {{ transaction_date_formatted }}\nAmount: {{ transaction_amount_formatted }}\nReference: {{ transaction_reference_number }}\nExpiration Date: {{ expiration_date_formatted }}\nRemaining Balance: {{ remaining_balance_formatted }}\n\n{{ remaining_value_message_text }}\n{{ fully_redeemed_message_text }}",
      description: 'Sent when a voucher is redeemed.'
    )
  end
end
