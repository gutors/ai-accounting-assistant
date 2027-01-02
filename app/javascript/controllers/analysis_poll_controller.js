import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = {
    intervalMs: { type: Number, default: 2000 }
  }

  connect() {
    this.timer = setTimeout(() => {
      if (window.Turbo) {
        window.Turbo.visit(window.location.href, { action: "replace" })
      } else {
        window.location.reload()
      }
    }, this.intervalMsValue)
  }

  disconnect() {
    if (this.timer) {
      clearTimeout(this.timer)
      this.timer = null
    }
  }
}
