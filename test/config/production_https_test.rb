# frozen_string_literal: true

require 'test_helper'
require 'open3'

class ProductionHttpsTest < ActiveSupport::TestCase
  # Load production settings in isolation. Exercise Rails' middleware without booting a production database.
  PROBE = <<~RUBY
    require_relative 'config/application'
    require_relative 'config/environments/production'
    app = Rails.application
    stack = Rails::Application::DefaultMiddlewareStack.new(app, app.config, app.paths).build_stack
    security = stack.select do |entry|
      [ActionDispatch::HostAuthorization, ActionDispatch::AssumeSSL, ActionDispatch::SSL].include?(entry.klass)
    end
    endpoint = ->(_env) { [200, { 'set-cookie' => 'probe=1' }, ['ok']] }
    client = Rack::MockRequest.new(security.reverse_each.reduce(endpoint) { |inner, entry| entry.build(inner) })
    responses = %w[/sign_in /up].product(%w[http https]).map do |path, scheme|
      result = client.get(path, 'HTTP_HOST' => ENV.fetch('APPLICATION_HOST'), 'HTTP_X_FORWARDED_PROTO' => scheme)
      [result.status, result['location'], result['strict-transport-security'], Array(result['set-cookie']).first]
    end
    puts responses.to_json
  RUBY

  test 'the router scheme governs redirects, HSTS and secure cookies on the production host' do
    env = { 'RAILS_ENV' => 'test', 'APPLICATION_HOST' => 'portal.example.org' }
    output, status = Open3.capture2e(env, RbConfig.ruby, '-e', PROBE, chdir: Rails.root)
    assert status.success?, output
    responses = JSON.parse(output.lines.last)
    %w[/sign_in /up].each do |path|
      http, https = responses.shift(2)
      assert_equal [301, "https://portal.example.org#{path}", nil, nil], http
      assert_equal 200, https.first
      assert_match(/max-age=[1-9]/, https[2])
      assert_match(/; secure/i, https[3])
    end
  end
end
