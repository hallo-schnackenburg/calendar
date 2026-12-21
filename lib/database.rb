require "json"
require "time"

module Calendar
  # What the calendar site reads of the database of a data repository: entries.sqlite (editor: core/src/sqlite-rows.ts), the same file every
  # client gets. The table `dates` has every date of every event of this year and the next, with places, organizers, links and the programme.
  # A database without dates gives a calendar without dates.
  class Database
    # The form of entries.sqlite this reads (core/scripts/sqlite-write.ts, SQLITE_VERSION): another one is an error, not a guess.
    VERSION = 3

    def initialize(path)
      raise "#{path} does not exist: make it with bin/data (or set DATABASE_FILE)" unless File.exist?(path)
      @path = path
    end

    # The dates in the form `Feed` takes: {"generated" => ..., "events" => [...]}.
    def feed_data
      require "sqlite3"
      db = SQLite3::Database.new(@path, readonly: true)
      version = db.get_first_value("PRAGMA user_version")
      raise "#{@path} has version #{version}, this reads version #{VERSION}: make it again with the editor of the same state (gh workflow run validate.yml in the data repository)" unless version == VERSION
      events = db.execute("SELECT data FROM dates ORDER BY start, title").map { |(json)| JSON.parse(json) }
      generated = db.get_first_value("SELECT value FROM meta WHERE key = 'generated'") || Time.now.utc.iso8601(3)
      { "generated" => generated.to_s, "events" => events }
    ensure
      db&.close
    end
  end
end
