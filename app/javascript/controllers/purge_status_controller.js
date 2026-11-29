import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["failure"]
  static values = { url: String, state: String }

  connect() {
    if (this.stateValue === "pending") this.timer = setTimeout(() => this.poll(), 1200)
  }

  disconnect() {
    clearTimeout(this.timer)
    this.request?.abort()
  }

  dismiss() {
    this.failureTarget.hidden = true
  }

  async poll() {
    this.request = new AbortController()
    try {
      const response = await fetch(this.urlValue, { cache: "no-store", signal: this.request.signal })
      if (!response.ok) return
      const state = await response.text()
      if (state === "failed") this.failureTarget.hidden = false
      if (state === "pending") this.timer = setTimeout(() => this.poll(), 2000)
    } catch (error) {
      if (error.name !== "AbortError") this.timer = setTimeout(() => this.poll(), 5000)
    }
  }
}
