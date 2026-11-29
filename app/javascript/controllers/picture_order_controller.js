import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  move(event) {
    const button = event.currentTarget
    const item = button.closest("[data-picture-order-item]")
    const step = Number(button.dataset.step)
    const neighbor = step < 0 ? item.previousElementSibling : item.nextElementSibling
    if (!neighbor) return

    const position = item.querySelector("[data-picture-order-position]")
    const neighborPosition = neighbor.querySelector("[data-picture-order-position]")
    const original = position.value
    position.value = neighborPosition.value
    neighborPosition.value = original
    if (step < 0) neighbor.before(item)
    else neighbor.after(item)
    button.focus()
  }
}
