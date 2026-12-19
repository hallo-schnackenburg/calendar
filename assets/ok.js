// The page /ok/ shows the message that the page before left in sessionStorage (title and text); without one it leads back to the calendar.
let flash = null
try {
  flash = JSON.parse(sessionStorage.getItem('flash'))
} catch {}
if (!flash?.title) {
  location.replace('/')
} else {
  document.querySelector('[data-flash-title]').textContent = flash.title
  document.querySelector('[data-flash-text]').textContent = flash.text || ''
  document.title = `${flash.title} – ${document.title.split(' – ').pop()}`
}
