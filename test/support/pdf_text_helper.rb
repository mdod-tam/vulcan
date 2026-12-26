# frozen_string_literal: true

require 'open3'

module PdfTextHelper
  private

  def extracted_pdf_text(pdf_binary)
    extracted_pdf_pages(pdf_binary).join("\n")
  end

  def extracted_pdf_pages(pdf_binary)
    text = run_poppler(pdf_binary, 'pdftotext', '-enc', 'UTF-8')
    text.delete_suffix("\f").split("\f", -1).map(&:strip)
  end

  def pdf_font_sizes(pdf_binary)
    # Poppler's default zoom scales the reported point sizes by 1.5.
    xml = run_poppler(pdf_binary, 'pdftohtml', '-xml', '-stdout', '-i', '-hidden', '-zoom', '1')
    Nokogiri::XML(xml) { |config| config.strict.nonet }.xpath('//fontspec/@size').map { |size| Float(size.value) }.uniq
  end

  def run_poppler(pdf_binary, tool, *options)
    output, error, status = Open3.capture3(tool, *options, '-', '-', stdin_data: pdf_binary, binmode: true)
    raise "#{tool} failed: #{error}" unless status.success?

    output.force_encoding(Encoding::UTF_8)
  rescue Errno::ENOENT
    raise "Missing #{tool}. Install Poppler as described in the README."
  end
end
