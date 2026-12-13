# frozen_string_literal: true

require 'test_helper'

module Admin
  class TrainerBillingTermsControllerTest < ActionDispatch::IntegrationTest
    test 'admin creates dated terms and a trainer cannot read or change them' do
      admin = create(:admin)
      trainer = create(:trainer)
      path = admin_user_trainer_billing_terms_path(trainer)
      attributes = { effective_on: Date.current, billing_method: 'hourly_with_mileage', labor_rate: '134.12' }
      sign_in_as(admin, bypass_mfa_enrollment: true)

      assert_difference 'TrainerBillingTerm.count' do
        post path, params: { trainer_billing_term: attributes }
      end
      assert_redirected_to path
      term = TrainerBillingTerm.find_by!(trainer:)
      follow_redirect!
      assert_select "input[name='trainer_billing_term[labor_rate]'][value='134.12']"
      assert Event.exists?(auditable: term, user: admin, action: 'trainer_billing_terms_saved')

      reset!
      sign_in_as(trainer, bypass_mfa_enrollment: true)
      get path
      assert_redirected_to root_path
      assert_no_match(/134\.12/, response.body)
      patch admin_user_trainer_billing_term_path(trainer, term),
            params: { trainer_billing_term: attributes.merge(labor_rate: '500', lock_version: term.lock_version) }
      assert_redirected_to root_path
      assert_equal BigDecimal('134.12'), term.reload.labor_rate
    end

    test 'billing term errors and staff mileage guidance are described by their controls' do
      sign_in_as(create(:admin), bypass_mfa_enrollment: true)
      trainer = create(:trainer)

      post admin_user_trainer_billing_terms_path(trainer), params: {
        trainer_billing_term: { effective_on: Date.current, billing_method: 'fixed_visit', labor_rate: '125',
                                travel_hourly_rate: '25', staff_mileage: '1' }
      }

      assert_response :unprocessable_content
      %w[travel_hourly_rate staff_mileage].each do |field|
        input = assert_select("input[name='trainer_billing_term[#{field}]'][aria-invalid='true']", count: 1).first
        descriptions = input['aria-describedby'].split
        assert_equal 2, descriptions.size
        descriptions.each { |id| assert_select "p[id='#{id}']", count: 1 }
      end
      assert_select 'p', text: 'Use this option with the Staff billing method.'
    end
  end
end
