import { Controller } from "@hotwired/stimulus";
import { debounce } from "../../utils/debounce";

export default class extends Controller {
  static values = {
    delay: { type: Number, default: 150 },
  };

  connect() {
    this.debouncedSubmit = debounce(this.submit.bind(this), this.delayValue);
    this.searchFields = new Set();
    this.frame = document.getElementById(this.element.dataset.turboFrame);
    this.beforeFetchRequest = event => {
      if (event.target === this.frame) {
        this.debouncedSubmit.cancel();
        this.searchFields.forEach(input => event.detail.url.searchParams.set(input.name, input.value));
      }
    };
    this.beforeFrameRender = this.beforeFrameRender.bind(this);
    this.frame?.addEventListener("turbo:before-fetch-request", this.beforeFetchRequest);
    this.frame?.addEventListener("turbo:before-frame-render", this.beforeFrameRender);
  }

  disconnect() {
    this.debouncedSubmit.cancel();
    this.frame?.removeEventListener("turbo:before-fetch-request", this.beforeFetchRequest);
    this.frame?.removeEventListener("turbo:before-frame-render", this.beforeFrameRender);
  }

  search(event) {
    if (event?.target) this.searchFields.add(event.target);
    this.debouncedSubmit();
  }

  discardSearch(event) {
    if (event.defaultPrevented || event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;

    this.debouncedSubmit.cancel();
    this.searchFields.clear();
  }

  submit(event) {
    const parameter = event?.target.dataset.autosubmitClearParam;
    if (parameter) this.element.elements.namedItem(parameter)?.remove();
    this.debouncedSubmit.cancel();
    this.element.requestSubmit();
  }

  announceResults(previousSort) {
    const region = document.getElementById("application-result-announcement");
    const heading = this.frame.querySelector("#applications-heading");
    if (!region || !heading) return;

    const sort = this.frame.querySelector("[data-sort-announcement]")?.dataset.sortAnnouncement;
    const message = sort && sort !== previousSort ? sort : heading.textContent.trim();
    if (region.textContent === message) return;

    // The form controller is replaced by Turbo. Only speak for the latest settled frame.
    setTimeout(() => {
      if (!heading.isConnected || !region.isConnected) return;
      const editing = [...this.frame.querySelectorAll('input[type="search"], input[type="text"]')]
        .some(input => input.value !== input.defaultValue);
      if (!editing) region.textContent = message;
    }, 350);
  }

  beforeFrameRender(event) {
    if (event.target !== this.frame || !this.frame.contains(this.element)) return;

    const incoming = new Map([...event.detail.newFrame.querySelectorAll("input, select, textarea")].map(input => [input.id, input]));
    const render = event.detail.render;
    event.detail.render = async (...args) => {
      const field = document.activeElement;
      const focusedInput = incoming.has(field?.id) && this.element.contains(field);
      const focusedSort = field?.matches('a[id^="applications-sort-"]') && this.frame.contains(field);
      const selection = focusedInput ? [field.selectionStart, field.selectionEnd, field.selectionDirection] : null;
      const pendingSearches = [...this.searchFields]
        .filter(input => incoming.has(input.id) && input.value !== incoming.get(input.id).value)
        .map(input => ({ id: input.id, value: input.value }));
      const previousSort = this.frame.querySelector("[data-sort-announcement]")?.dataset.sortAnnouncement;
      await render(...args);
      if (!pendingSearches.length) this.announceResults(previousSort);
      if (!focusedInput && !focusedSort && !pendingSearches.length) return;
      await new Promise(requestAnimationFrame);

      const searches = pendingSearches.map(({ id, value }) => {
        const replacement = document.getElementById(id);
        if (!replacement || !this.frame.contains(replacement)) return;
        replacement.value = value;
        return replacement;
      }).filter(Boolean);

      const replacement = (focusedInput || focusedSort) && document.getElementById(field.id);
      if (replacement && this.frame.contains(replacement) && [document.body, replacement].includes(document.activeElement)) {
        replacement.focus({ preventScroll: true });
        if (selection?.[0] != null) replacement.setSelectionRange(...selection);
      }
      searches[0]?.dispatchEvent(new Event("input", { bubbles: true }));
    };
  }
}
