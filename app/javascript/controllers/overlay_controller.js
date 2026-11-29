import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  open(event) {
    document.getElementById(event.currentTarget.dataset.overlayId)?.showModal()
  }

  close(event) {
    event.currentTarget.closest("dialog").close()
  }

  shortcut(event) {
    event.preventDefault()
    const dialog = this.element.querySelector("dialog")
    if (!dialog.open && !document.querySelector("dialog[open]")) dialog.showModal()
  }
}
