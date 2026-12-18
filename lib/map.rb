require "fileutils"
require "net/http"
require "uri"

module Calendar
  # A map of a place without a third party for the visitor: the tiles of OpenStreetMap around it are fetched when the site is built (kept in
  # a cache, so a tile is fetched once) and served from the site itself; the page lays them next to each other and marks the place.
  class Map
    TILE = 256
    ZOOM = 16
    COLUMNS = 5 # wider than high: the picture is cut to the width of the page, and more than 2 tiles are needed left and right of the place
    ROWS = 3
    SERVER = "https://tile.openstreetmap.org".freeze
    USER_AGENT = "schnackenburg-calendar (https://kalender.schnackenburg.de)".freeze

    Result = Struct.new(:tiles, :left, :top, :columns, :rows, :lat, :lon, keyword_init: true) # tiles: [[x, y], ...] row by row, left/top: where the place is in px

    # `cache`: the directory of the fetched tiles, `fetch`: false never asks the server (a missing tile is then a missing map).
    def initialize(cache:, out_dir:, fetch: true)
      @cache, @out_dir, @fetch = cache, out_dir, fetch
    end

    # The tile position of a point at the zoom level, with fractions: x and y of the point in tile units.
    def self.position(lat, lon, zoom = ZOOM)
      n = 2**zoom
      rad = lat * Math::PI / 180
      [(lon + 180.0) / 360 * n, (1 - Math.asinh(Math.tan(rad)) / Math::PI) / 2 * n]
    end

    # nil when the place has no coordinates or a tile cannot be had: no map is better than a broken one.
    def for(location)
      return unless location && location["lat"].is_a?(Numeric) && location["lon"].is_a?(Numeric)

      x, y = self.class.position(location["lat"], location["lon"])
      cx, cy = x.floor, y.floor
      xs = (cx - COLUMNS / 2)..(cx + COLUMNS / 2)
      ys = (cy - ROWS / 2)..(cy + ROWS / 2)
      tiles = ys.flat_map { |ty| xs.map { |tx| [tx, ty] } }
      return unless tiles.all? { |tx, ty| provide(tx, ty) }

      Result.new(tiles: tiles, left: ((COLUMNS / 2) + (x - cx)) * TILE, top: ((ROWS / 2) + (y - cy)) * TILE, columns: COLUMNS, rows: ROWS,
                 lat: location["lat"], lon: location["lon"])
    end

    private

    def provide(x, y)
      cached = File.join(@cache, ZOOM.to_s, x.to_s, "#{y}.png")
      download(x, y, cached) unless File.exist?(cached)
      return false unless File.exist?(cached)

      target = File.join(@out_dir, "karten", ZOOM.to_s, x.to_s, "#{y}.png")
      FileUtils.mkdir_p(File.dirname(target))
      FileUtils.cp(cached, target)
      true
    end

    def download(x, y, cached)
      return unless @fetch

      uri = URI("#{SERVER}/#{ZOOM}/#{x}/#{y}.png")
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 20) { |http| http.get(uri.request_uri, "User-Agent" => USER_AGENT) }
      return warn("map tile #{uri} not fetched: #{response.code}") unless response.is_a?(Net::HTTPSuccess)

      FileUtils.mkdir_p(File.dirname(cached))
      File.binwrite(cached, response.body)
    rescue StandardError => e
      warn("map tile #{uri} not fetched: #{e.message}")
    end
  end
end
