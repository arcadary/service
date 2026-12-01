class GameBrowserService
  class Unavailable < StandardError; end

  MISSING = {
    "about" => "About", "significance" => "Why it matters", "cover" => "Cover",
    "video" => "Video", "verification" => "Verification"
  }.freeze
  DEVICES = Release::LAYER_LABELS.slice("machine", "deck").freeze
  DEVICE_COLUMNS = DEVICES.keys.index_with { |device| :"#{device}_status" }.freeze
  SYSTEMS = { "nes" => "NES" }.freeze
  SORTS = {
    "title" => "games.title COLLATE NOCASE",
    "year" => "(SELECT MIN(releases.year) FROM releases WHERE releases.game_id = games.id)",
    "releases" => "(SELECT COUNT(*) FROM releases WHERE releases.game_id = games.id)",
    "files" => "(SELECT COUNT(*) FROM files INNER JOIN releases ON releases.id = files.release_id WHERE releases.game_id = games.id)",
    "machine" => "(SELECT COUNT(*) FROM releases WHERE releases.game_id = games.id AND releases.machine_status = 'works')",
    "deck" => "(SELECT COUNT(*) FROM releases WHERE releases.game_id = games.id AND releases.deck_status = 'works')",
    "updated" => "games.updated_at"
  }.freeze

  def self.find(query:, system:, verification:, missing:, sort:, direction:, page:)
    games = Game.all
    games = games.merge(search(query: query)) if query.present?
    games = games.where(id: Release.where(system: system).select(:game_id)) if SYSTEMS.key?(system)
    device, status = verification.split(":", 2)
    games = by_verification(games, device: device, status: status) if DEVICES.key?(device) && Release::STATUS_LABELS.key?(status)
    games = with_missing(games, field: missing)
    order = SORTS.fetch(sort, SORTS.fetch("title"))
    direction = direction == "desc" ? "DESC" : "ASC"
    PageService.paginate(relation: games.order(Arel.sql("#{order} #{direction}"), :id).includes(:cover_picture, :pictures, :videos, releases: :files), page: page)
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
    matching = games.where(id: Release.where(DEVICE_COLUMNS.fetch(device) => status).select(:game_id))
    return matching unless status == "unknown"

    matching.or(games.where.not(id: Release.select(:game_id)))
  end

  def self.search(query:)
    matching = Game.matching(query, :title, :developer, :public_id)
    return matching unless CatalogFile::SHA1.match?(query.downcase)

    files = CatalogFile.where(sha1: query.downcase).select(:release_id)
    matching.or(Game.where(id: Release.where(id: files).select(:game_id)))
  end
  private_class_method :search
end
