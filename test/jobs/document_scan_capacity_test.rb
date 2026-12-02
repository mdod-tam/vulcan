# frozen_string_literal: true

require 'test_helper'

class DocumentScanCapacityJobTest < ActiveSupport::TestCase
  class ProviderTransport
    Response = Data.define(:code, :headers, :body)

    attr_reader :request_times

    def initialize(sha256:, byte_size:)
      @sha256 = sha256
      @byte_size = byte_size
      @poll_counts = Hash.new(0)
      @request_times = []
    end

    def timeout(**) = self

    def request(method, url, **)
      @request_times << Time.current
      id = method == :post ? SecureRandom.uuid : url.split('/').last
      @poll_counts[id] += 1 if method == :get
      status = @poll_counts[id] >= 3 ? 'ok' : 'pending'
      body = JSON.generate(id: id, status: status, sha256: @sha256, content_length: @byte_size)
      yield Response.new(code: 200, headers: {}, body: [body])
    end
  end

  test 'fifty simultaneous uploads finish after three polls without queue-induced expiry' do
    freeze_time do
      started_at = Time.current
      scans, transport = prepare_burst
      # This advances only the limiter's waits; the real job/client/budget still run.
      DocumentScanProviderBudget.stubs(:sleep).with do |delay|
        travel delay
        true
      end

      10_000.times do
        break unless DocumentScan.where(id: scans.map(&:id)).pending.exists?

        scan = DocumentScan.due_for_work.order(:next_attempt_at, :id).first
        if scan
          DocumentScanJob.perform_now(scan.id, scan.work_generation)
        else
          travel_to(DocumentScan.pending.minimum(:next_attempt_at))
        end
      end

      assert_equal 50, DocumentScan.where(id: scans.map(&:id)).clean.count
      assert_equal 200, transport.request_times.size
      assert_operator Time.current - started_at, :<, 30.minutes
      transport.request_times.each do |start|
        assert_operator transport.request_times.count { |time| time >= start && time < start + 1.minute }, :<=, 10
      end
    end
  end

  test 'recovery keeps one queued job per attempt through a full upload burst and worker interruption' do
    previous_adapter = DocumentScanJob.queue_adapter
    DocumentScanJob.queue_adapter = :solid_queue

    freeze_time do
      scans = stage_full_queue
      ready = SolidQueue::ReadyExecution.where(queue_name: DocumentScanJob.queue_name)
      assert_equal 50, ready.count

      2.times do
        travel 1.minute
        RecoverDocumentScansJob.perform_now
        assert_equal 50, ready.count
      end

      process = SolidQueue::Process.create!(kind: 'Worker', pid: Process.pid, name: 'burst-test', last_heartbeat_at: Time.current)
      interrupted = SolidQueue::ReadyExecution.claim(DocumentScanJob.queue_name, 2, process.id)
      before_work, during_work = interrupted
      early_scan, started_scan = interrupted.map { |claim| scans.find { |scan| scan.id == claim.job.arguments.fetch('arguments').first } }
      assert started_scan.claim_work!(generation: 0)

      RecoverDocumentScansJob.perform_now
      assert_equal 48, ready.count
      error = RuntimeError.new('worker interrupted').tap { |failure| failure.set_backtrace(caller) }
      before_work.failed_with(error)
      during_work.failed_with(error)

      RecoverDocumentScansJob.perform_now
      assert_equal 49, ready.count
      travel DocumentScan::Work::LEASE_DURATION
      2.times { RecoverDocumentScansJob.perform_now }

      jobs = ready.includes(:job).map { |execution| execution.job.arguments.fetch('arguments') }
      assert_equal scans.map(&:id).sort, jobs.map(&:first).sort
      assert_includes jobs, [early_scan.id, 0]
      assert_includes jobs, [started_scan.id, 1]
    end
  ensure
    DocumentScanJob.queue_adapter = previous_adapter
  end

  private

  def stage_full_queue
    Array.new(5) do
      admin = create(:admin)
      Array.new(DocumentScans::Stager::ADMIN_PENDING_LIMIT) do
        upload = Rack::Test::UploadedFile.new(file_fixture('income_proof.pdf'), 'application/pdf')
        DocumentScan.stage!(input: upload, user: admin, purpose: :proof, slot: 'income_proof')
      end
    end.flatten
  end

  def prepare_burst
    user = create(:admin)
    bytes = 'immutable queued document'
    sha256 = Digest::SHA256.hexdigest(bytes)
    scans = Array.new(50) do
      blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(bytes), filename: 'proof.pdf', content_type: 'application/pdf')
      DocumentScan.create!(blob: blob, user: user, purpose: 'proof', slot: 'income_proof', sha256: sha256, next_attempt_at: Time.current)
    end
    configuration = AttachmentScanner::Configuration.new(url: 'https://us-east-1.attachmentscanner.com', token: 'synthetic-token')
    Rails.application.config.x.stubs(:attachment_scanner).returns(configuration)
    transport = ProviderTransport.new(sha256: sha256, byte_size: bytes.bytesize)
    HTTP.stubs(:auth).returns(transport)
    [scans, transport]
  end
end
