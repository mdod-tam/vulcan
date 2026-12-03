# frozen_string_literal: true

require 'test_helper'

class UserTest < ActiveSupport::TestCase
  setup do
    ensure_system_audit_actor!
    # Keep explicit contact values unique across repeated runs.
    @test_run_id = SecureRandom.hex(4)
  end

  test 'admins scope works as expected' do
    scope_sql = User.admins.to_sql
    assert_match(/WHERE.+"users"\."type" = 'Users::Administrator'/, scope_sql)
  end

  test 'system audit account identity uses the normalized reserved address across roles' do
    existing_constituent = create(:constituent)

    reserved_email = " #{PublicAuditActor::SYSTEM_AUDIT_EMAIL.upcase} "

    assert_predicate build(:admin, email: reserved_email), :system_audit_account?
    assert_predicate build(:constituent, email: reserved_email), :system_audit_account?
    assert_not_predicate existing_constituent, :system_audit_account?
    assert_not User.system_audit_email?(nil)
  end

  test 'deletion preserves both the actor and subject of audit history' do
    existing_constituent = create(:constituent)

    actor = create(:admin)
    Event.where(auditable_type: 'User', auditable_id: [actor.id, existing_constituent.id]).delete_all
    event = AuditEventService.log(actor: actor, action: 'user_history', auditable: existing_constituent)

    [actor, existing_constituent].each do |user|
      assert_no_difference ['User.count', 'Event.count'] do
        assert_not user.destroy
      end
      assert User.exists?(user.id)
    end

    assert_equal actor.id, event.reload.user_id
    assert_equal existing_constituent.id, event.auditable_id
  end

  test 'deletion preserves received notification history' do
    existing_constituent = create(:constituent)
    another_guardian = create(:constituent)

    Event.where(auditable: existing_constituent).delete_all
    assert_empty existing_constituent.events
    notification = Notification.create!(recipient: existing_constituent, action: 'retained_notice', notifiable: another_guardian)

    assert_no_difference ['User.count', 'Notification.count'] do
      assert_not existing_constituent.destroy
    end

    assert_equal existing_constituent.id, notification.reload.recipient_id
  end

  test 'constituent deletion preserves their applications' do
    existing_constituent = create(:constituent)

    Event.where(auditable: existing_constituent).delete_all
    assert_empty existing_constituent.events
    application = create(:application, user: existing_constituent)

    assert_no_difference ['User.count', 'Application.count'] do
      assert_not existing_constituent.destroy
    end

    assert_equal existing_constituent.id, application.reload.user_id
  end

  test 'deactivation rechecks the administrators current account status' do
    existing_constituent = create(:constituent)

    actor = create(:admin)
    stale_actor = User.find(actor.id)
    actor.update!(status: :inactive)

    assert_no_difference 'Event.count' do
      assert_raises(ActiveRecord::RecordInvalid) { existing_constituent.deactivate!(actor: stale_actor) }
    end

    assert existing_constituent.reload.active?
  end

  test 'should not save constituent with duplicate email' do
    existing_constituent = create(:constituent)

    constituent = build(:constituent, email: existing_constituent.email)
    assert_not constituent.save, 'Saved constituent with duplicate email'
    assert_includes constituent.errors[:email], 'has already been taken'
  end

  test 'should save constituent with unique email' do
    constituent = build(:constituent, email: "another.constituent.#{SecureRandom.hex(4)}@example.com")
    assert_predicate constituent, :deliver_via_email?
    assert constituent.save, "Did not save constituent with unique email: #{constituent.errors.full_messages.join(', ')}"
    assert_equal 'email', constituent.reload.communication_preference
  end

  test 'should not save constituent with duplicate phone number' do
    existing_constituent = create(:constituent)

    constituent = build(:constituent, phone: existing_constituent.phone)
    assert_not constituent.save, 'Saved constituent with duplicate phone number'
    assert_includes constituent.errors[:phone], 'has already been taken'
  end

  test 'should save constituent with unique phone number' do
    valid_phone = "555-333-#{rand(1000..9999)}"
    constituent = build(:constituent, phone: valid_phone)
    assert constituent.save, "Did not save constituent with unique phone number: #{constituent.errors.full_messages.join(', ')}"
  end

  test 'should save multiple constituents with blank phone numbers' do
    create(:constituent, phone: nil)
    constituent2 = build(:constituent, phone: '')
    assert constituent2.save, "Did not save second constituent with blank phone number: #{constituent2.errors.full_messages.join(', ')}"
  end

  test 'phone number formatting runs before validation' do
    existing_constituent = create(:constituent)

    unformatted_phone = existing_constituent.phone.gsub('-', '.')
    constituent = build(:constituent, phone: unformatted_phone)

    assert_not constituent.save, 'Saved constituent with unformatted but duplicate phone number'
    assert_includes constituent.errors[:phone], 'has already been taken', 'Phone formatting did not run before uniqueness validation'
    assert_equal existing_constituent.phone, constituent.phone, 'Phone number was not formatted correctly'
  end

  # --- Guardian/Dependent Relationship Tests ---

  test 'a user can have many dependents' do
    guardian_user = create(:constituent)
    dependent_user1 = create(:constituent)
    dependent_user2 = create(:constituent)

    GuardianRelationship.create!(guardian_user: guardian_user, dependent_user: dependent_user1, relationship_type: 'Parent')
    GuardianRelationship.create!(guardian_user: guardian_user, dependent_user: dependent_user2, relationship_type: 'Parent')

    assert_equal [dependent_user1.id, dependent_user2.id].sort, guardian_user.dependents.map(&:id).sort
  end

  test 'a user can have many guardians' do
    guardian_user = create(:constituent)
    dependent_user1 = create(:constituent)
    another_guardian = create(:constituent)

    GuardianRelationship.create!(guardian_user: guardian_user, dependent_user: dependent_user1, relationship_type: 'Parent')
    GuardianRelationship.create!(guardian_user: another_guardian, dependent_user: dependent_user1, relationship_type: 'Legal Guardian')

    assert_equal [guardian_user.id, another_guardian.id].sort, dependent_user1.guardians.map(&:id).sort
  end

  test 'guardian? returns true if user has dependents' do
    guardian_user = create(:constituent)
    dependent_user1 = create(:constituent)

    GuardianRelationship.create!(guardian_user: guardian_user, dependent_user: dependent_user1, relationship_type: 'Parent')
    assert(guardian_user.guardian?)
  end

  test 'guardian? returns false if user has no dependents' do
    dependent_user1 = create(:constituent)

    assert_empty dependent_user1.dependents
    assert_not(dependent_user1.guardian?)
  end

  test 'dependent? returns true if user has guardians' do
    guardian_user = create(:constituent)
    dependent_user1 = create(:constituent)

    GuardianRelationship.create!(guardian_user: guardian_user, dependent_user: dependent_user1, relationship_type: 'Parent')
    assert(dependent_user1.dependent?)
  end

  test 'dependent? returns false if user has no guardians' do
    guardian_user = create(:constituent)

    assert_empty guardian_user.guardians
    assert_not(guardian_user.dependent?)
  end

  test 'deletion preserves a guardians audit history and dependent relationships' do
    guardian_user = create(:constituent)
    dependent_user1 = create(:constituent)

    relationship = GuardianRelationship.create!(guardian_user: guardian_user, dependent_user: dependent_user1, relationship_type: 'Parent')

    assert_no_difference ['GuardianRelationship.count', 'User.count', 'Event.count'] do
      assert_not guardian_user.destroy
    end

    assert_equal guardian_user.id, relationship.reload.guardian_id
    assert guardian_user.errors.any?
  end

  test 'deletion preserves a dependents audit history and guardian relationships' do
    guardian_user = create(:constituent)
    dependent_user1 = create(:constituent)

    relationship = GuardianRelationship.create!(guardian_user: guardian_user, dependent_user: dependent_user1, relationship_type: 'Parent')

    assert_no_difference ['GuardianRelationship.count', 'User.count', 'Event.count'] do
      assert_not dependent_user1.destroy
    end

    assert_equal dependent_user1.id, relationship.reload.dependent_id
    assert dependent_user1.errors.any?
  end

  # --- Authorization Method Tests ---

  test 'editable_by_guardian scope returns only dependents of the specified guardian' do
    guardian_user = create(:constituent)
    dependent_user1 = create(:constituent)
    dependent_user2 = create(:constituent)
    another_guardian = create(:constituent)

    GuardianRelationship.create!(guardian_user: guardian_user, dependent_user: dependent_user1, relationship_type: 'Parent')
    GuardianRelationship.create!(guardian_user: guardian_user, dependent_user: dependent_user2, relationship_type: 'Parent')
    GuardianRelationship.create!(guardian_user: another_guardian, dependent_user: dependent_user1, relationship_type: 'Legal Guardian')

    assert_equal [dependent_user1.id, dependent_user2.id].sort,
                 User.editable_by_guardian(guardian_user).map(&:id).sort
    assert_equal [dependent_user1.id], User.editable_by_guardian(another_guardian).map(&:id)
  end

  # --- Profile Change Audit Logging Tests ---

  test 'logs profile update when user updates their own profile' do
    existing_constituent = create(:constituent, email: "unique.constituent.#{@test_run_id}@example.com")

    Current.user = existing_constituent

    original_first_name = existing_constituent.first_name

    assert_difference('Event.count', 1) do
      existing_constituent.update!(first_name: 'Updated Name', email: 'updated@example.com')
    end

    event = Event.last
    assert_equal 'profile_updated', event.action
    assert_equal existing_constituent.id, event.user_id
    assert_equal existing_constituent.id, event.metadata['user_id']
    assert_equal existing_constituent.id, event.metadata['updated_by']

    changes = event.field_changes
    assert_equal 'U*** N***', changes['first_name']['new']
    assert_equal "#{original_first_name.first}***", changes['first_name']['old']
    assert_equal 'u***@e***.com', changes['email']['new']
    assert_equal 'u***@e***.com', changes['email']['old']
  end

  test 'background profile changes name the system actor and require its presence' do
    existing_constituent = create(:constituent)

    Current.user = nil
    actor = ensure_system_audit_actor!
    existing_constituent.update!(first_name: 'Background Update')
    event = Event.where(auditable: existing_constituent).order(:id).last
    assert_equal actor, event.user
    assert_equal 'profile_updated_by_system', event.action
    PublicAuditActor.stub(:system_audit_actor, nil) do
      assert_raises(PublicAuditActor::MissingSystemActor) { existing_constituent.update!(first_name: 'Unrecorded') }
    end
    assert_equal 'Background Update', existing_constituent.reload.first_name
  end

  test 'logs profile update when guardian updates dependent profile' do
    guardian_user = create(:constituent)
    dependent_user1 = create(:constituent)

    Current.user = guardian_user
    unique_phone = "555-#{rand(100..999)}-#{rand(1000..9999)}"

    assert_difference('Event.count', 1) do
      dependent_user1.update!(first_name: 'Updated Dependent', phone: unique_phone)
    end

    event = Event.last
    assert_equal 'profile_updated_by_guardian', event.action
    assert_equal guardian_user.id, event.user_id # Actor is the guardian
    assert_equal dependent_user1.id, event.metadata['user_id'] # Target is the dependent
    assert_equal guardian_user.id, event.metadata['updated_by']

    changes = event.field_changes
    assert_equal 'U*** D***', changes['first_name']['new']
    assert_equal "***-***-#{unique_phone.last(4)}", changes['phone']['new']
  end

  test 'does not log event when no profile fields change' do
    existing_constituent = create(:constituent)

    assert_no_difference('Event.count') do
      existing_constituent.update!(status: :suspended)
    end
  end

  test 'does not log event when profile fields change but no actual changes occur' do
    existing_constituent = create(:constituent)

    assert_no_difference('Event.count') do
      existing_constituent.update!(
        first_name: existing_constituent.first_name,
        email: existing_constituent.email
      )
    end
  end

  test 'logs multiple field changes in single event' do
    existing_constituent = create(:constituent)

    Current.user = nil

    unique_phone = "555-#{rand(100..999)}-#{rand(1000..9999)}"
    unique_email = "newemail.#{SecureRandom.hex(4)}@example.com"

    assert_difference('Event.count', 1) do
      existing_constituent.update!(
        first_name: 'New First',
        last_name: 'New Last',
        email: unique_email,
        phone: unique_phone,
        physical_address_1: '123 New Street',
        city: 'New City',
        state: 'NY',
        zip_code: '12345'
      )
    end

    event = Event.last
    changes = event.field_changes

    assert_equal 'N*** F***', changes['first_name']['new']
    assert_equal 'N*** L***', changes['last_name']['new']
    assert_equal 'n***@e***.com', changes['email']['new']
    assert_equal "***-***-#{unique_phone.last(4)}", changes['phone']['new']
    assert_equal '[withheld]', changes['physical_address_1']['new']
    assert_equal '[withheld]', changes['city']['new']
    assert_equal 'NY', changes['state']['new']
    assert_equal '[withheld]', changes['zip_code']['new']
  end

  test 'saved_changes_to_profile_fields? returns true when profile fields change' do
    existing_constituent = create(:constituent)

    existing_constituent.first_name = 'Changed Name'
    existing_constituent.save!

    assert existing_constituent.send(:saved_changes_to_profile_fields?)
  end

  test 'saved_changes_to_profile_fields? returns false when no profile fields change' do
    existing_constituent = create(:constituent)

    existing_constituent.status = :suspended
    existing_constituent.save!

    assert_not existing_constituent.send(:saved_changes_to_profile_fields?)
  end

  test 'profile change event includes timestamp' do
    existing_constituent = create(:constituent)

    Current.user = nil

    freeze_time do
      existing_constituent.update!(first_name: 'Timestamped Update')

      event = Event.last
      assert_equal Time.current.iso8601, event.metadata['timestamp']
    end
  end

  test 'handles nil values in profile changes' do
    existing_constituent = create(:constituent)

    unique_phone = "555-#{rand(100..999)}-#{rand(1000..9999)}"
    existing_constituent.update!(phone: unique_phone)

    Current.user = nil
    assert_difference('Event.count', 1) do
      existing_constituent.update!(phone: nil)
    end

    event = Event.last
    changes = event.field_changes
    assert_equal "***-***-#{unique_phone.last(4)}", changes['phone']['old']
    assert_nil changes['phone']['new']
  end

  test 'handles blank to value changes' do
    user = create(:constituent, physical_address_1: nil)

    Current.user = nil
    assert_difference('Event.count', 1) do
      user.update!(physical_address_1: '123 Main St')
    end

    event = Event.last
    changes = event.field_changes
    assert_nil changes['physical_address_1']['old']
    assert_equal '[withheld]', changes['physical_address_1']['new']
  end

  test 'paper_intake contact helpers treat guardian-routed synthetic primary contact as no owned email' do
    guardian = create(:constituent, email: "guardian-#{@test_run_id}@example.com")
    dependent = create(:constituent,
                       email: "dependent-#{SecureRandom.uuid}@system.matvulcan.local",
                       dependent_email: guardian.email,
                       phone: '000-000-0001',
                       dependent_phone: guardian.phone)
    create(:guardian_relationship, guardian_user: guardian, dependent_user: dependent)

    assert dependent.paper_intake_uses_guardian_email?
    assert dependent.paper_intake_uses_guardian_phone?
    assert_nil dependent.paper_intake_own_email
    assert_nil dependent.paper_intake_own_phone

    email_contact = dependent.dependent_email_contact(contact_guardian: guardian)
    phone_contact = dependent.dependent_phone_contact(contact_guardian: guardian)
    assert_equal [guardian, :guardian, guardian.email],
                 [email_contact.owner, email_contact.source, email_contact.value]
    assert_equal [guardian, :guardian, guardian.phone],
                 [phone_contact.owner, phone_contact.source, phone_contact.value]
  end

  test 'paper_intake contact helpers expose dependent-owned contact when present' do
    guardian = create(:constituent, email: "guardian-own-#{@test_run_id}@example.com")
    own_email = "dependent-owned-#{@test_run_id}@example.com"
    own_phone = "777-888-#{4000 + (@test_run_id.to_i(16) % 6000)}"
    dependent = create(:constituent,
                       email: "dependent-#{SecureRandom.uuid}@system.matvulcan.local",
                       dependent_email: own_email,
                       phone: '000-000-0002',
                       dependent_phone: own_phone)
    create(:guardian_relationship, guardian_user: guardian, dependent_user: dependent)

    assert_not dependent.paper_intake_uses_guardian_email?
    assert_not dependent.paper_intake_uses_guardian_phone?
    assert_equal own_email, dependent.paper_intake_own_email
    assert_equal own_phone, dependent.paper_intake_own_phone

    email_contact = dependent.dependent_email_contact(contact_guardian: guardian)
    phone_contact = dependent.dependent_phone_contact(contact_guardian: guardian)
    assert_equal [dependent, :dependent_contact, own_email],
                 [email_contact.owner, email_contact.source, email_contact.value]
    assert_equal [dependent, :dependent_contact, own_phone],
                 [phone_contact.owner, phone_contact.source, phone_contact.value]
  end

  test 'dependent contact policy preserves explicit context fallbacks for legacy rows without snapshots' do
    guardian_user = create(:constituent)

    dependent = create(:constituent, dependent_email: nil, dependent_phone: nil)
    create(:guardian_relationship, guardian_user: guardian_user, dependent_user: dependent)

    email_contact = dependent.dependent_email_contact(contact_guardian: guardian_user)
    phone_contact = dependent.dependent_phone_contact(contact_guardian: guardian_user)

    assert_equal [guardian_user, :guardian, guardian_user.email],
                 [email_contact.owner, email_contact.source, email_contact.value]
    assert_equal [dependent, :constituent, dependent.phone],
                 [phone_contact.owner, phone_contact.source, phone_contact.value]
    assert_equal guardian_user.email, dependent.effective_email
    assert_equal dependent.email, dependent.paper_intake_own_email(guardian: guardian_user)
    assert_equal dependent.phone, dependent.paper_intake_own_phone(guardian: guardian_user)
    assert_equal dependent.phone, dependent.effective_phone
  end

  test 'dependent contact policy checks every guardian when scope is omitted' do
    guardian_user = create(:constituent)
    another_guardian = create(:constituent)

    another_guardian.update!(phone_type: 'text', locale: 'es')
    dependent = create(:constituent,
                       dependent_email: another_guardian.email,
                       dependent_phone: another_guardian.phone,
                       phone_type: 'voice',
                       locale: 'en')
    create(:guardian_relationship, guardian_user: guardian_user, dependent_user: dependent)
    create(:guardian_relationship, guardian_user: another_guardian, dependent_user: dependent)

    email_contact = dependent.dependent_email_contact(contact_guardian: guardian_user)
    phone_contact = dependent.dependent_phone_contact(contact_guardian: guardian_user)

    assert_equal [dependent, :constituent, dependent.email],
                 [email_contact.owner, email_contact.source, email_contact.value]
    assert_equal [dependent, :constituent, dependent.phone],
                 [phone_contact.owner, phone_contact.source, phone_contact.value]
    assert_equal guardian_user, dependent.guardian_for_contact
    assert_equal dependent.email, dependent.effective_email
    assert_equal dependent.phone, dependent.effective_phone
    assert_equal 'voice', dependent.effective_phone_type
    assert_equal 'en', dependent.effective_locale
    assert_equal dependent.email, dependent.paper_intake_own_email(guardian: guardian_user)
    assert_equal dependent.phone, dependent.paper_intake_own_phone(guardian: guardian_user)
  end

  teardown do
    Current.user = nil
  end

  test 'system_user rechecks the configured account on each lookup' do
    system = ensure_system_audit_actor!
    assert_equal system, User.system_user

    Current.user = system
    system.update!(email: 'former-system@example.test')

    assert_no_difference('User.count') { assert_nil User.system_user }
  end
end
