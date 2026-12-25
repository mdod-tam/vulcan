# frozen_string_literal: true

module EvaluatorSystemAssertions
  private

  def assert_single_action_error(id)
    action = id.delete_suffix('-errors').tr('-', '_')
    super(id, heading: I18n.t("evaluators.evaluations.forms.error_headings.#{action}"))
  end

  def fill_appointment(value)
    time = Time.zone.parse(value)
    find_field(type: 'date').set(time.to_date.iso8601)
    find_field('evaluation[appointment_time]').set(time.strftime('%-I:%M'))
    choose time.strftime('%p')
  end

  def assert_appointment(value)
    time = Time.zone.parse(value)
    assert_field 'evaluation[appointment_time]', with: time.strftime('%-I:%M')
    assert_equal time.to_date.iso8601, find_field(type: 'date').value
    assert_checked_field time.strftime('%p')
  end

  def replace_product_selection(attribute, product = nil)
    if attribute == 'products_tried_inputs'
      all("input[name^='evaluation[products_tried_inputs]'][type='checkbox']").each(&:uncheck)
      find("#trial-#{product.id}").check if product
    else
      choose 'Equipment from the MAT catalog'
      all("input[name='evaluation[#{attribute}][]'][type='checkbox']").each(&:uncheck)
      find("input[name='evaluation[#{attribute}][]'][value='#{product.id}']").check if product
    end
  end
end
