# frozen_string_literal: true

source 'https://rubygems.org'

ruby '4.0.10'

# gem for hosting images & getting ocr functionality
gem 'aws-sdk-s3', '~> 1.217'
# use Active Model has_secure_password [https://guides.rubyonrails.org/active_model_basics.html#securepassword]
gem 'bcrypt', '~> 3.1.22'
# reduces boot times through caching; required in config/boot.rb
gem 'bootsnap', '~> 1.23', require: false
# PNG parsing for system test screenshot blank-artifact detection
gem 'chunky_png', '~> 1.4'
# bundle and process CSS [https://github.com/rails/cssbundling-rails]
gem 'cssbundling-rails', '~> 1.4', '>= 1.4.3'
# CSV output for operational reports (no longer bundled with Ruby 4).
gem 'csv', '~> 3.3'
# DocuSeal API integration for digital document signing
gem 'docuseal', '~> 1.0', '>= 1.0.5'
# HTTP client for downloading files from webhooks
gem 'http', '~> 6.0', '>= 6.0.2'
# for grouping data by time periods
gem 'groupdate', '~> 6.7'
# Active Storage image representations use the libvips backend.
gem 'image_processing', '~> 2.2'
# build JSON APIs with ease [https://github.com/rails/jbuilder]
gem 'jbuilder', '~> 2.14', '>= 2.14.1'
# Deploy this application anywhere as a Docker container [https://kamal-deploy.org]
gem 'kamal', '~> 2.12.0', require: false
gem 'liquid', '~> 5.12'
# pagination capability
gem 'pagy', '~> 43.8'
# use postgresql as the database for Active Record
gem 'pg', '~> 1.7.0'
# gem for sending out emails
gem 'postmark-rails', '~> 0.22.1'
# ruby pdf generation library
gem 'prawn', '~> 2.5'
# the modern asset pipeline for Rails [https://github.com/rails/propshaft]
gem 'propshaft', '~> 1.3', '>= 1.3.1'
# use the Puma web server [https://github.com/puma/puma]
gem 'puma', '~> 8.0'
# Keep Rack on the patched 3.2 series for public requests and uploads.
gem 'rack', '~> 3.2.9'
# rails framework
gem 'rails', '~> 8.1.4', '>= 8.1.4.1'
# gem for one-time passwords for SMS 2fa
gem 'rotp', '~> 6.3'
# gem for QR code generation for TOTP
gem 'rqrcode', '~> 3.2'
gem 'ruby-vips', '~> 2.3', require: false
# gem for creating zip files
gem 'rubyzip', '~> 3.2'
# hotwire's modest JavaScript framework [https://stimulus.hotwired.dev]
gem 'stimulus-rails', '~> 1.3', '>= 1.3.4'
# Add HTTP asset caching/compression and X-Sendfile acceleration to Puma [https://github.com/basecamp/thruster/]
gem 'thruster', '~> 0.1.20', require: false
# hotwire's SPA-like page accelerator [https://turbo.hotwired.dev]
gem 'turbo-rails', '~> 2.0', '>= 2.0.23'
# for fax capabilities
gem 'twilio-ruby', '>= 7.11.3'
# windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem 'tzinfo-data', '~> 1.2025', '>= 1.2025.2'
# gem for 2fa
gem 'webauthn', '~> 3.4', '>= 3.4.3'

# use the database-backed adapters for Rails.cache, Active Job, and Action Cable
gem 'solid_cable', '~> 4.1'
gem 'solid_cache', '~> 1.0', '>= 1.0.7'
gem 'solid_queue', '~> 1.2', '>= 1.2.1'

# bundle and transpile JavaScript [https://github.com/rails/jsbundling-rails]
gem 'jsbundling-rails'

group :development, :test do
  gem 'brakeman', '~> 8.0', '>= 8.0.4', require: false
  gem 'bundler-audit', '~> 0.9.3', require: false
  gem 'byebug', '~> 13.0'
  gem 'debug', '~> 1.11', require: 'debug/prelude'
  gem 'factory_bot_rails'
end

group :development do
  gem 'bullet'
  gem 'erb_lint'
  gem 'letter_opener'
  gem 'rubocop'
  gem 'rubocop-capybara'
  gem 'rubocop-factory_bot'
  gem 'rubocop-rails'
  gem 'web-console'
end

group :test do
  gem 'capybara', '~> 3.40'
  gem 'cuprite', '~> 0.17'
  gem 'database_cleaner-active_record'
  gem 'minitest-rails', '~> 8.1'
  gem 'mocha', '~> 3.1', require: false
  gem 'pdf-reader', '~> 2.16', require: false
  gem 'rails-controller-testing'
  gem 'zlib', require: false
end
