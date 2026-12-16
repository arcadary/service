class VideoService
  CHAPTERS_FILE = "chapters.vtt"
  WEBM_HEADER = "\x1A\x45\xDF\xA3".b.freeze

  UPLOAD_ID = /\A[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\z/

  def self.game_id_for_upload(upload_id:)
    raise Video::NotFound unless UPLOAD_ID.match?(upload_id)

    Video.joins(:game, :upload).where(uploads: { public_id: upload_id }).pick("games.public_id") || raise(Video::NotFound)
  end

  def self.create(upload_id:, sha1:, kind:, uploader:, title: nil, video_id: nil, position: nil, is_sample: nil)
    raise Video::InvalidInput unless Video::KINDS.include?(kind) && (video_id || title.present?)

    raise Video::InvalidInput if position && position != 0

    file = CatalogService.file(sha1: sha1)
    release = file.release
    replaced_upload_id = nil
    video = UploadService.use(upload_id: upload_id, kind: "video", uploader: uploader) do |upload|
      chapters = validate(upload: upload)
      Video.transaction do
        group = release.game.videos.where(system: release.system, kind: kind)
        raise Video::AlreadyExists if !video_id && group.exists?

        target = video_id ? find(video_id: video_id) : group.new(position: 0)
        raise Video::TargetMismatch unless target.game_id == release.game_id && target.system == release.system && target.kind == kind

        target.lock! if target.persisted?
        replaced_upload_id = target.upload&.public_id
        if replaced_upload_id && replaced_upload_id != upload.public_id
          target.recordings.where.not(video_timeline: nil).destroy_all
        end
        target.is_sample = is_sample unless is_sample.nil?
        target.update!(file: file, upload: upload, title: title || target.title,
          storage_key: key(public_id: upload.public_id, name: CHAPTERS_FILE), duration: chapters.last.fetch("end").ceil,
          chapters: chapters.map { |chapter| chapter.slice("start", "title") })
        target
      rescue ActiveRecord::RecordNotUnique
        raise unless !video_id && group.exists?

        raise Video::AlreadyExists
      end
    end
    VideoFileCleanupJob.perform_later(replaced_upload_id) if replaced_upload_id
    video
  end

  def self.update(video_id:, title: nil, position: nil, chapters: nil, is_sample: nil)
    video = find(video_id: video_id)
    attributes = { title: title, chapters: chapters, is_sample: is_sample }.compact
    raise Video::InvalidInput if attributes.empty? && position.nil?

    raise Video::InvalidInput if position && position != 0

    video.update!(attributes) if attributes.any?
    video.reload
  end

  def self.remove(video_id:)
    video = find(video_id: video_id)
    video.destroy!
    VideoFileCleanupJob.perform_later(video.upload.public_id)
    video
  end

  def self.find(video_id:)
    video = Video.includes(:file, :upload).find_by(public_id: video_id)
    raise Video::NotFound unless video

    video
  end
  private_class_method :find

  def self.key(public_id:, name:)
    "videos/#{public_id}/#{name}"
  end

  def self.file_type?(content_type:, head:, size:)
    case content_type
    when "text/vtt" then head.start_with?("WEBVTT", "\xEF\xBB\xBFWEBVTT".b)
    when "video/webm" then head.start_with?(WEBM_HEADER)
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
    manifests, chapter_files = upload.files.partition { |file| file.name == CHAPTERS_FILE }
    raise Upload::Rejected, "invalid_chapter_files" unless manifests.first&.content_type == "text/vtt"

    chapters = VideoChaptersService.parse(bytes: UploadStorageService.read(upload: upload, name: CHAPTERS_FILE))
    validate_chapter_files(upload: upload, files: chapter_files, count: chapters.length)
    chapters
  rescue Video::InvalidChapters => error
    raise Upload::Rejected, error.message
  end
  private_class_method :validate

  def self.validate_chapter_files(upload:, files:, count:)
    names = (1..count).map { |number| VideoChaptersService.filename(number: number) }
    raise Upload::Rejected, "invalid_chapter_files" unless files.map(&:name).sort == names

    files.each do |file|
      head = UploadStorageService.read(upload: upload, name: file.name, length: WEBM_HEADER.bytesize)
      raise Upload::Rejected, "invalid_chapter_files" unless file_type?(content_type: file.content_type, head: head.to_s, size: file.byte_size)
    end
  end
  private_class_method :validate_chapter_files

  def self.expire(upload:)
    purge(public_id: upload.public_id) unless upload.state == "used"
  end

  def self.purge(public_id:)
    prefix = key(public_id: public_id, name: "")
    return if Video.exists?(storage_key: key(public_id: public_id, name: CHAPTERS_FILE))

    StorageConfigurationService.media_service.delete_prefixed(prefix)
    CdnService.purge_later(prefixes: [ StorageConfigurationService.media_url(key: prefix).delete_prefix("https://") ])
  rescue Aws::Errors::ServiceError, Seahorse::Client::NetworkingError, SystemCallError, Upload::StorageUnavailable
    raise Video::StorageUnavailable
  end
end
