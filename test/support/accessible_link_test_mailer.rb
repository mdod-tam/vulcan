# frozen_string_literal: true

class AccessibleLinkTestMailer < ApplicationMailer
  def labelled_link
    vars = params.fetch(:variables, {})
    template = params[:template] || EmailTemplate.new(
      name: 'accessible_link_test', subject: 'Accessible link test', body: params[:body],
      format: :text, locale: 'en', enabled: true, variables: { 'required' => [], 'optional' => vars.keys.map(&:to_s) }
    )
    send_email('recipient@example.test', template, vars)
  end
end
