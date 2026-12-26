import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  static targets = ["period", "dates"];

  connect() {
    this.refresh();
  }

  refresh() {
    this.datesTarget.classList.toggle(
      "hidden",
      this.periodTarget.value !== "custom",
    );
  }
}
