class AdminUploadsService
  class NotReady < StandardError; end
  class InvalidTarget < StandardError; end
  class InvalidPosition < StandardError; end

  TABS = %w[waiting attached rejected expired].freeze
  WAITING_STATES = %w[open checking confirmed].freeze
  TARGET_LIMIT = 50
  Listing = Data.define(:page, :waiting)

  def self.waiting
    Upload.where("expires_at > ?", Time.current).where(state: WAITING_STATES)
  end

  def self.list(tab:, query:, page:)
    uploads = case tab
    when "attached" then Upload.where(state: "used")
    when "rejected" then Upload.where("expires_at > ?", Time.current).where(state: "rejected")
    when "expired" then Upload.where(expires_at: ..Time.current).where.not(state: "used")
    else waiting
    end
    uploads = uploads.merge(Upload.matching(query, :uploader, :public_id)) if query.present?
    page = PageService.paginate(relation: uploads.includes(:files).order(created_at: :desc, id: :desc), page: page)
    Listing.new(page: page, waiting: waiting.count)
  end

  def self.ready(upload_id:)
    upload = UploadService.find_by(upload_id: upload_id)
    raise NotReady unless upload.state == "confirmed" && Upload::MEDIA_KINDS.include?(upload.kind)

    upload
  end

  def self.preview(upload_id:)
    upload = ready(upload_id: upload_id)
    raise Upload::NotFound unless upload.kind == "screenshot"

    ScreenshotService.preview(upload: upload)
  end

  def self.targets(game_query:)
    releases = Release.where(system: Release::SYSTEMS.keys).joins(:game)
    releases = releases.merge(Game.matching(game_query, :title, :public_id)) if game_query.present?
    releases.order("games.title", :dat_name).includes(:game, :files).limit(TARGET_LIMIT)
  end

  def self.games(game_query:)
    games = game_query.present? ? Game.matching(game_query, :title, :public_id) : Game.all
    games.order(:title).limit(TARGET_LIMIT)
  end

  def self.attach(upload_id:, actor:, game_id:, release_id:, kind:, licence:, sha1:, title:, position:, is_sample: false)
    upload = ready(upload_id: upload_id)
    if upload.kind == "screenshot" && Picture::ARTWORK_KINDS.include?(kind)
      ScreenshotService.create(upload_id: upload.public_id, game_id: game_id, kind: kind, licence: licence, uploader: actor)
    elsif upload.kind == "screenshot"
      release = CatalogService.release(id: release_id)
      raise InvalidTarget unless Release::SYSTEMS.key?(release.system)

      ScreenshotService.create(upload_id: upload.public_id, release_id: release.id, kind: kind,
        licence: licence, uploader: actor)
    else
      file = CatalogService.file(sha1: sha1.downcase)
      raise InvalidTarget unless Release::SYSTEMS.key?(file.release.system)

      VideoService.create(upload_id: upload.public_id, sha1: file.sha1, kind: "playthrough",
        title: title, position: position_number(position), is_sample: is_sample, uploader: actor)
    end
  end

  def self.position_number(value)
    return if value.blank?

    Integer(value, 10)
  rescue ArgumentError
    raise InvalidPosition
  end
  private_class_method :position_number
end
