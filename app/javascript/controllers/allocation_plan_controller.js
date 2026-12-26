import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  static targets = [
    "basis",
    "fixed",
    "sources",
    "carry",
    "group",
    "range",
    "scope",
    "extras",
    "preview",
    "status",
    "rollover",
    "options",
    "repeat",
  ];

  connect() {
    this.refresh();
    // Row controllers have their own Stimulus scope. Listen on the form
    // directly so edits inside those nested scopes also invalidate the totals.
    if (this.hasStatusTarget) {
      this.onEdit = this.queueUpdate.bind(this);
      this.element.addEventListener("input", this.onEdit);
      this.element.addEventListener("change", this.onEdit);
    }
  }

  disconnect() {
    clearTimeout(this.timer);
    this.request?.abort();
    if (!this.onEdit) return;
    this.element.removeEventListener("input", this.onEdit);
    this.element.removeEventListener("change", this.onEdit);
  }

  queueUpdate(event) {
    // Number fields emit change on blur, including when a submit button
    // receives focus. Their input events already queued the calculation.
    if (event.type === "change" && event.target.matches("input")) return;
    const name = event.target.name || "";
    if (!name.startsWith("plan[") && name !== "starts") return;

    for (const preview of this.previewTargets) preview.hidden = true;
    clearTimeout(this.timer);
    this.request?.abort();
    this.statusTarget.textContent = this.statusTarget.dataset.loading;
    this.timer = setTimeout(() => this.updateTotals(), 250);
  }

  async updateTotals() {
    this.request = new AbortController();
    const { signal } = this.request;
    const body = new FormData(this.element);
    body.set("live", "1");
    body.set("preview", "1");
    try {
      const response = await fetch(this.element.action, {
        method: "POST",
        headers: { Accept: "application/json" },
        body,
        signal,
      });
      if (!response.ok) throw new Error("Calculation failed");
      const { totals, errors } = await response.json();
      if (signal.aborted) return;
      this.renderTotals(totals);
      this.statusTarget.textContent = errors.join(" ");
    } catch {
      if (signal.aborted) return;
      this.renderTotals({});
      this.statusTarget.textContent = this.statusTarget.dataset.failure;
    }
  }

  renderTotals(totals) {
    for (const output of this.element.querySelectorAll("[data-plan-total]")) {
      const key = output.dataset.planTotal;
      output.textContent = totals[key] ?? "";
      if (["income", "remaining", "outside"].includes(key)) {
        output.parentElement.hidden = !totals[key];
      }
    }
  }

  filter(event) {
    const term = event.target.value.trim().toLocaleLowerCase();
    for (const group of this.groupTargets) {
      const match = Array.from(group.querySelectorAll("legend")).some(
        (legend) => legend.textContent.toLocaleLowerCase().includes(term),
      );
      group.classList.toggle("hidden", !match);
      const details = group.querySelector("details");
      if (details && match && term) details.open = true;
    }
  }

  refresh() {
    if (this.hasRangeTarget) {
      this.repeatTarget.hidden = this.scopeTarget.value !== "repeat";
      this.rangeTarget.classList.toggle(
        "hidden",
        this.scopeTarget.value !== "range",
      );
    }
    const unit = this.basisTarget.value;
    if (this.hasSourcesTarget) {
      this.sourcesTarget.classList.toggle(
        "hidden",
        !["selected", "except", "expected"].includes(unit),
      );
      this.extrasTarget.classList.toggle("hidden", unit !== "selected");
      this.fixedTarget.classList.toggle(
        "hidden",
        !["fixed", "expected"].includes(unit),
      );
    } else {
      this.fixedTarget.classList.toggle("hidden", unit === "shared");
      this.optionsTarget.hidden = !this.rolloverTarget.checked;
      this.carryTarget.classList.toggle("hidden", unit === "shared");
    }
  }
}
