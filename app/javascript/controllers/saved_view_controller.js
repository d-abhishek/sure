import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  static targets = [
    "period",
    "dates",
    "measure",
    "netHelp",
    "contributionHelp",
    "types",
  ];

  connect() {
    this.refresh();
  }

  filterCategories({ target }) {
    const term = target.value.trim().toLocaleLowerCase();
    for (const label of target.closest("details").querySelectorAll("label")) {
      label.classList.toggle(
        "hidden",
        !label.textContent.toLocaleLowerCase().includes(term),
      );
    }
  }

  refresh() {
    const contributions = this.measureTarget.value === "contributions";
    this.netHelpTarget.hidden = this.measureTarget.value !== "net";
    this.contributionHelpTarget.hidden = !contributions;
    this.typesTarget.hidden = contributions;
    this.datesTarget.classList.toggle(
      "hidden",
      this.periodTarget.value !== "custom",
    );
  }
}
