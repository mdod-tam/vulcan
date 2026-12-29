# frozen_string_literal: true

require 'open3'

module PdfTextHelper
  private

  # Inspect generated documents only. Neither filenames nor data are passed to a shell.
  def extracted_pdf_text(pdf_binary)
    inspect_generated_pdf('pdftotext', '-layout', '-enc', 'UTF-8', '-', '-', data: pdf_binary)
  end

  def pdf_font_sizes(pdf_binary)
    xml = inspect_generated_pdf('pdftohtml', '-xml', '-zoom', '1', '-stdout', '-', '-', data: pdf_binary)
    Nokogiri::XML(xml).xpath('//fontspec/@size').map { |size| size.value.to_i }
  end

  def inspect_generated_pdf(*command, data:)
    output, errors, status = Open3.capture3(*command, stdin_data: data, binmode: true)
    raise "PDF inspection failed: #{errors}" unless status.success?

    output.force_encoding(Encoding::UTF_8)
  end
end
