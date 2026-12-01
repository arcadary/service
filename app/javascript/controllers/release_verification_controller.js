import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["version", "review"]

  pending = 0
  queue = Promise.resolve()

  selectStatus(event) {
    const cell = event.currentTarget.closest("[data-verification-layer]")
    const input = cell.querySelector("input")
    input.hidden = event.currentTarget.value !== "attention"
    if (input.hidden) input.value = ""
    this.enqueue(cell)
    if (!input.hidden) input.focus()
  }

  saveReason(event) {
    this.enqueue(event.currentTarget.closest("[data-verification-layer]"))
  }

  preventReviewWhileSaving(event) {
    if (this.pending > 0) event.preventDefault()
  }

  enqueue(cell) {
    const select = cell.querySelector("select")
    const input = cell.querySelector("input")
    const feedback = cell.querySelector('[role="status"]')
    const status = select.value
    const reason = status === "attention" ? input.value.trim() : ""
    if (status === "attention" && !reason) {
      feedback.textContent = "Enter a reason to save."
      return
    }

    this.pending += 1
    this.reviewTarget.disabled = true
    feedback.textContent = "Saving…"
    this.queue = this.queue.then(async () => {
      const current = () => select.value === status && input.value.trim() === reason
      try {
        if (cell.dataset.savedStatus !== status || cell.dataset.savedReason !== reason) {
          const response = await fetch(cell.closest("tr").dataset.verificationUrl, {
            method: "PATCH",
            headers: {
              "Accept": "application/json",
              "Content-Type": "application/json",
              "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content
            },
            body: JSON.stringify({ layer: cell.dataset.verificationLayer, status, reason, version: this.versionTarget.value })
          })
          const result = await response.json()
          if (!response.ok) throw new Error(result.error)

          this.versionTarget.value = result.version
          cell.dataset.savedStatus = status
          cell.dataset.savedReason = reason
        }
        if (current()) feedback.textContent = "Saved"
      } catch (error) {
        if (current()) {
          feedback.textContent = error instanceof SyntaxError ? "Could not save. Try again." : (error.message || "Could not save. Try again.")
          if (status !== "attention") {
            select.value = cell.dataset.savedStatus
            input.hidden = select.value !== "attention"
            input.value = cell.dataset.savedReason
          }
        }
      } finally {
        this.pending -= 1
        this.reviewTarget.disabled = this.pending > 0
      }
    })
  }
}
