require "cgi"
require "date"
require "erb"
require "fileutils"
require "json"
require "shellwords"
require "time"
require "uri"
require_relative "database"
require_relative "map"

# The calendar site: a client of the database of a data repository (entries.sqlite, see database.rb): it decides itself what it shows. It makes the
# calendar as one page (the dates still to come, by month, the programme of an event under it) and the feed for calendar programs
# (kalender.ics). Nothing else is read. Dates are local time (Europe/Berlin): "2027-07-16" is a day, "2027-07-16T16:00" a day with a time.
module Calendar
  ROOT = File.expand_path("..", __dir__)

  # Reads NAME=value lines of `.env` in the project folder into ENV (for bin/build and bin/serve), e.g. ID_BASE_URL=http://localhost:8790 for the local sign-in.
  # What is set in the environment already stays.
  def self.load_env_file(path = File.join(ROOT, ".env"))
    return unless File.file?(path)
    File.readlines(path, chomp: true).each do |line|
      name, value = line.strip.sub(/\Aexport\s+/, "").split("=", 2)
      next if name.nil? || name.start_with?("#") || value.nil?
      ENV[name] ||= value.strip.sub(/\A(["'])(.*)\1\z/, '\2')
    end
  end

  MONTHS = %w[Januar Februar März April Mai Juni Juli August September Oktober November Dezember].freeze
  WEEKDAYS = %w[Sonntag Montag Dienstag Mittwoch Donnerstag Freitag Samstag].freeze

  # The day in Berlin, whatever time zone the machine has: the list is cut at it.
  def self.berlin_today
    zone = ENV["TZ"]
    ENV["TZ"] = "Europe/Berlin"
    Date.parse(Time.now.strftime("%Y-%m-%d"))
  ensure
    zone ? ENV["TZ"] = zone : ENV.delete("TZ")
  end

  class Config
    attr_reader :database_file, :out_dir, :base_url, :id_base_url, :site_name, :today, :noindex, :icon, :analytics_token, :tiles_dir, :fetch_tiles

    def initialize(env = ENV)
      @database_file = File.expand_path(env.fetch("DATABASE_FILE", File.join(ROOT, "tmp", "entries.sqlite")))
      @out_dir       = File.expand_path(env.fetch("OUT_DIR", File.join(ROOT, "_site")))
      @base_url      = env.fetch("BASE_URL", "https://kalender.schnackenburg.de").sub(%r{/+\z}, "")
      @id_base_url   = env.fetch("ID_BASE_URL", "https://id.schnackenburg.de").chomp("/") # the sign-in service (the form to suggest a date asks it who is there)
      @site_name     = env.fetch("SITE_NAME", "Schnackenburg Kalender")
      @today         = env["TODAY"] ? Date.parse(env["TODAY"]) : Calendar.berlin_today
      @tiles_dir     = File.expand_path(env.fetch("TILES_DIR", File.join(ROOT, "tmp", "tiles")))
      @fetch_tiles   = env["FETCH_TILES"] != "0" # 0: only the tiles in the cache (tests, offline)
      @noindex       = env["NOINDEX"] == "1" # test deployments: not for search engines
      # Where the site runs: production, dev or test (the build workflow says it); nothing said is the own machine. It has its own colour of icon.
      environment = env.fetch("ENVIRONMENT", "local")
      abort "ENVIRONMENT is #{environment}, but must be local, dev, staging, test or production." unless %w[local dev staging test production].include?(environment)
      @icon = environment == "production" ? "calendar" : "calendar-#{environment}"
      @analytics_token = env["WEB_ANALYTICS_TOKEN"].to_s[/\A\h{32}\z/] # Cloudflare Web Analytics (no cookies); none: nothing is counted
    end
  end

  Part  = Struct.new(:id, :title, :start, :end, keyword_init: true)
  Entry = Struct.new(:id, :title, :start, :end, :note, :description, :places, :organizers, :links, :parts, :path, keyword_init: true)

  # "Jahreshauptversammlung Hallo" -> "jahreshauptversammlung-hallo": the address of a date is made of its title and day.
  def self.slug(text)
    slug = text.to_s.downcase.gsub("ä", "ae").gsub("ö", "oe").gsub("ü", "ue").gsub("ß", "ss").gsub(/[^a-z0-9]+/, "-").gsub(/\A-|-\z/, "")
    slug.empty? ? "termin" : slug
  end

  # The places of a date as one line, each with its address when it has one.
  def self.place_text(places) = places.map { |p| [p["name"], p["address"]].compact.join(", ") }.join("; ")

  def self.day(text) = Date.parse(text[0, 10])
  def self.last_day(entry) = day(entry.end || entry.start)

  # "Freitag, 17. Juli", "Freitag, 17. – Sonntag, 19. Juli", "Donnerstag, 30. Juli – Sonntag, 2. August".
  def self.days_text(entry)
    first = day(entry.start)
    last = day(entry.end || entry.start)
    short = ->(d) { "#{WEEKDAYS[d.wday]}, #{d.day}." }
    return "#{short.(first)} #{MONTHS[first.month - 1]}" if first == last
    return "#{short.(first)} – #{short.(last)} #{MONTHS[last.month - 1]}" if first.month == last.month && first.year == last.year
    "#{short.(first)} #{MONTHS[first.month - 1]} – #{short.(last)} #{MONTHS[last.month - 1]}"
  end

  # "16:00 Uhr", "16:00–18:00 Uhr", or nothing (nil) for a date without a time.
  def self.time_text(start, finish = nil)
    from = start.length > 10 ? start[11, 5] : nil
    return unless from
    to = finish && finish[0, 10] == start[0, 10] && finish.length > 10 ? finish[11, 5] : nil
    "#{from}#{"–#{to}" if to} Uhr"
  end

  # The dates of the database.
  class Feed
    attr_reader :generated, :events

    def self.from_database(path) = new(Database.new(path).feed_data)

    def initialize(json)
      @generated = json["generated"].to_s
      @events = Array(json["events"]).map do |e|
        Entry.new(id: e["id"], title: e["title"], start: e["start"], end: e["end"], note: e["note"], description: e["description"], places: Array(e["places"]),
                  organizers: Array(e["organizers"]), links: Array(e["links"]),
                  parts: Array(e["parts"]).map { |p| Part.new(id: p["id"], title: p["title"], start: p["start"], end: p["end"]) })
      end
      used = Hash.new(0)
      @events.each do |entry|
        slug = "#{Calendar.slug(entry.title)}-#{entry.start[0, 10]}"
        used[slug] += 1
        entry.path = "/termine/#{slug}#{"-#{used[slug]}" if used[slug] > 1}/"
      end
    end

    # What is still to come on `today` (a date that goes on today is still to come).
    def upcoming(today) = events.select { |e| Calendar.last_day(e) >= today }

    # The dates still to come, by month: [[Date of the first of the month, [entries]], ...]. A date that began before this month is in this one.
    def months(today)
      this = Date.new(today.year, today.month, 1)
      upcoming(today).group_by { |e| d = Calendar.day(e.start); [Date.new(d.year, d.month, 1), this].max }.sort_by(&:first)
    end

    # The feed for calendar programs (RFC 5545). A date with parts is one date over its days, every part is a date of its own with its time.
    # Without `list`, the one date of a page of its own to add to a calendar: no name of a calendar and no refresh, it is not a feed.
    def ics(base_url, name, entries = events, list: true)
      host = URI(base_url).host
      stamp = (Time.parse(generated).utc rescue Time.now.utc).strftime("%Y%m%dT%H%M%SZ")
      lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//#{name}//Kalender//DE", "CALSCALE:GREGORIAN", "METHOD:PUBLISH"]
      lines.push("X-WR-CALNAME:#{escape(name)}", "X-WR-TIMEZONE:Europe/Berlin", "REFRESH-INTERVAL;VALUE=DURATION:PT15M", "X-PUBLISHED-TTL:PT15M") if list
      lines.concat(TIMEZONE)
      entries.each do |event|
        uid = "#{event.id}-#{event.start.delete("-:")}@#{host}"
        lines.concat(vevent(uid, stamp, event.title, event.start, event.end, place_text(event.places), event.note))
        event.parts.each do |part|
          lines.concat(vevent("#{part.id}-#{part.start.delete("-:")}@#{host}", stamp, "#{part.title} (#{event.title})", part.start, part.end, place_text(event.places), nil, related: uid))
        end
      end
      lines << "END:VCALENDAR"
      lines.flat_map { |line| fold(line) }.join("\r\n") + "\r\n"
    end

    TIMEZONE = [
      "BEGIN:VTIMEZONE", "TZID:Europe/Berlin",
      "BEGIN:DAYLIGHT", "TZOFFSETFROM:+0100", "TZOFFSETTO:+0200", "TZNAME:CEST", "DTSTART:19700329T020000", "RRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=-1SU", "END:DAYLIGHT",
      "BEGIN:STANDARD", "TZOFFSETFROM:+0200", "TZOFFSETTO:+0100", "TZNAME:CET", "DTSTART:19701025T030000", "RRULE:FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU", "END:STANDARD",
      "END:VTIMEZONE"
    ].freeze

    private

    def place_text(places) = Calendar.place_text(places)

    def vevent(uid, stamp, summary, start, finish, location, note, related: nil)
      lines = ["BEGIN:VEVENT", "UID:#{uid}", "DTSTAMP:#{stamp}", "SUMMARY:#{escape(summary)}"]
      if start.include?("T")
        lines << "DTSTART;TZID=Europe/Berlin:#{local(start)}"
        # An end that is only a day, for a date with a time: the end of that day.
        lines << "DTEND;TZID=Europe/Berlin:#{finish.include?("T") ? local(finish) : "#{finish.delete("-")}T235900"}" if finish
      else
        lines << "DTSTART;VALUE=DATE:#{start.delete("-")}"
        lines << "DTEND;VALUE=DATE:#{(Calendar.day(finish || start) + 1).strftime("%Y%m%d")}"
      end
      lines << "LOCATION:#{escape(location)}" unless location.to_s.empty?
      lines << "DESCRIPTION:#{escape(note)}" if note && !note.empty?
      lines << "RELATED-TO;RELTYPE=PARENT:#{related}" if related
      lines << "END:VEVENT"
    end

    def local(text)
      date, time = text.split("T")
      "#{date.delete("-")}T#{time.delete(":")}00"
    end

    def escape(text) = text.to_s.gsub("\\") { "\\\\" }.gsub(";") { "\\;" }.gsub(",") { "\\," }.gsub(/\r?\n/) { "\\n" }

    # Lines are at most 75 octets; a longer one goes on in the next line after a space.
    def fold(line)
      return [line] if line.bytesize <= 75
      out = []
      current = +""
      line.each_char do |char|
        if current.bytesize + char.bytesize > 75
          out << current
          current = +" "
        end
        current << char
      end
      out << current
    end
  end

  # Renders what a page needs; `h` escapes.
  class Context
    def initialize(config, feed) = (@config, @feed = config, feed)
    attr_reader :config, :feed

    def h(text) = CGI.escapeHTML(text.to_s)

    # The note under every page: when it was built, from which code and which data (as far as git knows them).
    def build_stamp
      @@build_stamp ||= begin
        commit = ->(dir) { `git -C #{dir.to_s.shellescape} rev-parse --short=7 HEAD 2>/dev/null`.strip.then { |c| c.empty? ? nil : c } }
        ENV["TZ"] ||= "Europe/Berlin"
        ["Gebaut am #{Time.now.strftime("%d.%m.%Y, %H:%M")}", "Code #{commit.(ROOT) || "unbekannt"}", "Daten #{ENV["DATA_COMMIT"] || "unbekannt"}"].join(" · ")
      end
    end
    def absolute(path) = "#{config.base_url}#{path}"

    # The places and organizers of the dates that are known, to pick from in the form to suggest a date: [{"id", "name"}], by name.
    def known
      pick = ->(list) { list.uniq { |x| x["id"] }.map { |x| { "id" => x["id"], "name" => x["name"] } }.sort_by { |x| x["name"].downcase } }
      { "places" => pick.(feed.events.flat_map(&:places)), "organizers" => pick.(feed.events.flat_map(&:organizers)) }
    end

    def today = config.today
    def webcal_url = "webcal://#{URI(config.base_url).host}/kalender.ics"
    def google_url = "https://www.google.com/calendar/render?cid=#{ERB::Util.url_encode(webcal_url)}"
    def place_text(places) = Calendar.place_text(places)
    # The map of the first place of a date that has coordinates, or nil. Tiles are laid into the site while it is built.
    def map(entry)
      @maps ||= Calendar::Map.new(cache: config.tiles_dir, out_dir: config.out_dir, fetch: config.fetch_tiles)
      place = entry.places.find { |p| p["location"] }
      result = place && @maps.for(place["location"])
      [place, result] if result
    end

    def weekday(date) = WEEKDAYS[date.wday]
    def when_text(entry) = [Calendar.days_text(entry), Calendar.time_text(entry.start, entry.end)].compact.join(" · ")

    # Paragraphs of a text as written: blank lines separate them, a line break stays one.
    def paragraphs(text) = text.to_s.strip.split(/\n{2,}/).map { |p| "<p>#{h(p.strip).gsub("\n", "<br>")}</p>" }.join("\n")

    def meta_text(entry)
      text = [entry.places.map { |p| p["name"] }.join(", "), entry.note].reject { |t| t.to_s.empty? }.join(" · ")
      text unless text.empty?
    end

    def get_binding = binding
  end

  class Builder
    # `feed`: the dates to build the site from, instead of those of the database of the configuration.
    def initialize(config = Config.new, feed: nil) = (@config, @feed = config, feed)

    def call
      feed = @feed || Feed.from_database(@config.database_file)
      @context = Context.new(@config, feed)
      FileUtils.rm_rf(@config.out_dir)
      FileUtils.mkdir_p(@config.out_dir)
      FileUtils.cp_r(File.join(ROOT, "assets", "."), @config.out_dir)
      write("index.html", page("index", @config.site_name, "/"))
      write("404.html", page("not_found", "Nicht gefunden", "/404.html"))
      write("vorschlagen/index.html", page("suggest", "Termin vorschlagen", "/vorschlagen/"))
      write("ok/index.html", page("ok", "Vielen Dank", "/ok/"))
      write("kalender.ics", feed.ics(@config.base_url, @config.site_name))
      feed.upcoming(@config.today).each do |entry|
        write("#{entry.path[1..]}index.html", page("event", entry.title, entry.path, entry: entry))
        write("#{entry.path[1..]}termin.ics", feed.ics(@config.base_url, @config.site_name, [entry], list: false))
      end
      write("_headers", "/*\n  X-Robots-Tag: noindex, nofollow\n") if @config.noindex
      puts "#{feed.upcoming(@config.today).size} dates built into #{@config.out_dir}"
    end

    private

    def render(template, locals = {})
      source = File.read(File.join(ROOT, "templates", "#{template}.erb"))
      binding = @context.get_binding
      locals.each { |name, value| binding.local_variable_set(name, value) }
      ERB.new(source, trim_mode: "-").result(binding)
    end

    def page(template, title, url, locals = {})
      body = render(template, locals)
      render("layout", body: body, page_title: title, page_url: url)
    end

    def write(path, content)
      target = File.join(@config.out_dir, path)
      FileUtils.mkdir_p(File.dirname(target))
      File.write(target, content)
    end
  end
end
