import { Controller } from "@hotwired/stimulus"

// Filters email template rows by keyword and topic on /admin/email_templates.
export default class extends Controller {
  static targets = ["query", "topic", "section", "item", "emptyState"]

  filter() {
    const query = this.hasQueryTarget ? this.queryTarget.value.trim().toLowerCase() : ""
    const selectedTopic = this.hasTopicTarget ? this.topicTarget.value : ""
    let visibleCount = 0

    this.itemTargets.forEach((item) => {
      const text = item.dataset.searchText || ""
      const category = item.dataset.category || ""
      const matchesQuery = !query || text.includes(query)
      const matchesTopic = !selectedTopic || category === selectedTopic
      const visible = matchesQuery && matchesTopic

      item.classList.toggle("hidden", !visible)
      if (visible) visibleCount += 1
    })

    this.sectionTargets.forEach((section) => {
      const hasVisibleItem = section.querySelector('[data-admin-email-template-filter-target="item"]:not(.hidden)') !== null
      section.classList.toggle("hidden", !hasVisibleItem)
    })

    if (this.hasEmptyStateTarget) {
      this.emptyStateTarget.classList.toggle("hidden", visibleCount > 0)
    }
  }
}
