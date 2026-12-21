# frozen_string_literal: true

FactoryBot.define do
  factory :email_template do
    sequence(:name) { |n| "template_#{n}" }
    subject { 'Default Subject for {{ name }}' }
    body { 'Default body for {{ name }}.' }
    variables do
      {
        'required' => ['name'],
        'optional' => []
      }
    end
    description { 'A default email template.' }
    format { :html }
    locale { 'en' }
    version { 1 }
    enabled { true }
    updated_by factory: %i[admin]

    trait :html do
      format { :html }
      subject { 'HTML Subject for {{ name }}' }
      body { '<p>HTML body for {{ name }}.</p>' }
    end

    trait :text do
      format { :text }
      subject { 'Text Subject for {{ name }}' }
      body { 'Text body for {{ name }}.' }
    end
  end
end
