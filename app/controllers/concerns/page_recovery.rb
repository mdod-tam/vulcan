# frozen_string_literal: true

# The paginated lists use paginate_or_first_page, so a bad page parameter behaves the same on each of them.
module PageRecovery
  extend ActiveSupport::Concern

  include Pagy::Method

  private

  # Invalid pages show the first page. Stale links past the end show the last page.
  def paginate_or_first_page(scope, page_param: :page, **options)
    page = Integer(params[page_param].to_s, 10, exception: false)
    options[:page_key] = page_param.to_s
    pagination, records = pagy(:offset, scope, **options, page: [page.to_i, 1].max)
    return pagination, records if pagination.in_range?

    pagy(:offset, scope, **options, page: pagination.last, count: pagination.count)
  end
end
