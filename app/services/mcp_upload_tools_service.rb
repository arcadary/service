class McpUploadToolsService
  SCHEMA = CatalogDocumentSchema
  TEXT = McpToolService::TEXT
  ID = McpCatalogToolsService::POSITIVE_INTEGER
  ERRORS = {
    Upload::InvalidInput => "invalid_input", Upload::NotFound => "not_found", Game::NotFound => "not_found",
    Release::NotFound => "not_found", CatalogFile::NotFound => "not_found", Picture::NotFound => "not_found", Video::NotFound => "not_found",
    Recording::NotFound => "not_found",
    Upload::Expired => "upload_expired", Upload::Conflict => "upload_conflict", Upload::Incomplete => "upload_incomplete",
    Upload::Rejected => "upload_rejected", Picture::InvalidImage => "upload_rejected",
    Picture::TargetMismatch => "target_mismatch", Video::TargetMismatch => "target_mismatch", Recording::SettingsMismatch => "settings_mismatch",
    Upload::StorageDisabled => "uploads_disabled", Upload::StorageUnavailable => "storage_unavailable",
    Picture::StorageUnavailable => "storage_unavailable", Video::StorageUnavailable => "storage_unavailable",
    Video::AlreadyExists => "video_already_exists", Video::InvalidInput => "invalid_input", Picture::InvalidInput => "invalid_input",
    ActiveRecord::RecordInvalid => "invalid_input", ActiveRecord::RecordNotUnique => "conflict"
  }.freeze
  UPLOAD_ID = TEXT.merge(description: "ID returned by request_upload.").freeze
  FILE = SCHEMA.object(name: SCHEMA::TEXT, size: ID, received: ID, complete: { type: "boolean" },
    sha256: SCHEMA::NULL_TEXT.merge(pattern: "^[0-9a-f]{64}$")).freeze
  UPLOAD = SCHEMA.object(upload_id: SCHEMA::TEXT, type: { type: "string", enum: Upload::LIMITS.keys },
    state: { type: "string", enum: Upload::STATES }, uploader: SCHEMA::TEXT,
    expires_at: { type: "string", format: "date-time" }, rejection_reason: SCHEMA::NULL_TEXT, files: SCHEMA.array(FILE)).freeze
  PICTURE = SCHEMA.object(**SCHEMA::PICTURE.fetch(:properties).merge(id: ID, release_id: SCHEMA::NULL_NUMBER, uploader: SCHEMA::TEXT,
    review_status: SCHEMA::NULL_TEXT.merge(enum: [ *Picture::REVIEW_STATUSES, nil ])))
  RECORDING = SCHEMA.object(id: SCHEMA::TEXT, release_id: ID, sha1: SCHEMA::SHA1, core_version: SCHEMA::TEXT, frames: ID).freeze
  VIDEO = SCHEMA.object(**SCHEMA::VIDEO.fetch(:properties).merge(sha1: SCHEMA::SHA1, uploader: SCHEMA::TEXT,
    recordings: SCHEMA.array(RECORDING)))
  NEW = McpCatalogToolsService::NEW
  EDIT = { read_only_hint: false, destructive_hint: true, idempotent_hint: false }.freeze
  READ = { read_only_hint: true, idempotent_hint: true }.freeze
  TOOLS = {
    "request_upload" => {
      description: "Start a 24-hour upload for a PNG screenshot or a PNG or JPEG poster or landscape, a video package with chapters.vtt and one AV1 + Opus WebM file per cue, " \
        "or a playthrough recording.json. PUT each file to upload_url followed by its package-relative name. " \
        "Use Content-Digest for each request and Content-Range for files sent in parts.",
      input: { type: { type: "string", enum: Upload::LIMITS.keys } },
      output: SCHEMA.object(**UPLOAD.fetch(:properties).slice(:upload_id, :type, :expires_at, :uploader),
        upload_url: { type: "string", format: "uri" }, limits: { type: "object" }), annotations: NEW
    },
    "confirm_upload" => {
      description: "Stop file transfers and check the complete upload in the background. Call again until confirmed or rejected. " \
        "An upload_incomplete error means there are still parts to send.",
      input: { upload_id: UPLOAD_ID }, output: UPLOAD, annotations: NEW.merge(idempotent_hint: true)
    },
    "upload_screenshot" => {
      description: "Publish a confirmed image with its licence. Supply release_id, the source release, for a title or gameplay screenshot, and game_id for a poster or landscape. " \
        "A duplicate on the same system returns the existing picture. Screenshots are PNGs up to 1 MiB within the system's capture size. " \
        "Artwork applies to every system of the game, and a new one replaces the current one. Each game has at most one poster " \
        "(portrait artwork, taller than wide, up to 1280x1920) and one landscape (wide backdrop artwork, wider than tall, up to 1920x1080), as PNG or JPEG; both are stored as WebP.",
      input: { upload_id: UPLOAD_ID, release_id: ID, game_id: TEXT, kind: { type: "string", enum: Picture::KINDS }, licence: TEXT },
      optional: %w[release_id game_id], output: PICTURE, annotations: NEW
    },
    "upload_video" => {
      description: "Publish a confirmed video for the game and system of the exact recorded file. Include a title for a new video. " \
        "One video per game and system. Supply its video_id to replace it or receive video_already_exists. " \
        "Replacing the video package removes recordings with a video timeline.",
      input: { upload_id: UPLOAD_ID, sha1: SCHEMA::SHA1, kind: { type: "string", enum: Video::KINDS }, title: TEXT, video_id: TEXT,
        is_sample: { type: "boolean", description: "New videos default to full playthroughs; omitting this on replacement keeps the current value." } },
      optional: %w[title video_id is_sample], output: VIDEO, annotations: EDIT
    },
    "upload_recording" => {
      description: "Publish a confirmed recording.json for a video and the release of the exact file it was checked with. " \
        "An Amiga recording's Kickstart, disk count, drive count and button actions must equal the release's, or settings_mismatch is returned. " \
        "A recording that exists for that video and release is replaced under a new ID.",
      input: { upload_id: UPLOAD_ID, video_id: TEXT, sha1: SCHEMA::SHA1 }, output: RECORDING, annotations: EDIT
    },
    "list_screenshots" => {
      description: "List a game's pictures, their IDs and review status in display order. Supply system to list only that system's screenshots.",
      input: { game_id: TEXT, system: TEXT }, optional: %w[system], output: SCHEMA.array(PICTURE), annotations: READ
    },
    "approve_screenshot" => {
      description: "Approve one screenshot, poster or landscape by picture ID. Repeat calls return the approved picture. Approval only records the review status.",
      input: { picture_id: ID }, output: PICTURE, annotations: NEW.merge(idempotent_hint: true)
    },
    "update_screenshot" => {
      description: "Change a screenshot's licence, kind or zero-based position within its game, system and kind. A new kind defaults to its last slot. A screenshot moved to poster or landscape applies to the whole game and cannot move back.",
      input: { picture_id: ID, kind: { type: "string", enum: Picture::KINDS }, position: { type: "integer", minimum: 0 }, licence: TEXT },
      optional: %w[kind position licence], output: PICTURE, annotations: EDIT.merge(idempotent_hint: true)
    },
    "remove_screenshot" => {
      description: "Remove a picture and queue deletion and cache purging of its image. Without a poster, the first title screenshot is the cover.",
      input: { picture_id: ID }, output: PICTURE, annotations: EDIT
    },
    "list_videos" => {
      description: "List a game's videos, their IDs and their recordings in display order. Supply system to filter the list.",
      input: { game_id: TEXT, system: TEXT }, optional: %w[system], output: SCHEMA.array(VIDEO), annotations: READ
    },
    "update_video" => {
      description: "Change a video's sample designation or title. Position must be zero if supplied.",
      input: { video_id: TEXT, title: TEXT, position: { type: "integer", minimum: 0 }, is_sample: { type: "boolean" } }, optional: %w[title position is_sample],
      output: VIDEO, annotations: EDIT.merge(idempotent_hint: true)
    },
    "remove_video" => {
      description: "Remove a video with its recordings and queue deletion and cache purging of its WebVTT and WebM files.",
      input: { video_id: TEXT }, output: VIDEO, annotations: EDIT
    },
    "remove_recording" => {
      description: "Remove a recording by ID. The launcher stops offering to continue playing from its video on that release.",
      input: { recording_id: TEXT }, output: RECORDING, annotations: EDIT
    }
  }.freeze

  def self.tools
    McpToolService.tools(definitions: TOOLS, errors: ERRORS) { |name, input, context| perform(tool: name, input: input, context: context) }
  end

  def self.perform(tool:, input:, context:)
    actor = context.fetch(:actor)
    case tool
    when "request_upload" then start(type: input.fetch(:type), uploader: actor, base_url: context.fetch(:base_url))
    when "confirm_upload" then UploadDecorator.decorate(UploadService.confirm(**input, uploader: actor)).as_json
    when "upload_screenshot" then PictureDecorator.admin(ScreenshotService.create(**input, uploader: actor))
    when "upload_video" then VideoDecorator.admin(VideoService.create(**input, uploader: actor))
    when "upload_recording" then RecordingDecorator.admin(RecordingService.create(**input, uploader: actor))
    when "list_screenshots" then media(**input, association: :pictures, includes: :upload).map { |picture| PictureDecorator.admin(picture) }
    when "approve_screenshot" then PictureDecorator.admin(ScreenshotReviewService.approve(**input))
    when "update_screenshot" then PictureDecorator.admin(ScreenshotService.update(**input))
    when "remove_screenshot" then PictureDecorator.admin(ScreenshotService.remove(**input))
    when "list_videos" then media(**input, association: :videos, includes: [ :file, :upload, { recordings: :file } ]).map { |video| VideoDecorator.admin(video) }
    when "update_video" then VideoDecorator.admin(VideoService.update(**input))
    when "remove_video" then VideoDecorator.admin(VideoService.remove(**input))
    when "remove_recording" then RecordingDecorator.admin(RecordingService.remove(**input))
    end
  end
  private_class_method :perform

  def self.start(type:, uploader:, base_url:)
    upload = UploadService.create(kind: type, uploader: uploader)
    UploadDecorator.decorate(upload).as_json.slice("upload_id", "type", "expires_at", "uploader").merge(
      "upload_url" => "#{base_url}/v1/uploads/#{upload.public_id}/files/", "limits" => upload.limits
    )
  end
  private_class_method :start

  def self.media(game_id:, association:, includes:, system: nil)
    game = Game.find_by(public_id: game_id)
    raise Game::NotFound unless game

    records = game.public_send(association).includes(includes)
    system ? records.where(system: system) : records
  end
  private_class_method :media
end
