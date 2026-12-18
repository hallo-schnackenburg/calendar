require "cgi"
require "date"
require "erb"
require "fileutils"
require "json"
require "time"
require "uri"

# The calendar site: a client of calendar.json (what the CI of the data repository makes from its events, core/src/calendar.ts). It makes the
# calendar as one page (the dates still to come, by month, the programme of an event under it) and the feed for calendar programs
# (kalender.ics). Nothing else is read. Dates are local time (Europe/Berlin): "2027-07-16" is a day, "2027-07-16T16:00" a day with a time.
module Calendar
  ROOT = File.expand_path("..", __dir__)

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
    attr_reader :calendar_file, :out_dir, :base_url, :site_name, :today, :noindex

    def initialize(env = ENV)
      @calendar_file = File.expand_path(env.fetch("CALENDAR_FILE", File.join(ROOT, "tmp", "calendar.json")))
      @out_dir       = File.expand_path(env.fetch("OUT_DIR", File.join(ROOT, "_site")))
      @base_url      = env.fetch("BASE_URL", "https://kalender.schnackenburg.de").sub(%r{/+\z}, "")
      @site_name     = env.fetch("SITE_NAME", "Schnackenburg Kalender")
      @today         = env["TODAY"] ? Date.parse(env["TODAY"]) : Calendar.berlin_today
      @noindex       = env["NOINDEX"] == "1" # test deployments: not for search engines
    end
  end

  Part  = Struct.new(:id, :title, :start, :end, keyword_init: true)
  Entry = Struct.new(:id, :title, :start, :end, :note, :places, :parts, keyword_init: true)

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

  # The dates of calendar.json.
  class Feed
    attr_reader :generated, :from, :to, :events

    def self.load(path)
      raise "#{path} does not exist: make it with bin/data (or set CALENDAR_FILE)" unless File.exist?(path)
      new(JSON.parse(File.read(path)))
    end

    def initialize(json)
      @generated = json["generated"].to_s
      @from = Date.parse(json["from"])
      @to   = Date.parse(json["to"])
      @events = Array(json["events"]).map do |e|
        Entry.new(id: e["id"], title: e["title"], start: e["start"], end: e["end"], note: e["note"], places: Array(e["places"]),
                  parts: Array(e["parts"]).map { |p| Part.new(id: p["id"], title: p["title"], start: p["start"], end: p["end"]) })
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
    def ics(base_url, name)
      host = URI(base_url).host
      stamp = (Time.parse(generated).utc rescue Time.now.utc).strftime("%Y%m%dT%H%M%SZ")
      lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//#{name}//Kalender//DE", "CALSCALE:GREGORIAN", "METHOD:PUBLISH",
               "X-WR-CALNAME:#{escape(name)}", "X-WR-TIMEZONE:Europe/Berlin", "REFRESH-INTERVAL;VALUE=DURATION:PT15M", "X-PUBLISHED-TTL:PT15M", *TIMEZONE]
      events.each do |event|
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

    def place_text(places) = places.map { |p| p["name"] }.join(", ")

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
    def absolute(path) = "#{config.base_url}#{path}"
    def today = config.today
    def webcal_url = "webcal://#{URI(config.base_url).host}/kalender.ics"
    def google_url = "https://www.google.com/calendar/render?cid=#{ERB::Util.url_encode(webcal_url)}"
    def weekday(date) = WEEKDAYS[date.wday]
    def when_text(entry) = [Calendar.days_text(entry), Calendar.time_text(entry.start, entry.end)].compact.join(" · ")

    def meta_text(entry)
      text = [entry.places.map { |p| p["name"] }.join(", "), entry.note].reject { |t| t.to_s.empty? }.join(" · ")
      text unless text.empty?
    end

    def get_binding = binding
  end

  class Builder
    def initialize(config = Config.new) = @config = config

    def call
      feed = Feed.load(@config.calendar_file)
      @context = Context.new(@config, feed)
      FileUtils.rm_rf(@config.out_dir)
      FileUtils.mkdir_p(@config.out_dir)
      FileUtils.cp_r(File.join(ROOT, "assets", "."), @config.out_dir)
      write("index.html", page("index", @config.site_name, "/"))
      write("404.html", page("not_found", "Nicht gefunden", "/404.html"))
      write("kalender.ics", feed.ics(@config.base_url, @config.site_name))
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

    def page(template, title, url)
      body = render(template)
      render("layout", body: body, page_title: title, page_url: url)
    end

    def write(path, content)
      target = File.join(@config.out_dir, path)
      FileUtils.mkdir_p(File.dirname(target))
      File.write(target, content)
    end
  end
end
