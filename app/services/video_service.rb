class VideoService
  OGG_HEADER = "OggS"

  def self.create(upload_id:, sha1:, kind:, uploader:, title: nil, video_id: nil, position: nil)
    raise Video::InvalidInput unless Video::KINDS.include?(kind) && (video_id || title.present?)

    file = CatalogService.file(sha1: sha1)
    release = file.release
    replaced_upload_id = nil
    video = UploadService.use(upload_id: upload_id, kind: "video", uploader: uploader) do |upload|
      media = validate(upload: upload)
      Video.transaction do
        group = release.game.videos.where(system: release.system, kind: kind)
        target = video_id ? find(video_id: video_id) : group.new(position: next_position(group: group))
        raise Video::TargetMismatch unless target.game_id == release.game_id && target.system == release.system && target.kind == kind

        replaced_upload_id = target.upload&.public_id
        target.update!(file: file, upload: upload, title: title || target.title,
          storage_key: key(public_id: upload.public_id, name: "index.m3u8"), duration: media.fetch("duration").ceil,
          chapters: media.fetch("chapters").map { |chapter| chapter.slice("start", "title") })
        if position && position != target.position
          place(records: group.to_a, record: target, position: position)
          target.reload
        end
        target
      end
    end
    VideoFileCleanupJob.perform_later(replaced_upload_id) if replaced_upload_id
    video
  end

  def self.update(video_id:, title: nil, position: nil, chapters: nil)
    video = find(video_id: video_id)
    raise Video::InvalidInput if title.nil? && position.nil? && chapters.nil?

    Video.transaction do
      video.update!({ title: title, chapters: chapters }.compact) if title || chapters
      place(records: video.game.videos.where(system: video.system, kind: video.kind).to_a, record: video, position: position) if position
    end
    video.reload
  end

  def self.remove(video_id:)
    video = find(video_id: video_id)
    Video.transaction do
      video.destroy!
      MediaOrderingService.arrange(records: video.game.videos.where(system: video.system, kind: video.kind).to_a)
    end
    VideoFileCleanupJob.perform_later(video.upload.public_id)
    video
  end

  def self.find(video_id:)
    video = Video.includes(:file, :upload).find_by(public_id: video_id)
    raise Video::NotFound unless video

    video
  end
  private_class_method :find

  def self.next_position(group:)
    group.maximum(:position).to_i + (group.exists? ? 1 : 0)
  end
  private_class_method :next_position

  def self.place(records:, record:, position:)
    MediaOrderingService.place(records: records, record: record, position: position, error: Video::InvalidInput)
  end

  def self.key(public_id:, name:)
    "videos/#{public_id}/#{name}"
  end

  def self.file_type?(content_type:, head:, size:)
    case content_type
    when "application/vnd.apple.mpegurl" then head.start_with?("#EXTM3U")
    when "video/mp2t" then (size % 188).zero? && head.getbyte(0) == 0x47
    when "video/mp4" then [ "ftyp", *VideoHlsService::FRAGMENT_STARTS ].include?(head.byteslice(4, 4))
    when "text/vtt" then head.start_with?("WEBVTT", "\xEF\xBB\xBFWEBVTT".b)
    when "video/ogg" then head.start_with?(OGG_HEADER)
    else false
    end
  end

  def self.check(upload:)
    validate(upload: upload)
    storage = StorageConfigurationService.media_service
    upload.files.each do |file|
      UploadStorageService.path(upload: upload, name: file.name).open("rb") do |io|
        storage.upload(key(public_id: upload.public_id, name: file.name), io, content_type: file.content_type)
      end
    end
  rescue Aws::Errors::ServiceError, Seahorse::Client::NetworkingError, SystemCallError
    raise Upload::StorageUnavailable
  end

  def self.validate(upload:)
    reader = ->(path:, range: nil) { UploadStorageService.read(upload: upload, name: path, range: range) }
    VideoHlsService.validate(files: upload.files.to_a, reader: reader)
  rescue Video::InvalidHls
    raise Upload::Rejected, "invalid_hls"
  end
  private_class_method :validate

  def self.expire(upload:)
    purge(public_id: upload.public_id) unless upload.state == "used"
  end

  def self.purge(public_id:)
    prefix = key(public_id: public_id, name: "")
    return if Video.exists?(storage_key: "#{prefix}index.m3u8")

    StorageConfigurationService.media_service.delete_prefixed(prefix)
    CdnService.purge_later(prefixes: [ StorageConfigurationService.media_url(key: prefix).delete_prefix("https://") ])
  rescue Aws::Errors::ServiceError, Seahorse::Client::NetworkingError, SystemCallError, Upload::StorageUnavailable
    raise Video::StorageUnavailable
  end
end
