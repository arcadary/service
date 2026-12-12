import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [
    "tab", "panel", "activeTab", "title", "about", "impact", "significance", "previewTitle",
    "previewAbout", "previewWhy", "previewImpact", "previewSignificance", "aboutCount", "whyCount"
  ]

  connect() {
    const tab = this.tabTargets.find((item) => item.id === `tab-${location.hash.slice(1)}`)
    if (tab) this.activate(tab)
    this.refresh()
  }

  selectTab(event) {
    this.activate(event.currentTarget)
    history.replaceState(history.state, "", `#${event.currentTarget.id.replace("tab-", "")}`)
  }

  moveTab(event) {
    const tabs = this.tabTargets
    const index = tabs.indexOf(event.target)
    const destinations = {
      ArrowLeft: (index + tabs.length - 1) % tabs.length,
      ArrowRight: (index + 1) % tabs.length,
      Home: 0,
      End: tabs.length - 1
    }
    if (!(event.key in destinations)) return

    event.preventDefault()
    const target = tabs[destinations[event.key]]
    target.click()
    target.focus()
  }

  activate(tab) {
    this.activeTabTarget.value = tab.id.replace("tab-", "")
    this.tabTargets.forEach((item) => {
      const active = item === tab
      item.setAttribute("aria-selected", active)
      item.tabIndex = active ? 0 : -1
    })
    this.panelTargets.forEach((panel) => {
      panel.hidden = panel.id !== tab.getAttribute("aria-controls")
      if (panel.hidden) panel.querySelectorAll("video").forEach((player) => player.pause())
    })
  }

  refresh() {
    const about = this.aboutTarget.value.trim()
    const impact = this.impactTarget.value.trim()
    const significance = this.significanceTarget.value.trim()
    this.previewTitleTarget.textContent = this.titleTarget.value || "Game title"
    this.previewAboutTarget.textContent = about || "About text appears here."
    this.previewImpactTarget.textContent = impact
    this.previewSignificanceTarget.textContent = significance || (impact ? "" : "Why it matters appears here.")
    this.count(about, this.aboutCountTarget, this.previewAboutTarget, 300, 3)
    const { characterLimit, lineLimit } = this.whyCountTarget.dataset
    this.count([impact, significance].filter(Boolean).join(" "), this.whyCountTarget, this.previewWhyTarget, Number(characterLimit), Number(lineLimit))
  }

  count(text, counter, preview, characterLimit, lineLimit) {
    const characters = Array.from(text).length
    const tooLong = characters > characterLimit || text.split("\n").length > lineLimit
    const clipped = preview.scrollHeight > preview.clientHeight
    counter.textContent = `${characters}/${characterLimit} characters${clipped ? ` · Preview cuts after line ${lineLimit}` : ""}`
    counter.classList.toggle("text-danger", tooLong || clipped)
  }
}
