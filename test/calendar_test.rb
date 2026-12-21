require "minitest/autorun"
require "tmpdir"
require_relative "../lib/calendar"

class CalendarTest < Minitest::Test
  def event(id, title, start, finish: nil, note: nil, places: [], parts: [])
    { "id" => id, "title" => title, "start" => start, "end" => finish, "note" => note, "places" => places, "parts" => parts }.compact
  end

  def feed(*events)
    Calendar::Feed.new("version" => 1, "generated" => "2026-12-09T21:00:00.000Z", "from" => "2026-01-01", "to" => "2027-12-31", "events" => events)
  end

  MARKT = ["markt", "Wochenmarkt", "2026-12-12T14:00"].freeze
  PLACE = [{ "id" => "p", "name" => "Marktplatz" }].freeze

  def test_days_text
    day = ->(start, finish = nil) { Calendar.days_text(Calendar::Entry.new(start: start, end: finish)) }
    assert_equal "Freitag, 17. Juli", day.("2026-07-17")
    assert_equal "Freitag, 17. – Sonntag, 19. Juli", day.("2026-07-17T16:00", "2026-07-19")
    assert_equal "Donnerstag, 30. Juli – Sonntag, 2. August", day.("2026-07-30", "2026-08-02")
  end

  def test_time_text
    assert_equal "16:00 Uhr", Calendar.time_text("2026-12-12T16:00")
    assert_equal "16:00–18:00 Uhr", Calendar.time_text("2026-12-12T16:00", "2026-12-12T18:00")
    assert_equal "16:00 Uhr", Calendar.time_text("2026-12-12T16:00", "2026-12-13T02:00")
    assert_nil Calendar.time_text("2026-12-12")
  end

  def test_upcoming_keeps_what_still_goes_on_today
    f = feed(event("a", "Vorbei", "2026-12-01"), event("b", "Läuft", "2026-12-08", finish: "2026-12-10"), event("c", "Kommt", "2026-12-20"))
    assert_equal %w[Läuft Kommt], f.upcoming(Date.new(2026, 12, 9)).map(&:title)
  end

  def test_a_date_that_began_before_this_month_is_in_this_month
    f = feed(event("a", "Läuft", "2026-11-28", finish: "2026-12-12"), event("b", "Später", "2027-01-05"))
    months = f.months(Date.new(2026, 12, 9))
    assert_equal [Date.new(2026, 12, 1), Date.new(2027, 1, 1)], months.map(&:first)
    assert_equal ["Läuft"], months.first.last.map(&:title)
  end

  def build(feed_json, env = {})
    Dir.mktmpdir do |dir|
      out = File.join(dir, "_site")
      Calendar::Builder.new(Calendar::Config.new({ "OUT_DIR" => out, "TODAY" => "2026-12-09", "BASE_URL" => "https://k.example.de/" }.merge(env)), feed: Calendar::Feed.new(feed_json)).call
      return Dir[File.join(out, "**", "*")].select { |f| File.file?(f) }.to_h { |f| [f.sub("#{out}/", ""), File.read(f)] }
    end
  end

  def json(*events) = { "version" => 1, "generated" => "2026-12-09T21:00:00.000Z", "from" => "2026-01-01", "to" => "2027-12-31", "events" => events }

  def test_build_writes_page_feed_and_assets
    capture_io { @files = build(json(event(*MARKT, places: PLACE, note: "jeden Samstag"))) }
    assert_equal %w[404.html index.html kalender.ics ok.js ok/index.html style.css subscribe.js suggest.js termine/wochenmarkt-2026-12-12/index.html termine/wochenmarkt-2026-12-12/termin.ics vorschlagen/index.html], @files.keys.reject { |k| k.start_with?("shared/") }.sort
    assert_includes @files.keys, "shared/components.css"
    assert_includes @files["index.html"], 'href="/termine/wochenmarkt-2026-12-12/"'
    assert_includes @files["index.html"], "chip chip--accent"
    refute_includes @files["index.html"], "<details"
    page = @files["index.html"]
    refute_includes page, "<h2"
    assert_includes page, "Stand 09.12.2026"
    assert_includes page, "<h1>Kalender</h1>"
    assert_includes page, "Samstag, 12. Dezember · 14:00 Uhr"
    assert_includes page, "Marktplatz · jeden Samstag"
    assert_includes page, "Samstag, 12. Dezember · 14:00 Uhr · Marktplatz · jeden Samstag"
    assert_includes page, "webcal://k.example.de/kalender.ics"
    assert_includes page, "https://www.google.com/calendar/render?cid=webcal%3A%2F%2Fk.example.de%2Fkalender.ics"
    refute_includes page, "noindex"
    refute_includes page, "build-toggle"
    capture_io { @test = build(json(event(*MARKT, places: PLACE)), "NOINDEX" => "1") }
    assert_match(/Gebaut am \d\d\.\d\d\.\d{4}, \d\d:\d\d · Code \w+ · Daten unbekannt/, @test["index.html"])
    assert_includes @test["index.html"], "build-toggle"
  end

  def test_programme_shows_the_weekday_once_per_day
    parts = [{ "id" => "x", "title" => "Eröffnung", "start" => "2026-12-12T16:00" }, { "id" => "y", "title" => "Umzug", "start" => "2026-12-12T18:00", "end" => "2026-12-12T19:30" }]
    capture_io { @files = build(json(event("fest", "Lichterfest", "2026-12-12", finish: "2026-12-13", parts: parts))) }
    page = @files["termine/lichterfest-2026-12-12/index.html"]
    assert_equal 1, page.scan(%(<th scope="row">Samstag</th>)).size
    assert_includes page, "18:00–19:30 Uhr"
    refute_includes @files["index.html"], "Umzug"
  end

  def test_texts_are_escaped
    capture_io { @files = build(json(event("a", "<b>A&B</b>", "2026-12-12"))) }
    assert_includes @files["index.html"], "&lt;b&gt;A&amp;B&lt;/b&gt;"
  end

  def test_no_dates_says_so
    capture_io { @files = build(json) }
    assert_includes @files["index.html"], "Keine Termine."
  end

  def test_noindex_for_test_deployments
    capture_io { @files = build(json(event(*MARKT)), "NOINDEX" => "1") }
    assert_includes @files["index.html"], 'name="robots" content="noindex, nofollow"'
    assert_includes @files["_headers"], "X-Robots-Tag: noindex"
  end

  def test_ics_has_dates_parts_and_escapes
    parts = [{ "id" => "x", "title" => "Eröffnung", "start" => "2026-12-12T16:00" }]
    capture_io { @files = build(json(event("fest", "Fest, groß; schön", "2026-12-12", finish: "2026-12-13", places: PLACE, parts: parts), event(*MARKT))) }
    ics = @files["kalender.ics"]
    assert ics.end_with?("END:VCALENDAR\r\n")
    assert_includes ics, "REFRESH-INTERVAL;VALUE=DURATION:PT15M\r\n"
    assert_includes ics, "X-PUBLISHED-TTL:PT15M\r\n"
    assert_includes @files["index.html"], 'href="webcal://k.example.de/kalender.ics"'
    assert_includes ics, "SUMMARY:Fest\\, groß\\; schön"
    assert_includes ics, "DTSTART;VALUE=DATE:20261212"
    assert_includes ics, "DTEND;VALUE=DATE:20261214"
    assert_includes ics, "DTSTART;TZID=Europe/Berlin:20261212T140000"
    assert_includes ics, "UID:fest-20261212@k.example.de"
    assert_includes ics, "RELATED-TO;RELTYPE=PARENT:fest-20261212@k.example.de"
    assert_includes ics, "LOCATION:Marktplatz"
    assert ics.split("\r\n").all? { |l| l.bytesize <= 75 }
  end

  def test_berlin_today_does_not_change_the_zone_of_the_process
    before = ENV["TZ"]
    assert_kind_of Date, Calendar.berlin_today
    before.nil? ? assert_nil(ENV["TZ"]) : assert_equal(before, ENV["TZ"])
  end
  def test_favicon_has_the_colour_of_the_environment
    { {} => "calendar-local", { "ENVIRONMENT" => "dev" } => "calendar-dev", { "ENVIRONMENT" => "production" } => "calendar" }.each do |env, icon|
      capture_io { @files = build(json(event(*MARKT)), env) }
      assert_includes @files["index.html"], %(href="/shared/icons/#{icon}.svg")
      assert_includes @files["index.html"], %(rel="apple-touch-icon" href="/shared/icons/#{icon}.png")
    end
    %w[calendar calendar-local calendar-dev calendar-test].flat_map { |i| ["#{i}.svg", "#{i}.png"] }.each { |f| assert File.exist?(File.join(Calendar::ROOT, "assets", "shared", "icons", f)), f }
  end


  def test_detail_page_and_single_ics
    full = event(*MARKT, places: [{ "id" => "p", "name" => "Marktplatz", "address" => "Am Markt 1" }], note: "jeden Samstag")
    full.merge!("description" => "Erster Absatz.\n\nZweiter <Absatz>.", "organizers" => [{ "id" => "o", "name" => "Gilde" }],
                "links" => [{ "label" => "Programm", "url" => "https://example.org/p" }])
    capture_io { @files = build(json(full, event("markt", "Wochenmarkt", "2026-12-12T14:00"))) }
    assert_equal %w[wochenmarkt-2026-12-12 wochenmarkt-2026-12-12-2], @files.keys.grep(%r{index\.html}).filter_map { |k| k[%r{termine/(.+)/}, 1] }
    page = @files["termine/wochenmarkt-2026-12-12/index.html"]
    assert_includes page, "<h1>Wochenmarkt</h1>"
    assert_includes page, "Marktplatz, Am Markt 1"
    assert_includes page, "Gilde"
    assert_includes page, "<p>Zweiter &lt;Absatz&gt;.</p>"
    assert_includes page, 'href="https://example.org/p">Programm'
    assert_includes page, 'href="/termine/wochenmarkt-2026-12-12/termin.ics"'
    assert_includes page, "← Zum Kalender"
    ics = @files["termine/wochenmarkt-2026-12-12/termin.ics"]
    assert_equal 1, ics.scan("BEGIN:VEVENT").size
    refute_includes ics, "X-WR-CALNAME"
    assert_equal 2, @files["kalender.ics"].scan("BEGIN:VEVENT").size
  end

  def test_form_to_suggest_a_date_with_known_places_and_the_sign_in
    full = event(*MARKT, places: [{ "id" => "p", "name" => "Marktplatz" }])
    full["organizers"] = [{ "id" => "o", "name" => "Gilde" }]
    capture_io { @files = build(json(full, event("markt", "Zweiter", "2026-12-12T14:00", places: [{ "id" => "p", "name" => "Marktplatz" }])), "ID_BASE_URL" => "https://id.example.de/") }
    page = @files["vorschlagen/index.html"]
    assert_includes page, "<h1>Termin vorschlagen</h1>"
    assert_equal 1, page.scan('<option value="Marktplatz">').size
    assert_includes page, '<option value="Gilde">'
    assert_includes page, 'data-id="https://id.example.de"'
    assert_includes page, 'href="https://id.example.de/?return=https%3A%2F%2Fk.example.de%2Fvorschlagen%2F">Anmelden'
    assert_includes page, '<script src="/suggest.js" defer></script>'
    assert_includes @files["index.html"], 'href="/vorschlagen/" aria-label="Termin vorschlagen"'
    refute_includes @files["index.html"], "suggest.js"
    ok = @files["ok/index.html"]
    assert_includes ok, '<meta name="robots" content="noindex, nofollow">'
    assert_includes ok, '<script src="/ok.js" defer></script>'
    assert_includes ok, "data-flash-title"
    refute_includes @files["termine/wochenmarkt-2026-12-12/index.html"], 'class="account"'
  end

  def test_map_from_cached_tiles
    location = { "lat" => 53.0175568, "lon" => 11.5 }
    x, y = Calendar::Map.position(location["lat"], location["lon"])
    assert_in_delta 2.0 ** 16 * (11.5 + 180) / 360, x, 1e-6
    place = [{ "id" => "p", "name" => "Marktplatz", "location" => location }]
    Dir.mktmpdir do |cache|
      (x.floor - 2..x.floor + 2).each do |tx|
        (y.floor - 1..y.floor + 1).each do |ty|
          FileUtils.mkdir_p(File.join(cache, "16", tx.to_s))
          File.write(File.join(cache, "16", tx.to_s, "#{ty}.png"), "png")
        end
      end
      env = { "TILES_DIR" => cache, "FETCH_TILES" => "0" }
      capture_io { @files = build(json(event(*MARKT, places: place)), env) }
      page = @files["termine/wochenmarkt-2026-12-12/index.html"]
      assert_equal 15, page.scan(%r{<img src="/karten/16/}).size
      assert_includes page, "<a href=\"https://www.openstreetmap.org/copyright\" target=\"_blank\" rel=\"noopener\">OpenStreetMap</a> ©"
      assert_includes page, "mlat=53.0175568"
      assert_equal 15, @files.keys.count { |k| k.start_with?("karten/16/") }
      refute_includes @files["index.html"], "karten/"
    end
  end

  def test_no_map_without_coordinates_or_tiles
    capture_io { @files = build(json(event(*MARKT, places: PLACE))) }
    refute_includes @files["termine/wochenmarkt-2026-12-12/index.html"], "map-box"
    place = [{ "id" => "p", "name" => "Marktplatz", "location" => { "lat" => 53.0, "lon" => 11.5 } }]
    Dir.mktmpdir do |cache|
      capture_io { @files = build(json(event(*MARKT, places: place)), "TILES_DIR" => cache, "FETCH_TILES" => "0") }
      refute_includes @files["termine/wochenmarkt-2026-12-12/index.html"], "map-box"
    end
  end

  # A database as editor/core/scripts/sqlite-write.ts makes it, with the tables the site reads.
  def make_database(dir, events = [])
    require "sqlite3"
    path = File.join(dir, "entries.sqlite")
    db = SQLite3::Database.new(path)
    db.execute("PRAGMA user_version = 3")
    db.execute_batch(<<~SQL)
      CREATE TABLE dates (entry TEXT NOT NULL, title TEXT NOT NULL, start TEXT NOT NULL, "end" TEXT, note TEXT, data TEXT NOT NULL);
      CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
      INSERT INTO meta VALUES ('generated', '2026-12-09T21:00:00.000Z');
    SQL
    events.each { |e| db.execute("INSERT INTO dates VALUES (?, ?, ?, ?, NULL, ?)", [e["id"], e["title"], e["start"], e["end"], JSON.generate(e)]) }
    db.close
    path
  end

  def test_the_feed_is_made_from_the_dates_of_the_database
    Dir.mktmpdir do |dir|
      path = make_database(dir, [event("b", "Später", "2026-12-20T10:00", places: PLACE), event(*MARKT)])
      feed = Calendar::Feed.from_database(path)
      assert_equal %w[Wochenmarkt Später], feed.events.map(&:title)
      assert_equal "Marktplatz", feed.events.last.places.first["name"]
      assert_equal "2026-12-09T21:00:00.000Z", feed.generated
    end
  end

  def test_a_database_without_dates_gives_a_calendar_without_dates
    Dir.mktmpdir do |dir|
      out = File.join(dir, "_site")
      capture_io { Calendar::Builder.new(Calendar::Config.new("DATABASE_FILE" => make_database(dir), "OUT_DIR" => out, "TODAY" => "2026-12-09")).call }
      assert File.exist?(File.join(out, "index.html"))
      assert_includes File.read(File.join(out, "kalender.ics")), "END:VCALENDAR"
    end
  end

  def test_a_missing_database_is_an_error
    error = assert_raises(RuntimeError) { Calendar::Feed.from_database("/nonexistent/entries.sqlite") }
    assert_includes error.message, "does not exist"
  end

  def test_a_database_of_another_version_is_an_error
    Dir.mktmpdir do |dir|
      path = make_database(dir)
      SQLite3::Database.new(path) { |db| db.execute("PRAGMA user_version = 1") }
      error = assert_raises(RuntimeError) { Calendar::Feed.from_database(path) }
      assert_includes error.message, "has version 1"
    end
  end
  def test_page_views_are_counted_only_with_a_valid_token
    capture_io { @files = build(json(event(*MARKT)), "WEB_ANALYTICS_TOKEN" => "0123456789abcdef0123456789abcdef") }
    assert_includes @files["index.html"], %(data-cf-beacon='{"token": "0123456789abcdef0123456789abcdef"}')
    assert_includes @files["termine/wochenmarkt-2026-12-12/index.html"], "cloudflareinsights"
    capture_io { @files = build(json(event(*MARKT)), "WEB_ANALYTICS_TOKEN" => "short") }
    refute_includes @files["index.html"], "cloudflareinsights"
  end
end
