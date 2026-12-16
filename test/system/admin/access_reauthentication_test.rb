# frozen_string_literal: true

require 'application_system_test_case'

module Admin
  class AccessReauthenticationTest < ApplicationSystemTestCase
    test 'a stale administrator must reauthenticate and explicitly confirm a promotion' do
      target = create(:evaluator)
      totp = sign_in_admin_with_totp(create(:admin))
      install_stimulus_error_reporting
      visit admin_users_path(q: target.email)

      travel 6.minutes do
        select 'Users::Administrator', from: "role_#{target.id}"
        assert_selector '#reauthentication-title'
        assert_equal 'Users::Evaluator', User.find(target.id).type
        fill_in 'Current password', with: 'password1234'
        find('button[data-verification-method=totp]').click
        fill_in 'Verification code', with: totp.now
        click_button 'Confirm and continue'

        within 'dialog[open]' do
          assert_text 'Review access change'
          assert_text target.full_name
          assert_text 'from Evaluator to Administrator'
          assert_equal 'Users::Evaluator', User.find(target.id).type
          take_screenshot('admin-access-review', html: true)
          click_button 'Confirm change'
        end
        assert_no_selector 'dialog[open]'
        assert_predicate User.find(target.id), :admin?
      end
    end
  end
end
