# frozen_string_literal: true

require 'test_helper'
require 'json'
require 'digest'
# Bind recorded local captures when the optional repository harness is attached.
artifact_receipt_source = Rails.root.join('.cursor/lib/artifact_receipt.rb')
require artifact_receipt_source if artifact_receipt_source.file?
require 'socket'
require 'capybara/cuprite'
begin
  require 'chunky_png'
rescue LoadError
  # Blank screenshot detection is skipped when the PNG parser is unavailable.
end

Capybara.configure do |config|
  config.default_driver = :cuprite
  config.javascript_driver = :cuprite
  config.default_max_wait_time = 10
  config.server = :puma, { Silent: true }
  config.server_host = '127.0.0.1'
  # Dynamic ports avoid conflicts between parallel workers.
  config.server_port = nil
  context = ArtifactReceipt.capture_context(root: Rails.root) if defined?(ArtifactReceipt)
  config.save_path = context ? context.fetch('artifact_dir') : Rails.root.join('tmp/capybara')
  # Inline response injection conflicts with CSP nonces during Turbo navigation.
  config.disable_animation = false
  config.enable_aria_label = true
end

module SeedLookupHelpers
  EMAILS = {
    admin: 'admin@example.com',
    admin_david: 'admin@example.com',
    confirmed_user: 'user@example.com',
    confirmed_user2: 'user2@example.com',
    awaiting_dcf_constituent: 'awaiting.certification@example.com',
    unconfirmed_user: 'unconfirmed@example.com',
    trainer: 'trainer@example.com',
    evaluator: 'evaluator@example.com',
    certifying_professional: 'medical@example.com',
    constituent_john: 'john.doe@example.com',
    constituent_jane: 'jane.doe@example.com',
    constituent_alex: 'alex.smith@example.com',
    constituent_rex: 'rex.canine@example.com',
    vendor_ray: 'ray@testemail.com',
    vendor_teltex: 'teltex@testemail.com',
    constituent_alice: 'alice.doe@example.com'
  }.freeze

  def users(sym)
    email = EMAILS.fetch(sym) { raise ArgumentError, "Unknown user #{sym}" }

    user_class, attributes = case sym
                             when :admin, :admin_david
                               [Users::Administrator, {
                                 password: 'password1234',
                                 first_name: sym.to_s.titleize.split('_').first,
                                 last_name: 'User',
                                 status: :active,
                                 verified: true,
                                 email_verified: true
                               }]
                             when :evaluator
                               [Users::Evaluator, {
                                 password: 'password1234',
                                 first_name: sym.to_s.titleize.split('_').first,
                                 last_name: 'User',
                                 status: :active
                               }]
                             when :trainer
                               [Users::Trainer, {
                                 password: 'password1234',
                                 first_name: sym.to_s.titleize.split('_').first,
                                 last_name: 'User',
                                 status: :active
                               }]
                             when :certifying_professional
                               [Users::CertifyingProfessional, {
                                 password: 'password1234',
                                 first_name: sym.to_s.titleize.split('_').first,
                                 last_name: 'User',
                                 status: :active
                               }]
                             when :vendor_ray, :vendor_teltex
                               [Users::Vendor, {
                                 password: 'password1234',
                                 first_name: sym.to_s.titleize.split('_').first,
                                 last_name: 'Vendor',
                                 status: :active,
                                 vendor_authorization_status: :approved,
                                 business_name: "#{sym.to_s.titleize.split('_').first} Business",
                                 business_tax_id: "#{sym.to_s.upcase.gsub('_', '')}123456",
                                 terms_accepted_at: Time.current,
                                 verified: true,
                                 email_verified: true
                               }]
                             else
                               [Users::Constituent, {
                                 password: 'password1234',
                                 first_name: sym.to_s.titleize.split('_').first,
                                 last_name: 'User',
                                 status: (sym == :unconfirmed_user ? :inactive : :active),
                                 hearing_disability: true # This default satisfies the disability validation when it applies.
                               }]
                             end

    user = user_class.find_or_create_by!(email: email) do |u|
      attributes.each { |key, value| u.send("#{key}=", value) }
    end

    # Normalize test attributes, but preserve the stored vendor state.
    if user.persisted? && !user.is_a?(Users::Vendor)
      needs_update = attributes.any? { |key, value| user.send(key) != value }
      if needs_update
        debug_puts "Updating existing user #{user.email} with test attributes" if TestOutput.verbose?
        attributes.each { |key, value| user.send("#{key}=", value) }
        user.save! if user.changed?
      end
    end
    user
  end

  def applications(kind = :any)
    # Prefer the requested state, then use the branch's fallback when seeds lack a match.
    scope = Application.all
    case kind.to_sym
    when :in_progress
      scope.find_by(status: 'in_progress') ||
        scope.first ||
        raise(ArgumentError, 'No applications found in seeds (expected in_progress)')
    when :submitted_application
      scope.where(status: %w[in_progress awaiting_dcf]).first ||
        scope.first ||
        raise(ArgumentError, 'No applications found in seeds (expected in_progress or awaiting_dcf)')
    when :approved_application
      scope.find_by(status: 'approved') ||
        scope.first ||
        raise(ArgumentError, 'No applications found in seeds (expected approved)')
    when :pending_application
      scope.where(status: %w[awaiting_proof awaiting_dcf]).first ||
        scope.first ||
        raise(ArgumentError, 'No applications found in seeds (expected awaiting_proof or awaiting_dcf)')
    when :pending_with_proofs
      scope.joins(:income_proof_attachment, :residency_proof_attachment)
           .where(status: %w[awaiting_proof awaiting_dcf]).first ||
        scope.first ||
        raise(ArgumentError, 'No applications found in seeds (expected pending with proofs)')
    when :waiting_period
      scope.where(status: 'approved').where('created_at > ?', 3.years.ago).first ||
        scope.where(status: 'approved').first ||
        raise(ArgumentError, 'No applications found in seeds (expected waiting_period)')
    when :training_request
      # There is no training_request status. Prefer approved income and residency proofs.
      scope.where(status: 'approved', income_proof_status: 'approved', residency_proof_status: 'approved').first ||
        scope.where(status: 'approved').first ||
        scope.first ||
        raise(ArgumentError, 'No applications found in seeds (expected approved applications for training)')
    when :rejected
      scope.find_by(status: 'rejected') ||
        scope.first ||
        raise(ArgumentError, 'No applications found in seeds (expected rejected)')
    else
      scope.first ||
        raise(ArgumentError, 'No applications found in seeds')
    end
  end

  def debug_puts(msg)
    puts msg if TestOutput.verbose?
  end
