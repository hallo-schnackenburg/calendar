# calendar

The calendar of Schnackenburg as a small static site: all dates still to come as a list, a page of its own for each date (`/termine/<title>-<day>/`, with the programme, place, organizers and links, and a `termin.ics` to add just that date to a calendar), and the feed `kalender.ics` for calendar programs. A client of `calendar.json`, which the CI of the data repository makes from its events (editor: `core/src/calendar.ts`) and keeps on the branch `artifacts`.

```sh
bundle install
bin/serve [ref]  # ref: a branch, tag, commit or pull request (pr/12) of the data repo instead of its checkout; makes tmp/calendar.json from the local data, builds into _site/, serves http://localhost:4002/, rebuilds on changes; pulls the data repository every 30 s (`PULL_INTERVAL`, 0 = off)
bin/build        # build only (needs tmp/calendar.json or CALENDAR_FILE)
bin/data [ref]   # makes tmp/calendar.json from the local data (or ref)
ruby test/calendar_test.rb
```

Settings (environment variables):

| Variable        | Default                              | Purpose |
|-----------------|--------------------------------------|---------|
| `CALENDAR_FILE` | `tmp/calendar.json`                  | `calendar.json` of the data repository |
| `OUT_DIR`       | `_site`                              | where the site is written |
| `BASE_URL`      | `https://kalender.schnackenburg.de`  | canonical URLs, the feed |
| `SITE_NAME`     | `Schnackenburg Kalender`             | title of the site and the feed |
| `TODAY`         | today in Berlin                      | the day the list is cut at (`2026-12-09`) |
| `NOINDEX`       | –                                    | `1`: not for search engines (meta tag and `_headers`); the build workflow sets it for everything but the production data |
| `CONTENTS_DIR`  | `../database/dev`                    | data for `bin/data` and `bin/serve` |
| `CONTENTS_REF`  | –                                    | the same as the argument `ref` |
| `EDITOR_DIR`    | `../editor`                          | the editor repo for `bin/data` (needs its `npm install`) |
| `PORT`          | `4002`                               | local server port |

The list is cut at the day of the build, so the site is made again every night (`schedule` in `.github/workflows/build.yml`; it builds the data repository named in the repository variable `SCHEDULE_SOURCE` and the production repository if it is not set, so it fails every night as long as that is not in use).

Layout: `lib/calendar.rb` (loading, texts, feed, build), `templates/` (ERB: `layout`, `index`, `not_found`), `assets/style.css`.
