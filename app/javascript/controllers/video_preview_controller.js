import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["chapter", "player"]

  toggle() {
    if (this.element.open) {
      if (!this.playerTarget.hasAttribute("src")) this.selectChapter()
    } else {
      this.playerTarget.pause()
    }
  }

  selectChapter() {
    this.playerTarget.src = this.chapterTarget.value
  }
}
