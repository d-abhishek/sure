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
    "outdated",
  ];

  connect() {
    this.refresh();
    // Row controllers have their own Stimulus scope. Listen on the form
    // directly so edits inside those nested scopes also invalidate the totals.
    if (this.hasPreviewTarget) {
      this.onEdit = this.invalidate.bind(this);
      this.element.addEventListener("input", this.onEdit);
      this.element.addEventListener("change", this.onEdit);
    }
  }

  disconnect() {
    if (!this.onEdit) return;
    this.element.removeEventListener("input", this.onEdit);
    this.element.removeEventListener("change", this.onEdit);
  }

  invalidate(event) {
    const name = event.target.name || "";
    if (!name.startsWith("plan[") && name !== "starts") return;

    for (const preview of this.previewTargets) preview.hidden = true;
    this.outdatedTarget.hidden = false;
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
      this.carryTarget.classList.toggle("hidden", unit === "shared");
    }
  }
}
