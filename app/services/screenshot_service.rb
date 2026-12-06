class ScreenshotService
  FORMATS = {
    "image/png" => { decoder: ScreenshotPngService, signature: ScreenshotPngService::SIGNATURE, extension: "png" },
    "image/jpeg" => { decoder: ScreenshotJpegService, signature: ScreenshotJpegService::SIGNATURE, extension: "jpg" }
  }.freeze
  STORED_EXTENSIONS = { "image/png" => "png", "image/webp" => "webp" }.freeze
  CHECK_LIMIT = Picture::ARTWORK_LIMITS.values.transpose.map(&:max).freeze

  def self.create(upload_id:, release_id:, kind:, licence:, uploader:, cover: false)
    raise Upload::InvalidInput unless Picture::KINDS.include?(kind) && licence.present?

    release = CatalogService.release(id: release_id)
    UploadService.use(upload_id: upload_id, kind: "screenshot", uploader: uploader) do |upload|
      image = decode(upload: upload, limit: limit(kind: kind, system: release.system))
      unless fits?(kind: kind, system: release.system, **image.slice(:width, :height, :content_type)) &&
          (Picture::ARTWORK_KINDS.include?(kind) || upload.files.sole.byte_size <= Picture::SCREENSHOT_BYTES)
        raise Upload::InvalidInput
      end

      image = ArtworkWebpService.encode(image: image) if Picture::ARTWORK_KINDS.include?(kind)
      existing = existing_picture(release: release, sha256: image.fetch(:sha256))
      next select_cover(picture: existing, cover: cover) if existing

      key = "screenshots/#{release.game.public_id}/#{image.fetch(:sha256)}.#{STORED_EXTENSIONS.fetch(image.fetch(:content_type))}"
      store(key: key, image: image)
      place(upload: upload, release: release, kind: kind, licence: licence, key: key, image: image, cover: cover)
    end
  end

  def self.place(upload:, release:, kind:, licence:, key:, image:, cover:)
    Picture.transaction do
      pictures = release.game.pictures.where(system: release.system, kind: kind)
      picture = pictures.create!(image.slice(:width, :height, :sha256).merge(release: release, upload: upload, position: next_position(pictures: pictures),
        licence: licence, storage_key: key, review_status: "pending"))
      select_cover(picture: picture, cover: cover)
    end
  rescue ActiveRecord::RecordNotUnique
    existing = existing_picture(release: release, sha256: image.fetch(:sha256))
    return select_cover(picture: existing, cover: cover) if existing

    PictureCleanupJob.perform_later(key)
    raise
  rescue StandardError
    PictureCleanupJob.perform_later(key)
    raise
  end
  private_class_method :place

  def self.existing_picture(release:, sha256:)
    picture = release.game.pictures.find_by(sha256: sha256)
    raise Picture::TargetMismatch if picture && picture.system != release.system

    picture
  end
  private_class_method :existing_picture

  def self.select_cover(picture:, cover:)
    picture.game.update!(cover_picture: picture) if cover
    picture
  end
  private_class_method :select_cover

  def self.preview(upload:)
    decode(upload: upload, limit: CHECK_LIMIT).slice(:bytes, :content_type)
  end

  def self.update(picture_id:, kind: nil, position: nil, licence: nil)
    raise Picture::InvalidInput unless kind || position || licence

    Picture.transaction do
      picture = Picture.includes(:upload).find_by(id: picture_id)
      raise Picture::NotFound unless picture

      picture.update!(licence: licence) if licence
      move(picture: picture, kind: kind) if kind && kind != picture.kind
      if position
        MediaOrderingService.place(records: picture_group(picture: picture, kind: picture.kind).to_a, record: picture,
          position: position, error: Picture::InvalidInput)
      end
      picture
    end
  end

  def self.move(picture:, kind:)
    unless fits?(kind: kind, system: picture.system, width: picture.width, height: picture.height,
        content_type: Rack::Mime.mime_type(File.extname(picture.storage_key)))
      raise Picture::InvalidInput
    end

    old_kind = picture.kind
    picture.update!(kind: kind, position: next_position(pictures: picture_group(picture: picture, kind: kind)))
    MediaOrderingService.arrange(records: picture_group(picture: picture, kind: old_kind).to_a)
    MediaOrderingService.arrange(records: picture_group(picture: picture, kind: kind).to_a)
    picture.reload
  end
  private_class_method :move

  def self.next_position(pictures:)
    pictures.maximum(:position)&.succ || 0
  end
  private_class_method :next_position

  def self.picture_group(picture:, kind:)
    picture.game.pictures.where(system: picture.system, kind: kind)
  end
  private_class_method :picture_group

  def self.remove(picture_id:, cleanup: true)
    picture = Picture.find_by(id: picture_id)
    raise Picture::NotFound unless picture

    picture.destroy!
    PictureCleanupJob.perform_later(picture.storage_key) if cleanup
    picture
  end

  def self.purge(key:)
    return if Picture.exists?(storage_key: key)

    StorageConfigurationService.media_service.delete(key)
    CdnService.purge_later(files: [ StorageConfigurationService.media_url(key: key) ])
  rescue Aws::Errors::ServiceError, Seahorse::Client::NetworkingError, SystemCallError
    raise Picture::StorageUnavailable
  end

  def self.file_type?(content_type:, head:, size:)
    FORMATS.key?(content_type) && head.start_with?(FORMATS.fetch(content_type).fetch(:signature))
  end

  def self.check(upload:)
    decode(upload: upload, limit: CHECK_LIMIT)
  rescue Picture::InvalidImage
    raise Upload::Rejected, "invalid_#{FORMATS.fetch(upload.files.sole.content_type).fetch(:extension)}"
  end

  def self.expire(upload:); end

  def self.limit(kind:, system:)
    Picture::ARTWORK_LIMITS.fetch(kind) { ScreenshotPngService::LIMITS.fetch(system, ScreenshotPngService::UPLOAD_LIMIT) }
  end
  private_class_method :limit

  def self.fits?(kind:, system:, width:, height:, content_type:)
    Picture.fits_kind?(kind: kind, width: width, height: height) && [ width, height ].zip(limit(kind: kind, system: system)).all? { |value, maximum| value <= maximum } &&
      (Picture::ARTWORK_KINDS.include?(kind) || content_type == "image/png")
  end
  private_class_method :fits?

  def self.decode(upload:, limit:)
    raise Upload::Rejected, "unexpected_file_count" unless upload.files.one?

    file = upload.files.sole
    bytes = UploadStorageService.read(upload: upload, name: file.name)
    FORMATS.fetch(file.content_type).fetch(:decoder).new(bytes: bytes, limit: limit).decode
  end
  private_class_method :decode

  def self.store(key:, image:)
    StorageConfigurationService.media_service.upload(key, StringIO.new(image.fetch(:bytes)), content_type: image.fetch(:content_type))
  rescue Aws::Errors::ServiceError, Seahorse::Client::NetworkingError, SystemCallError
    raise Picture::StorageUnavailable
  end
  private_class_method :store
end