end

module MemorySafeTestHelpers
  SPECIAL_TRAITS = %i[confirmed with_webauthn_credential].freeze

  def create(factory_name, *traits_and_attrs)
    traits, attrs = traits_and_attrs.partition { |t| t.is_a?(Symbol) }

    if factory_name == :user && traits.intersect?(SPECIAL_TRAITS)
      attrs_hash = attrs.first || {}
      attrs_hash[:status] = :active if traits.include?(:confirmed)
      # :with_webauthn_credential is accepted but creates no credential.
      traits -= SPECIAL_TRAITS

      FactoryBot.create(factory_name, *traits, attrs_hash)
    else
      FactoryBot.create(factory_name, *traits_and_attrs)
    end
  end

  def create_list(factory_name, count, *)
    FactoryBot.create_list(factory_name, count, *)
  end

  def attach_lightweight_proof(model, attachment_name, filename: 'test.pdf')
    model.public_send(attachment_name).attach(
      io: StringIO.new('stub'),
      filename: filename,
      content_type: 'application/pdf'
    )
  end

  # Positive review fixtures start with a known clean result; other fixtures remain unscanned.
  def attach_cleared_proof(model, attachment_name, filename: 'test.pdf')
    source = if File.extname(filename).downcase == '.png'
               Rails.root.join('app/assets/images/TAM_color.png')
             else
               Rails.root.join('test/fixtures/files/income_proof.pdf')
             end
    source.open do |io|
      blob = ActiveStorage::Blob.create_and_upload!(io: io, filename: filename, content_type: Marcel::MimeType.for(source))
      mark_document_clean!(blob, user: model.user, purpose: UploadedDocument.declared_purpose(model, attachment_name), slot: attachment_name.to_s)
      model.public_send(attachment_name).attach(blob)
    end
  end

  # Exercise the real widget and acceptance receipt with a known provider verdict.
  def attach_cleared_document(field, path, **)
    input = find(:file_field, field, visible: :all)
    widget = input.find(:xpath, 'ancestor::*[contains(concat(" ", normalize-space(@data-controller), " "), " document-upload ")][1]')
    slot = widget['data-document-upload-slot-value']
    purpose = widget['data-document-upload-purpose-value']
    selector = "[data-document-upload-slot-value='#{slot}'][data-scan-state='%s']"
    last_scan_id = DocumentScan.maximum(:id) || 0
    attach_file(field, path, **)
    assert_selector format(selector, 'pending')
    scan = DocumentScan.where(id: (last_scan_id + 1).., slot: slot, purpose: purpose).sole
    scan.update!(status: :clean, completed_at: Time.current)
    assert_selector format(selector, 'clean')
    scan
  end

  # The browser accepts the extension and size. Server inspection refuses the PDF.
  def attach_refused_document(field)
    Tempfile.create(['scripted', '.pdf']) do |file|
      file.binmode
      file.write("%PDF-1.4\n/OpenAction << /S /JavaScript >>\n#{'x' * 2048}")
      file.flush
      assert_no_difference 'DocumentScan.count' do
        attach_file field, file.path
        assert_text I18n.t('documents.refused.suspicious_content'), wait: 20
      end
    end
  end

  def cancel_document_upload(field, path, user:)
    scans = DocumentScan.where(user: user, slot: field)
    previous_id = scans.maximum(:id) || 0
    with_paused_document_upload(field, path) do
      within("[data-document-upload-slot-value='#{field}']") do
        assert_text I18n.t('documents.upload.uploading', filename: File.basename(path))
        click_button I18n.t('documents.upload.cancel')
        assert_text I18n.t('documents.upload.canceled')
        assert_no_button I18n.t('documents.upload.cancel')
        assert_no_selector '[data-document-upload-target="progress"]'
      end
    end
    wait_until { scans.where('id > ?', previous_id).where.not(dismissed_at: nil).exists? }
  end

  def debug_puts(msg)
    puts msg if TestOutput.verbose?
  end

  private

  # Ferrum automatically continues unhandled :request callbacks. Hold the raw pause until Cancel is clicked.
  def with_paused_document_upload(field, path)
    tab = page.driver.browser.page
    held = Queue.new
    listener = tab.on('Fetch.requestPaused') { |event| held << event.fetch('requestId') }
    tab.network.intercept(pattern: '*/document_scans')
    attach_file field, path
    request_id = held.pop(timeout: 10)
    assert request_id, "the #{field} staging request should be held"
    yield
    tab.command('Fetch.continueRequest', requestId: request_id)
  ensure
    if listener
      tab.command('Fetch.disable')
      tab.off('Fetch.requestPaused', listener)
    end
  end
