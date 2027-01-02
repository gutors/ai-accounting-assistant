export function formatDate(iso) {
  const [ year, month, day ] = iso.split("-")
  if (!day) return iso
  return `${day}/${month}/${year}`
}

export function escapeHtml(value) {
  return String(value || "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
}

export function showNotice(message) {
  const node = document.querySelector("[data-notice=error]")
  if (!node) return
  node.hidden = false
  node.textContent = message
}

export function showToast(message, kind = "error") {
  const host = document.getElementById("toast-host")
  if (!host) return
  const error = kind === "error"
  const persist = kind === "progress"
  const fill = error ? "bg-margem" : "bg-caixa"
  host.innerHTML = `
    <div data-controller="toast" data-toast data-toast-kind="${escapeHtml(kind)}" data-toast-timeout-ms="${persist ? "0" : "5000"}" role="${error ? "alert" : "status"}" class="flex items-start justify-between gap-4 ${fill} px-5 py-3 text-white md:px-8">
      <p>${escapeHtml(message)}</p>
      <button type="button" class="shrink-0 underline underline-offset-2 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-white" data-action="toast#dismiss">Fechar</button>
    </div>
  `
}
