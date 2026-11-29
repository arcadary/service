class AdminUploadsService
  class NotReady < StandardError; end
  class InvalidTarget < StandardError; end
  class InvalidPosition < StandardError; end

  TABS = %w[waiting attached rejected expired].freeze
  WAITING_STATES = %w[open checking confirmed].freeze
  PER_PAGE = 25
  Page = Data.define(:uploads, :waiting, :number, :total) do
    def previous
      number - 1 if number > 1
    end

    def next
      number + 1 if number * PER_PAGE < total
    end
  end

  def self.list(tab:, query:, page:)
    now = Time.current
    active = Upload.where("expires_at > ?", now)
    waiting = active.where(state: WAITING_STATES)
    uploads = case tab
    when "attached" then Upload.where(state: "used")
    when "rejected" then active.where(state: "rejected")
    when "expired" then Upload.where(expires_at: ..now).where.not(state: "used")
    else waiting
    end

    if query.present?
      table = Upload.arel_table
      term = "%#{Upload.sanitize_sql_like(query)}%"
      uploads = uploads.where(table[:uploader].matches(term, "\\").or(table[:public_id].matches(term, "\\")))
    end
    total = uploads.count
    number = page.clamp(1, [ total.fdiv(PER_PAGE).ceil, 1 ].max)
    records = uploads.includes(:files).order(created_at: :desc, id: :desc).offset((number - 1) * PER_PAGE).limit(PER_PAGE)
    Page.new(uploads: records.to_a, waiting: waiting.count, number: number, total: total)
  end

  def self.ready(upload_id:)
    upload = UploadService.find_by(upload_id: upload_id)
    raise NotReady unless upload.state == "confirmed"

    upload
  end

  def self.preview(upload_id:)
    upload = ready(upload_id: upload_id)
    raise Upload::NotFound unless upload.kind == "screenshot"

    ScreenshotService.preview(upload: upload)
  end

  def self.targets(game_query:)
    releases = Release.where(system: "nes").joins(:game)
    if game_query.present?
      table = Game.arel_table
      term = "%#{Game.sanitize_sql_like(game_query)}%"
      releases = releases.where(table[:title].matches(term, "\\").or(table[:public_id].matches(term, "\\")))
    end
    releases.order("games.title", :dat_name).includes(:game, :files)
  end

  def self.attach(upload_id:, release_id:, kind:, licence:, cover:, sha1:, title:, position:)
    upload = ready(upload_id: upload_id)
    if upload.kind == "screenshot"
      release = CatalogService.release(id: release_id)
      raise InvalidTarget unless release.system == "nes"

      ScreenshotService.create(upload_id: upload.public_id, release_id: release.id, kind: kind,
        licence: licence, uploader: upload.uploader, cover: cover)
    else
      file = CatalogService.file(sha1: sha1.downcase)
      raise InvalidTarget unless file.release.system == "nes"

      VideoService.create(upload_id: upload.public_id, sha1: file.sha1, kind: "playthrough",
        title: title, position: position_number(position), uploader: upload.uploader)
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