end

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  # Rails registers this driver and replaces any prior :cuprite registration.
  # Heroku CI sets CHROME_NO_SANDBOX for the chrome-for-testing buildpack.
  driven_by :cuprite, screen_size: [1200, 800],
                      options: { js_errors: true, headless: %w[false 0].exclude?(ENV.fetch('HEADLESS', 'true')),
                                 browser_options: ENV['CHROME_NO_SANDBOX'] == 'true' ? { 'no-sandbox' => nil } : {} }

  include SystemTestAuthentication
  include SystemTestHelpers
  include FplPolicyHelpers
  include SeedLookupHelpers
  include MemorySafeTestHelpers

  # Ruby 3.4 with pg 1.6 had segfaults in connect_start during concurrent connection setup.
  # That combination defaults to one worker. SYSTEM_TEST_WORKERS overrides the default.
  begin
    ruby_34 = Gem::Version.new(RUBY_VERSION).segments.first(2) == [3, 4]
    pg_spec = Gem.loaded_specs['pg']
    pg_16   = pg_spec && pg_spec.version.segments.first(2) == [1, 6]
    default_workers = ruby_34 && pg_16 ? 1 : 4
  rescue StandardError
    default_workers = 1
  end
  parallelize(workers: ENV.fetch('SYSTEM_TEST_WORKERS', default_workers).to_i, with: :processes)

  if defined?(DatabaseCleaner)
    parallelize_setup do
      # Server configuration stays with Capybara.
    end

    setup do
      # The app server uses another connection and cannot read uncommitted test data.
      DatabaseCleaner.strategy = :truncation
      DatabaseCleaner.start
    end

    teardown do
      DatabaseCleaner.clean
    end
  end

  # Test lifecycle

  setup do
    track_chrome_processes('TEST_SETUP_START')

    track_chrome_processes('BEFORE_SESSION_RESET')
    begin
      Capybara.reset_sessions!
      track_chrome_processes('AFTER_SESSION_RESET')
    rescue StandardError
      track_chrome_processes('SESSION_RESET_FAILED')
    end

    clear_test_identity

    clear_pending_network_connections if respond_to?(:clear_pending_network_connections, true)
    track_chrome_processes('AFTER_CONNECTION_CLEAR')

    install_stimulus_error_reporting
  end

  # Stimulus catches controller exceptions and calls window.onerror directly.
  # Rethrow only that call so Cuprite enforces it like any uncaught exception.
  def install_stimulus_error_reporting
    return unless page.driver.is_a?(Capybara::Cuprite::Driver)

    page.driver.browser.page.command('Page.addScriptToEvaluateOnNewDocument', source: <<~JS)
      window.__systemTestErrors = [];
      window.onerror = function(message, source, line, column, error) {
        window.__systemTestErrors.push(String(error || message));
        if (source === "" && line === 0) {
          setTimeout(function() { throw error || new Error(message); }, 0);
        }
      };
    JS
  end

  teardown do
    track_chrome_processes('TEST_TEARDOWN_START')

    if failed?
      puts "\n"
      puts "Failure in: #{self.class.name}##{name}"
      track_chrome_processes('TEST_FAILED')
    end

    system_test_sign_out
    track_chrome_processes('AFTER_SIGN_OUT')

    track_chrome_processes('TEST_TEARDOWN_COMPLETE')
  end

  def self.use_transactional_tests?
    false
  end

  # This override preserves named screenshot calls and Rails' html: and screenshot: keywords.
  # full: true captures the whole page, for content below the fold or a page opened at an anchor.
  def take_screenshot(name = nil, html: false, screenshot: nil, full: false)
    return nil unless page&.driver

    @screenshot_artifact_label = name.presence
    wait_for_meaningful_page_content(timeout: 3) if respond_to?(:wait_for_meaningful_page_content)

    if full
      increment_unique
      page.save_screenshot(image_path, full: true) # rubocop:disable Lint/Debugger -- Required rendered-flow evidence.
      File.write(html_path, page.html) if screenshot_html_enabled?(html)
    else
      super(html: html, screenshot: screenshot)
    end
    path = image_path
    write_screenshot_sidecar(path, label: @screenshot_artifact_label, html_saved: screenshot_html_enabled?(html))
    puts screenshot_log_message(path)
    path
  rescue StandardError => e
    puts "Failed to take screenshot: #{e.message}"
    nil
  ensure
    @screenshot_artifact_label = nil
  end

  def take_failed_screenshot
    return unless failed? && supports_screenshot? && Capybara::Session.instance_created?

    unless browser_page_visited?
      puts "Skipping failure screenshot for #{self.class.name}##{name}: no browser page was visited"
      return
    end

    super
  end

  def capture_browser_recovery_diagnostics(reason, error: nil)
    return if @capturing_browser_recovery_diagnostics

    @capturing_browser_recovery_diagnostics = true
    detail = error ? "#{reason}: #{error.class} - #{error.message}" : reason
    puts "Capturing browser diagnostics before recovery: #{detail}" if TestOutput.verbose? || ENV['DEBUG_BROWSER']
    take_screenshot("recovery-#{reason}", html: true)
  rescue StandardError => e
    puts "Failed to capture browser recovery diagnostics: #{e.message}" if TestOutput.verbose? || ENV['DEBUG_BROWSER']
  ensure
    @capturing_browser_recovery_diagnostics = false
  end

  def restart_browser!
    puts 'Manually restarting browser...'
    capture_browser_recovery_diagnostics('manual_restart')
    page.driver.restart
    Capybara.reset_sessions!
  end

  # send_keys avoids Cuprite's "Options passed to Node#set" warnings.
  def cuprite_fill_in(locator, value)
    element = find_field(locator)
    element.click.send_keys([:control, 'a'], value.to_s) if value.present?
  end

  def using_truncation(&)
    DatabaseCleaner.cleaning(&)
  end

  def assert_authenticated_as(user, msg = nil)
    assert_no_match(/Sign (In|Up)/i, page.text, msg || 'Found sign‑in link for authenticated user')
    assert_includes page.text, 'Sign Out', msg || 'Missing sign‑out link'
    assert_not_equal sign_in_path, current_path, msg || 'Still on sign‑in page'
    return unless user.respond_to?(:first_name) && user.first_name.present?

    assert_match(/#{Regexp.escape(user.first_name)}/, page.text, msg || 'User name missing from UI')
  end

  def assert_not_authenticated(msg = nil)
    assert_match(/Sign (In|Up)/i, page.text, msg || 'Missing sign‑in link when logged‑out')
    assert_not_includes page.text, 'Sign Out', msg || 'Sign‑out link present when logged‑out'
  end

  def with_authenticated_user(user)
    system_test_sign_in(user)
    yield if block_given?
  ensure
    system_test_sign_out
  end

  def clear_pending_connections
    clear_pending_network_connections
  end

  def sign_in(user, **)
    system_test_sign_in(user, **)
  end

  def toggle_password_visibility?(field_id)
    field = find("input##{field_id}")
    container = field.ancestor('[data-controller="visibility"]')
    button = container.find('button[data-action="visibility#togglePassword"]')
    page.execute_script('arguments[0].click()', button)
    true
  end

  def toggle_password_visibility(field_id)
    toggle_password_visibility?(field_id)
  end

  def fixture_file_upload(rel_path, mime_type = nil)
    Rack::Test::UploadedFile.new(Rails.root.join(rel_path), mime_type || Mime[:pdf].to_s)
  end

  def debug_page
    puts "URL: #{current_url}\nHTML: #{page.html[0, 400]}…"
    take_screenshot
  end

  def wait_until(time: Capybara.default_max_wait_time)
    Timeout.timeout(time) do
      until (value = yield)
        sleep(0.1)
      end
      value
    end
  end

  private

  # These overrides use Rails' private ScreenshotHelper so images, HTML, and sidecars share one artifact name.
  def image_name
    label = @screenshot_artifact_label
    return super if label.blank?

    sanitized_label = label.to_s.gsub(/[^\w]+/, '-').gsub(/^-|-$/, '').presence
    "#{unique}_#{sanitized_label || method_name.gsub(/[^\w]+/, '-')}"[0...225]
  end

  def screenshot_html_enabled?(html_argument)
    html_argument || ENV['RAILS_SYSTEM_TESTING_SCREENSHOT_HTML'] == '1'
  end

  def screenshot_sidecar_path
    "#{absolute_path}.json"
  end

  def write_screenshot_sidecar(path, label:, html_saved:)
    state = screenshot_browser_state
    blank_analysis = analyze_screenshot_blankness(path)
    stimulus = screenshot_stimulus_state
    js_errors = screenshot_js_errors
    unusable_reasons = screenshot_unusable_reasons(state, blank_analysis, stimulus: stimulus, js_errors: js_errors)

    File.write(
      screenshot_sidecar_path,
      JSON.pretty_generate(
        generated_at: Time.current.iso8601,
        run_id: defined?(ArtifactReceipt) && ArtifactReceipt.capture_context(root: Rails.root)&.fetch('run_id'),
        test_class: self.class.name,
        test_name: name,
        label: label,
        artifact_usable_for_llm_qa: unusable_reasons.empty?,
        unusable_reasons: unusable_reasons,
        screenshot_path: path,
        screenshot_sha256: Digest::SHA256.file(path).hexdigest,
        html_path: html_saved ? html_path : nil,
        browser_state: state,
        viewport_analysis: blank_analysis,
        stimulus: stimulus,
        js_errors: js_errors
      )
    )
  rescue StandardError => e
    puts "Failed to write screenshot sidecar: #{e.message}" if TestOutput.verbose? || ENV['DEBUG_BROWSER']
  end

  def screenshot_log_message(path)
    sidecar = screenshot_sidecar_path
    return "Screenshot saved: #{path} (sidecar: #{sidecar})" unless File.exist?(sidecar)

    sidecar_json = JSON.parse(File.read(sidecar))
    return "Screenshot saved: #{path} (sidecar: #{sidecar})" if sidecar_json['artifact_usable_for_llm_qa']

    reasons = Array(sidecar_json['unusable_reasons']).join(', ')
    "Screenshot saved but marked QA-unusable: #{path} (#{reasons}; sidecar: #{sidecar})"
  rescue StandardError
    "Screenshot saved: #{path}"
  end

  def screenshot_stimulus_state
    page.evaluate_script(<<~JS)
      (() => {
        const declared = [], connected = [], missing = [];
        document.querySelectorAll("[data-controller]").forEach(element => {
          element.dataset.controller.split(/\\s+/).filter(Boolean).forEach(identifier => {
            declared.push(identifier);
            if (window.Stimulus?.getControllerForElementAndIdentifier(element, identifier)) {
              connected.push(identifier);
            } else {
              missing.push(identifier);
            }
          });
        });
        return {
          router_read: !!window.Stimulus,
          declared: [...new Set(declared)].sort(),
          connected: [...new Set(connected)].sort(),
          declared_not_connected: [...new Set(missing)].sort()
        };
      })()
    JS
  rescue StandardError => e
    { 'router_read' => false, 'declared_not_connected' => nil, 'read_error' => e.message }
  end

  def screenshot_js_errors
    page.evaluate_script('window.__systemTestErrors || null')
  rescue StandardError
    nil
  end

  def screenshot_browser_state
    page.evaluate_script(<<~JS, meaningful_page_content_selector)
      (function(selector) {
        var meaningfulMatches = [];
        try {
          meaningfulMatches = Array.prototype.slice.call(document.querySelectorAll(selector)).map(function(element) {
            return {
              tag: element.tagName.toLowerCase(),
              id: element.id || null,
              testid: element.getAttribute("data-testid"),
              text: (element.innerText || element.textContent || "").trim().slice(0, 120)
            };
          }).slice(0, 10);
        } catch (error) {}

        return {
          url: window.location.href,
          path: window.location.pathname,
          title: document.title,
          ready_state: document.readyState,
          has_body: !!document.body,
          body_text_length: document.body ? (document.body.innerText || "").trim().length : 0,
          meaningful_selector: selector,
          meaningful_match_count: meaningfulMatches.length,
          meaningful_matches: meaningfulMatches
        };
      })(arguments[0]);
    JS
  rescue StandardError => e
    {
      url: safe_current_browser_url,
      path: nil,
      title: nil,
      ready_state: nil,
      has_body: false,
      body_text_length: 0,
      meaningful_selector: meaningful_page_content_selector,
      meaningful_match_count: 0,
      meaningful_matches: [],
      error: "#{e.class}: #{e.message}"
    }
  end

  def screenshot_unusable_reasons(state, blank_analysis, stimulus:, js_errors:)
    reasons = []
    reasons << 'about_blank_url' if state[:url] == 'about:blank' || state['url'] == 'about:blank'
    reasons << 'no_meaningful_content_anchor' if (state[:meaningful_match_count] || state['meaningful_match_count']).to_i.zero?
    reasons << 'empty_body_text' if (state[:body_text_length] || state['body_text_length']).to_i.zero?
    reasons << 'solid_color_viewport' if blank_analysis[:solid_color] || blank_analysis['solid_color']
    reasons << 'test_failed' if failed?
    reasons << 'runtime_errors_not_captured' if js_errors.nil?
    reasons << 'runtime_errors' if js_errors.present?
    reasons << 'stimulus_unavailable' unless stimulus['router_read']
    reasons << 'controllers_not_connected' if stimulus['declared_not_connected'].present?
    reasons
  end

  def analyze_screenshot_blankness(path)
    return { solid_color: nil, reason: 'image_missing' } if path.blank? || !File.exist?(path)
    return { solid_color: nil, reason: 'chunky_png_unavailable' } unless defined?(ChunkyPNG)

    image = ChunkyPNG::Image.from_file(path)
    colors = sampled_png_colors(image)

    {
      solid_color: colors.size <= 2,
      sampled_color_count: colors.size,
      width: image.width,
      height: image.height
    }
  rescue StandardError => e
    { solid_color: nil, reason: "#{e.class}: #{e.message}" }
  end

  def sampled_png_colors(image)
    x_step = [(image.width / 32.0).ceil, 1].max
    y_step = [(image.height / 32.0).ceil, 1].max
    colors = {}

    (0...image.height).step(y_step) do |y|
      (0...image.width).step(x_step) do |x|
        colors[image[x, y]] = true
        return colors if colors.size > 2
      end
    end

    colors
  end

  def browser_page_visited?
    url = safe_current_browser_url
    url.present? && url != 'about:blank'
  end

  def safe_current_browser_url
    page.current_url
  rescue StandardError
    nil
  end

  # Chrome process management

  def track_chrome_processes(_context)
    return unless ENV['ALLOW_CHROME_CLEANUP']

    begin
      chrome_processes = `ps aux | grep -i chrome | grep -v grep`.split("\n")
      process_count = chrome_processes.count

      emergency_chrome_cleanup if process_count > 200
    rescue StandardError
      # Process inspection errors do not interrupt the test lifecycle.
    end
  end

  def emergency_chrome_cleanup
    return unless ENV['ALLOW_CHROME_CLEANUP']

    chrome_processes = `ps aux | grep -i chrome | grep -v grep`.split("\n")
    initial_count = chrome_processes.count

    return if initial_count.zero?

    pids = chrome_processes.map { |proc| proc.split[1] }.compact
    pids.each do |pid|
      next unless pid.match?(/^\d+$/)

      begin
        Process.kill('TERM', pid.to_i)
      rescue Errno::ESRCH
        # The process can exit after the PID list is read.
      rescue StandardError
        # Cleanup continues with the remaining PIDs after a TERM failure.
      end
    end

    remaining_processes = `ps aux | grep -i chrome | grep -v grep`.split("\n")
    if remaining_processes.any?
      remaining_processes.each do |proc|
        pid = proc.split[1]
        next unless pid&.match?(/^\d+$/)

        begin
          Process.kill('KILL', pid.to_i)
        rescue Errno::ESRCH
          # The process can exit before the KILL request.
        end
      end
    end

    capybara_nuclear_reset if defined?(Capybara)
  rescue StandardError
    # Emergency cleanup errors do not interrupt the test lifecycle.
  end

  def capybara_nuclear_reset
    if Capybara.respond_to?(:session_pool, true)
      session_pool = Capybara.send(:session_pool)

      session_pool.each_value do |session|
        if session&.driver.respond_to?(:quit)
          session.driver.quit
        elsif session&.driver.respond_to?(:browser) && session.driver.browser.respond_to?(:quit)
          session.driver.browser.quit
        end
      rescue StandardError
        # One failed quit does not stop cleanup of the remaining sessions.
      end

      session_pool.clear
    end

    GC.start
  rescue StandardError
    # Recovery errors do not interrupt the test lifecycle.
  end

  def capybara_session_cleanup
    if Capybara.respond_to?(:session_pool, true)
      session_pool = Capybara.send(:session_pool)
      session_count = session_pool.size
      if session_count.positive?
        session_pool.each_value do |session|
          session.driver.quit if session&.driver.respond_to?(:quit)
          if session.respond_to?(:reset!)
            session.reset!
          elsif session.respond_to?(:cleanup!)
            session.cleanup!
          end
        rescue StandardError
          # One session cleanup error does not stop cleanup of other sessions.
        end
        session_pool.clear
      end
    end

    Capybara.reset_sessions! if defined?(Capybara) && Capybara.respond_to?(:reset_sessions!)
    GC.start
  end

  def force_browser_restart(reason)
    # Limit recovery to Capybara sessions. External Chrome processes stay alive.
    capture_browser_recovery_diagnostics(reason)
    capybara_session_cleanup
  end
end
