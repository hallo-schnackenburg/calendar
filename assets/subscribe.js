// "Abonnieren" opens the choice of calendar apps; without script the link itself subscribes in Apple Calendar.
const dialog = document.getElementById('subscribe')
document.querySelector('[data-subscribe]')?.addEventListener('click', (event) => {
  event.preventDefault()
  dialog.showModal()
  dialog.focus() // the dialog itself, so no ring sits on the first button; Tab still reaches the choices
})
dialog.addEventListener('click', (event) => { if (event.target === dialog) dialog.close() })
