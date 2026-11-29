class VideoDecorator
  VERSION = 2
  PRELOAD = [ :encoding, { connections: :target_video } ].freeze

  def self.version
    [ VERSION, StorageConfigurationService.media_base_url, *VideoConnectionDecorator.version ]
  end

  def self.decorate(video)
    new(video)
  end

  def initialize(video)
    @video = video
    @encoding = video.encoding
    @next = video.connections.map { |connection| VideoConnectionDecorator.decorate(connection).as_json }
  end

  def as_json(*)
    { "id" => @video.public_id, "kind" => @video.kind, "title" => @video.title,
      "url" => StorageConfigurationService.media_url(key: VideoService.key(public_id: @encoding.public_id, name: VideoHlsService::PLAYLIST)) }
      .merge(@encoding.media.slice("duration", "chapters"))
      .merge(@next.empty? ? {} : { "next" => @next })
  end

  def internal_json
    as_json.merge(
      "next" => @next, "position" => @video.position, "created_at" => @video.created_at.utc.iso8601,
      "encoding" => { "id" => @encoding.public_id }.merge(@encoding.media.slice("format", "audio")).merge(
        "source_sha1" => @encoding.source_sha1, "capture" => @encoding.capture, "verification" => @encoding.verification,
        "files" => @encoding.files.size, "created_at" => @encoding.created_at.utc.iso8601
      ),
      "compatibility_result_ids" => @video.compatibility_results.map(&:id).sort
    )
  end
end
