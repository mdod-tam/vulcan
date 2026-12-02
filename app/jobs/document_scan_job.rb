# frozen_string_literal: true

class DocumentScanJob < ApplicationJob
  self.enqueue_after_transaction_commit = false
  queue_as :document_scans

  def self.schedule(scan)
    ActiveRecord.after_all_transactions_commit do
      scan.with_lock do
        next unless scan.pending? && scan.dismissed_at.nil?

        run_at = scan.next_attempt_at || scan.lease_expires_at
        next if run_at.nil? || scan.lease_expires_at&.future?

        generation = scan.work_generation
        job = new(scan.id, generation)
        job.job_id = "document-scan-#{scan.id}-#{generation}"
        next if queued?(job.job_id)

        # The snapshot is committed. Publish to the separate queue database before releasing the scan lock.
        job.enqueue(wait_until: run_at)
      end
    end
  end

  def self.queued?(job_id)
    return false unless queue_adapter.is_a?(ActiveJob::QueueAdapters::SolidQueueAdapter)

    SolidQueue::Job.where(active_job_id: job_id, finished_at: nil).where.missing(:failed_execution).exists?
  end
  private_class_method :queued?

  def perform(document_scan_id, generation)
    scan = DocumentScan.find_by(id: document_scan_id)
    return unless scan

    work = scan.claim_work!(generation: generation)
    return unless work

    process_work(scan, work)
    self.class.schedule(scan)
  end

  private

  def process_work(scan, work)
    result = perform_scan(scan, work)
    scan.complete_work!(token: work.token, result: result)
  rescue AttachmentScanner::Client::Failure => e
    scan.fail_work!(token: work.token, code: e.code, retryable: e.retryable)
  rescue ActiveStorage::FileNotFoundError, ActiveStorage::IntegrityError
    scan.fail_work!(token: work.token, code: 'stored_file_unavailable', retryable: false)
  end

  def perform_scan(scan, work)
    client = AttachmentScanner::Client.new(before_request: -> { scan.begin_provider_work!(token: work.token) })
    return client.fetch(work.provider_scan_id) if work.action == :poll

    work.blob.open do |file|
      client.submit(io: file, filename: "#{work.token}#{extension(work.blob.content_type)}", content_type: work.blob.content_type)
    end
  end

  def extension(content_type)
    { 'application/pdf' => '.pdf', 'image/jpeg' => '.jpg', 'image/png' => '.png' }.fetch(content_type, '.bin')
  end
end
