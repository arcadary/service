class ScreenshotService
  def self.create(upload_id:, release_id:, kind:, licence:, uploader:, cover: false)
    raise Upload::InvalidInput unless Picture::KINDS.include?(kind) && licence.present?

    release = CatalogService.release(id: release_id)
    UploadService.use(upload_id: upload_id, kind: "screenshot", uploader: uploader) do |upload|
      png = decode(upload: upload, system: Picture::ARTWORK_KINDS.include?(kind) ? nil : release.system)
      raise Upload::InvalidInput unless Picture.fits_kind?(kind: kind, width: png.fetch(:width), height: png.fetch(:height))

      existing = existing_picture(release: release, sha256: png.fetch(:sha256))
      next select_cover(picture: existing, cover: cover) if existing

      key = "screenshots/#{release.game.public_id}/#{png.fetch(:sha256)}.png"
      store(key: key, bytes: png.fetch(:bytes))
      place(upload: upload, release: release, kind: kind, licence: licence, key: key, png: png, cover: cover)
    end
  end

  def self.place(upload:, release:, kind:, licence:, key:, png:, cover:)
    Picture.transaction do
      pictures = release.game.pictures.where(system: release.system, kind: kind)
      picture = pictures.create!(png.except(:bytes).merge(release: release, upload: upload, position: next_position(pictures: pictures),
        licence: licence, storage_key: key, review_status: "pending"))
      select_cover(picture: picture, cover: cover)
    end
  rescue ActiveRecord::RecordNotUnique
    existing = existing_picture(release: release, sha256: png.fetch(:sha256))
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
    decode(upload: upload).fetch(:bytes)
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
    content_type == "image/png" && head.start_with?(ScreenshotPngService::SIGNATURE)
  end

  def self.check(upload:)
    decode(upload: upload)
  rescue Picture::InvalidImage
    raise Upload::Rejected, "invalid_png"
  end

  def self.expire(upload:); end

  def self.decode(upload:, system: nil)
    raise Upload::Rejected, "unexpected_file_count" unless upload.files.one?

    bytes = UploadStorageService.read(upload: upload, name: upload.files.sole.name)
    ScreenshotPngService.new(bytes: bytes, system: system).decode
  end
  private_class_method :decode

  def self.store(key:, bytes:)
    StorageConfigurationService.media_service.upload(key, StringIO.new(bytes), content_type: "image/png")
  rescue Aws::Errors::ServiceError, Seahorse::Client::NetworkingError, SystemCallError
    raise Picture::StorageUnavailable
  end
  private_class_method :store
end
