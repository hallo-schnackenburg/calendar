// The form "Termin vorschlagen": it is sent to the Worker of the editor (/api, the same address: a Pages Function passes it on) as the signed-in person.
// The sign-in service is asked who is there (the cookie goes along): without a person the button reads "Anmelden", and what was typed stays in this
// browser until the person is back. What was sent becomes a submission (a Fassung) that the editors look at; nothing is public before they accept it.
(() => {
  const form = document.querySelector('form.suggest')
  if (!form) return
  const id = form.dataset.id
  const known = JSON.parse(form.dataset.known || '{"places":[],"organizers":[]}')
  const DRAFT = 'suggest-draft'
  const send = form.querySelector('.send .button')
  const problem = form.querySelector('.problem')
  const nav = document.querySelector('.account')
  const back = encodeURIComponent(location.href)
  let me = null

  const grow = (area) => {
    area.style.height = 'auto'
    area.style.height = `${area.scrollHeight}px`
  }
  form.querySelectorAll('textarea.grow').forEach((area) => {
    area.addEventListener('input', () => grow(area))
    // Return ends the text of a title (one line) like everywhere: it sends.
    if (area.name === 'title') area.addEventListener('keydown', (event) => { if (event.key === 'Enter') { event.preventDefault(); form.requestSubmit() } })
  })

  // --- times: typed as 19, 1930, 19.30 or 19:30 and shown as 19:30 (the list offers the full hours) ---
  const clock = (text) => {
    const found = text.trim().replace(/\s*uhr$/i, '').match(/^(\d{1,2})(?:[:.]?(\d{2}))?$/)
    if (!found) return null
    const [hour, minute] = [Number(found[1]), Number(found[2] ?? 0)]
    return hour < 24 && minute < 60 ? `${String(hour).padStart(2, '0')}:${String(minute).padStart(2, '0')}` : null
  }
  for (const input of [form.start_time, form.end_time]) {
    input.addEventListener('change', () => { const value = clock(input.value); if (value) input.value = value; store() })
  }

  // --- the end: one more row of the same kind, opened with the "+" behind the time ---
  const endRow = form.querySelector('#end-row')
  const toggleEnd = form.querySelector('#add-end')
  const startLabel = form.querySelector('#start-label')
  const setEnd = (open) => {
    endRow.hidden = !open
    startLabel.textContent = open ? 'Beginn' : 'Datum'
    toggleEnd.textContent = open ? '\u2212' : '+'
    toggleEnd.setAttribute('aria-label', open ? 'Ende entfernen' : 'Ende hinzufügen')
    toggleEnd.title = toggleEnd.getAttribute('aria-label')
    toggleEnd.setAttribute('aria-expanded', String(open))
  }
  toggleEnd.addEventListener('click', () => {
    const open = endRow.hidden
    // A closed end is no end: what was typed there is gone with it.
    if (!open) { form.end_day.value = ''; form.end_time.value = ''; store() }
    setEnd(open)
    if (open) form.end_day.focus()
  })

  // --- lists: one field, and a "+" for another one (up to a maximum) ---
  const groups = [...form.querySelectorAll('.group')]
  const fieldsOf = (group) => [...group.querySelectorAll('.items input')]
  const addField = (group, value = '') => {
    const items = group.querySelector('.items')
    const first = items.firstElementChild
    const input = first.cloneNode()
    input.id = `${group.dataset.list}-${items.children.length}`
    input.value = value
    items.append(input)
    if (items.children.length >= Number(group.dataset.max)) group.querySelector('.add').hidden = true
    return input
  }
  for (const group of groups) group.querySelector('.add').addEventListener('click', () => addField(group).focus())

  // --- what is typed stays until it is sent ---
  const read = () => ({
    title: form.title.value,
    start_day: form.start_day.value,
    start_time: form.start_time.value,
    end_day: form.end_day.value,
    end_time: form.end_time.value,
    description: form.description.value,
    lists: Object.fromEntries(groups.map((group) => [group.dataset.list, fieldsOf(group).map((input) => input.value)])),
  })
  const store = () => { try { localStorage.setItem(DRAFT, JSON.stringify(read())) } catch {} }
  try {
    const draft = JSON.parse(localStorage.getItem(DRAFT))
    if (draft) {
      for (const name of ['title', 'start_day', 'start_time', 'end_day', 'end_time', 'description']) form[name].value = draft[name] ?? ''
      if (draft.end_day || draft.end_time) setEnd(true)
      for (const group of groups) {
        const values = draft.lists?.[group.dataset.list] ?? []
        values.forEach((value, index) => (index === 0 ? (fieldsOf(group)[0].value = value) : addField(group, value)))
      }
    }
  } catch {}
  // Without a day typed before, today's (in Berlin) is there: no placeholder letters, and most dates are soon.
  if (!form.start_day.value) form.start_day.value = new Intl.DateTimeFormat('sv-SE', { timeZone: 'Europe/Berlin' }).format(new Date())
  form.querySelectorAll('textarea.grow').forEach(grow)
  form.addEventListener('input', store)

  const say = (text) => {
    problem.textContent = text
    problem.hidden = !text
  }

  // --- who is there ---
  fetch(`${id}/session`, { credentials: 'include' })
    .then((response) => (response.ok ? response.json() : null))
    .catch(() => null)
    .then((person) => {
      me = person
      if (!me) {
        send.textContent = 'Anmelden'
        return
      }
      if (!nav) return
      const out = Object.assign(document.createElement('button'), { textContent: 'Abmelden', type: 'button' })
      out.addEventListener('click', () => fetch(`${id}/logout`, { method: 'POST', credentials: 'include' }).finally(() => location.reload()))
      nav.replaceChildren(out)
    })

  // --- sending ---
  const named = (value) => value.trim().replace(/\s+/g, ' ')
  const pickOf = (list, value) => {
    const name = named(value)
    if (!name) return []
    const same = known[list].find((entry) => entry.name.toLowerCase() === name.toLowerCase())
    return [same ? { id: same.id } : { name }]
  }
  const body = () => {
    const values = read()
    values.start_time = clock(values.start_time) ?? values.start_time
    values.end_time = clock(values.end_time) ?? values.end_time
    const start = values.start_day ? values.start_day + (values.start_time ? `T${values.start_time}` : '') : ''
    // A time without a day of its own is a time on the first day.
    const endDay = values.end_day || (values.end_time ? values.start_day : '')
    const end = endDay ? endDay + (values.end_time ? `T${values.end_time}` : '') : ''
    return {
      title: named(values.title),
      start,
      ...(end ? { end } : {}),
      places: values.lists.places.flatMap((value) => pickOf('places', value)),
      organizers: values.lists.organizers.flatMap((value) => pickOf('organizers', value)),
      ...(values.description.trim() ? { description: values.description } : {}),
    }
  }
  const invalid = (field, text) => {
    field.setAttribute('aria-invalid', 'true')
    field.addEventListener('input', () => field.removeAttribute('aria-invalid'), { once: true })
    field.focus()
    say(text)
  }

  const call = async (retried = false) => {
    const response = await fetch('/api/suggestions/event', { method: 'POST', credentials: 'same-origin', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body()) })
    // A token that has run out is renewed once by the service, then the call is repeated.
    if (response.status === 401 && !retried && (await fetch(`${id}/session`, { credentials: 'include' }).then((r) => r.ok).catch(() => false))) return call(true)
    const data = await response.json().catch(() => null)
    if (!response.ok) throw Object.assign(new Error(data?.error || `Fehler ${response.status}`), { status: response.status })
    return data
  }

  form.addEventListener('submit', async (event) => {
    event.preventDefault()
    say('')
    if (!me) {
      store()
      location.href = `${id}/?return=${back}`
      return
    }
    const data = body()
    if (!data.title) return invalid(form.title, 'Der Titel fehlt.')
    if (!data.start) return invalid(form.start_day, 'Der Beginn fehlt.')
    for (const field of [form.start_time, form.end_time]) if (field.value.trim() && !clock(field.value)) return invalid(field, 'Die Uhrzeit ist ungültig.')
    send.disabled = true
    send.setAttribute('aria-busy', 'true')
    try {
      await call()
      try { localStorage.removeItem(DRAFT) } catch {}
      // like a flash message: the page /ok/ shows it once and knows nothing about what was sent
      try { sessionStorage.setItem('flash', JSON.stringify({ title: 'Vielen Dank!', text: 'Dein Terminvorschlag wird geprüft und baldmöglichst veröffentlicht.' })) } catch {}
      location.assign('/ok/')
      return
    } catch (error) {
      say(error.message)
      send.disabled = false
      send.removeAttribute('aria-busy')
    }
  })
})()
