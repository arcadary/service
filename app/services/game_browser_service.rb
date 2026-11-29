class GameBrowserService
  class Unavailable < StandardError; end

  PER_PAGE = 25
  MISSING = {
    "about" => "About", "significance" => "Why it matters", "cover" => "Cover",
    "video" => "Video", "verification" => "Verification"
  }.freeze
  DEVICES = { "machine" => "Steam Machine", "deck" => "Steam Deck" }.freeze
  SYSTEMS = { "nes" => "NES" }.freeze
  STATUS_LABELS = { "works" => "Works", "attention" => "Needs attention", "does_not_work" => "Does not work", "unknown" => "Unknown" }.freeze
  SORTS = {
    "title" => "games.title COLLATE NOCASE",
    "year" => "(SELECT MIN(releases.year) FROM releases WHERE releases.game_id = games.id)",
    "releases" => "(SELECT COUNT(*) FROM releases WHERE releases.game_id = games.id)",
    "files" => "(SELECT COUNT(*) FROM files INNER JOIN releases ON releases.id = files.release_id WHERE releases.game_id = games.id)",
    "machine" => "(SELECT COUNT(*) FROM releases WHERE releases.game_id = games.id AND releases.machine_status = 'works')",
    "deck" => "(SELECT COUNT(*) FROM releases WHERE releases.game_id = games.id AND releases.deck_status = 'works')",
    "updated" => "games.updated_at"
  }.freeze

  Page = Data.define(:games, :total, :number) do
    def previous
      number - 1 if number > 1
    end

    def next
      number + 1 if number * PER_PAGE < total
    end

    def first
      (number - 1) * PER_PAGE + 1
    end

    def last
      [ number * PER_PAGE, total ].min
    end
  end

  def self.find(query:, system:, verification:, missing:, sort:, direction:, page:)
    games = Game.all
    games = games.where(search(query: query)) if query.present?
    games = games.where(id: Release.where(system: system).select(:game_id)) if SYSTEMS.key?(system)
    device, status = verification.split(":", 2)
    games = by_verification(games, device: device, status: status) if DEVICES.key?(device) && STATUS_LABELS.key?(status)
    games = with_missing(games, field: missing)
    total = games.count
    number = page.clamp(1, [ total.fdiv(PER_PAGE).ceil, 1 ].max)
    order = SORTS.fetch(sort, SORTS.fetch("title"))
    direction = direction == "desc" ? "DESC" : "ASC"
    rows = games.order(Arel.sql("#{order} #{direction}"), :id).offset((number - 1) * PER_PAGE).limit(PER_PAGE)
      .includes(:cover_picture, :pictures, :videos, releases: :files).to_a
    Page.new(games: rows, total: total, number: number)
  rescue ActiveRecord::ConnectionNotEstablished, ActiveRecord::StatementTimeout, ActiveRecord::LockWaitTimeout
    raise Unavailable
  end

  def self.with_missing(games, field:)
    case field
    when "about"
      games.where(about: [ nil, "" ])
    when "significance"
      games.where(impact: [ nil, "" ]).where(significance: [ nil, "" ])
    when "cover"
      games.where(cover_picture_id: nil).where.not(id: Picture.where(kind: "title").select(:game_id))
    when "video"
      games.where.not(id: Video.select(:game_id))
    when "verification"
      untested = Release.where(emulator_status: "unknown").or(Release.where(machine_status: "unknown")).or(Release.where(deck_status: "unknown"))
      games.where(id: untested.select(:game_id)).or(games.where.not(id: Release.select(:game_id)))
    else
      games
    end
  end

  def self.by_verification(games, device:, status:)
    column = { "machine" => :machine_status, "deck" => :deck_status }.fetch(device)
    matching = games.where(id: Release.where(column => status).select(:game_id))
    return matching unless status == "unknown"

    matching.or(games.where.not(id: Release.select(:game_id)))
  end

  def self.search(query:)
    game = Game.arel_table
    term = "%#{Game.sanitize_sql_like(query)}%"
    matching = game[:title].matches(term, "\\").or(game[:developer].matches(term, "\\")).or(game[:public_id].matches(term, "\\"))
    return matching unless CatalogFile::SHA1.match?(query.downcase)

    files = CatalogFile.where(sha1: query.downcase).select(:release_id)
    matching.or(game[:id].in(Release.where(id: files).select(:game_id).arel))
  end
  private_class_method :search
end
