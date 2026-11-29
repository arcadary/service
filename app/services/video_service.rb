class VideoService
  TIMESTAMP = { type: "string", maxLength: 64, pattern: "(Z|[+-][0-9]{2}:[0-9]{2})$", description: "ISO 8601 with a time zone." }.freeze
  CAPTURE = {
    type: "object", additionalProperties: false, required: %w[tool version captured_at],
    properties: { tool: { type: "string", minLength: 1, maxLength: 200 }, version: { type: "string", minLength: 1, maxLength: 200 }, captured_at: TIMESTAMP }
  }.freeze
  VERIFICATION = {
    type: "object", additionalProperties: false,
    required: %w[source_sha1 payload_sha1 relationship method result verifier verified_at evidence],
    description: "Explains a source_sha1 that is not one of the release's media. removed_bytes goes with trailing_padding only.",
    properties: {
      source_sha1: McpToolService::SHA1, payload_sha1: McpToolService::SHA1.merge(description: "The release medium the source corresponds to."),
      relationship: { type: "string", enum: %w[trailing_padding verified_equivalence] }, removed_bytes: { type: "integer", minimum: 1 },
      method: { type: "string", minLength: 1, maxLength: 8000 }, result: { type: "string", enum: %w[success] },
      verifier: { type: "string", minLength: 1, maxLength: 8000, description: "The admin username." }, verified_at: TIMESTAMP,
      evidence: { type: "string", minLength: 1, maxLength: 8000, description: "Names exactly source_sha1 and payload_sha1." }
    }
  }.freeze

  def self.create(upload_id:, release_id:, kind:, source_sha1:, capture:, verifier:, title: nil, video_id: nil, verification: nil)
    raise Upload::InvalidInput unless Video::KINDS.include?(kind)
    raise Video::InvalidInput unless video_id || title

    capture = capture.to_h.stringify_keys
    verification = verification!(verification.to_h.stringify_keys, source_sha1: source_sha1, verifier: verifier) if verification
    release = ReleaseService.find(public_id: release_id)
    raise Video::TargetMismatch unless member?(release: release, source_sha1: source_sha1, verification: verification)

    replaced = nil
    video = UploadService.use(upload_id: upload_id, kind: "video") do |upload|
      Video.transaction do
        target = video_id ? replaceable(release: release, video_id: video_id, kind: kind) : addition(release: release, kind: kind)
        replaced = target.encoding
        files = upload.files.map { |file| file.slice(:name, :byte_size, :sha256, :content_type) }
        within_chapter_budget!(release: release, media: upload.media, files: files, replaced: replaced)
        replaced&.destroy!
        target.title = title if title
        target.save!
        VideoEncoding.create!(video: target, public_id: upload.public_id, source_sha1: source_sha1, verification: verification,
          capture: capture.merge("captured_at" => timestamp(capture.fetch("captured_at"))), media: upload.media, files: files)
        target
      end
    end
    discard(public_id: replaced.public_id) if replaced
    video.reload
  end

  def self.update(video_id:, title: nil, position: nil)
    video = find(video_id: video_id)
    Video.transaction do
      video.update!(title: title) if title
      place(records: video.release.videos.where(kind: video.kind).to_a, record: video, position: position) if position
    end
    video.release
  end

  def self.remove(video_id:)
    video = find(video_id: video_id)
    withdraw(public_id: video.encoding.public_id)
    Video.transaction do
      sources = Video.where(id: video.incoming_connections.select(:source_video_id)).to_a
      video.destroy!
      arrange(records: video.release.videos.where(kind: video.kind).to_a)
      sources.each { |source| arrange(records: source.connections.to_a) }
    end
    video.release
  end

  def self.find(video_id:)
    video = Video.includes(:release, :encoding).find_by(public_id: video_id.to_s)
    raise Video::NotFound unless video

    video
  end

  def self.place(records:, record:, position:)
    others = records - [ record ]
    raise Video::InvalidInput if position > others.size

    arrange(records: others.insert(position, record))
  end

  def self.arrange(records:)
    offset = records.map(&:position).max.to_i + 1
    moved = records.each_with_index.reject { |record, index| record.position == index }
    moved.each { |record, index| record.update!(position: offset + index) }
    moved.each { |record, index| record.update!(position: index) }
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
    else false
    end
  end

  def self.check(upload:)
    files = upload.files.to_a
    reader = ->(path:, range: nil) { UploadStorageService.read(upload: upload, name: path, range: range) }
    media = VideoHlsService.validate(files: files, reader: reader)
    files.each { |file| store(upload: upload, file: file) }
    media
  rescue Video::InvalidHls
    raise Upload::Rejected, "invalid_hls"
  end

  def self.expire(upload:)
    delete_files(public_id: upload.public_id) unless upload.state == "used"
  end

  def self.purge(public_id:)
    return if VideoEncoding.exists?(public_id: public_id)

    withdraw(public_id: public_id)
  end

  def self.discard(public_id:)
    purge(public_id: public_id)
  rescue Video::StorageUnavailable
    VideoFileCleanupJob.perform_later(public_id)
  end
  private_class_method :discard

  def self.withdraw(public_id:)
    delete_files(public_id: public_id)
    CdnService.purge_later(prefixes: [ StorageConfigurationService.media_url(key: key(public_id: public_id, name: "")).sub(%r{\A\w+://}, "") ])
  end
  private_class_method :withdraw

  def self.store(upload:, file:)
    path = UploadStorageService.path(upload: upload, name: file.name)
    begin
      path.open("rb") do |io|
        StorageConfigurationService.media_service.upload(key(public_id: upload.public_id, name: file.name), io,
          checksum: Digest::MD5.file(path).base64digest, content_type: file.content_type)
      end
    rescue StandardError
      raise Upload::StorageUnavailable
    end
  end
  private_class_method :store

  def self.delete_files(public_id:)
    StorageConfigurationService.media_service.delete_prefixed(key(public_id: public_id, name: ""))
  rescue StandardError
    raise Video::StorageUnavailable
  end
  private_class_method :delete_files

  def self.addition(release:, kind:)
    count = release.videos.where(kind: kind).count
    raise Video::LimitReached if count >= Video::LIMIT

    Video.new(release: release, kind: kind, position: count)
  end
  private_class_method :addition

  def self.replaceable(release:, video_id:, kind:)
    video = find(video_id: video_id)
    raise Video::TargetMismatch unless video.release_id == release.id
    raise Video::InvalidInput unless video.kind == kind

    video
  end
  private_class_method :replaceable

  def self.within_chapter_budget!(release:, media:, files:, replaced:)
    others = VideoEncoding.joins(:video).where(videos: { release_id: release.id }).where.not(id: replaced&.id).pluck(:media, :files)
    encodings = [ *others, [ media, files ] ]
    cues = encodings.sum { |encoded, _| encoded.fetch("chapters").size }
    bytes = encodings.sum { |_, listed| listed.sum { |file| file["name"] == VideoHlsService::CHAPTERS ? file["byte_size"] : 0 } }
    raise Video::ChapterBudgetExceeded if cues > Video::CHAPTER_CUES || bytes > Video::CHAPTER_BYTES
  end
  private_class_method :within_chapter_budget!

  def self.member?(release:, source_sha1:, verification:)
    media = release.media_files.pluck(:sha1)
    verification ? media.exclude?(source_sha1) && media.include?(verification.fetch("payload_sha1")) : media.include?(source_sha1)
  end
  private_class_method :member?

  def self.verification!(value, source_sha1:, verifier:)
    payload = value.fetch("payload_sha1")
    unless value.fetch("source_sha1") == source_sha1 && payload != source_sha1 && value.fetch("verifier") == verifier &&
        value.fetch("evidence").scan(/[0-9a-fA-F]{40}/).sort == [ source_sha1, payload ].sort &&
        (value.fetch("relationship") == "trailing_padding") == value.key?("removed_bytes")
      raise Upload::InvalidInput
    end
    value.merge("verified_at" => timestamp(value.fetch("verified_at")))
  end
  private_class_method :verification!

  def self.timestamp(value)
    Time.iso8601(value).utc.iso8601(6)
  rescue ArgumentError
    raise Upload::InvalidInput
  end
  private_class_method :timestamp
end
