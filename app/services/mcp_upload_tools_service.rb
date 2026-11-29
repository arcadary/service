class McpUploadToolsService
  ERRORS = {
    Upload::InvalidInput => "invalid_input", Screenshot::InvalidKind => "invalid_input",
    Upload::NotFound => "not_found", Release::ReleaseNotFound => "not_found",
    Upload::Expired => "upload_expired", Upload::Conflict => "upload_conflict", Upload::Incomplete => "upload_incomplete",
    Screenshot::InvalidImage => "upload_rejected", Screenshot::LimitReached => "screenshot_limit_reached", Video::TargetMismatch => "target_mismatch",
    Upload::StorageDisabled => "uploads_disabled",
    Upload::StorageUnavailable => "storage_unavailable", Screenshot::StorageUnavailable => "storage_unavailable",
    Video::StorageUnavailable => "storage_unavailable", Video::InvalidInput => "invalid_input", ActiveRecord::RecordInvalid => "invalid_input",
    Video::NotFound => "not_found", Video::LimitReached => "video_limit_reached", Video::ChapterBudgetExceeded => "chapter_budget_exceeded"
  }.freeze
  UPLOAD_ID = McpToolService::TEXT.merge(description: "upload_id returned by request_upload.").freeze
  FILE = McpToolService.object_schema(properties: {
    name: { type: "string" }, size: { type: "integer", minimum: 1, description: "The whole file's size in bytes." },
    received: { type: "integer", minimum: 1, description: "Bytes stored so far; the next part starts at this offset." },
    complete: { type: "boolean", description: "Whether every byte has arrived." },
    sha256: { type: [ "string", "null" ], pattern: "^[0-9a-f]{64}$", description: "The whole file's SHA-256 once complete, otherwise null." }
  }).freeze
  UPLOAD = McpToolService.object_schema(properties: {
    upload_id: { type: "string" }, type: { type: "string", enum: Upload::LIMITS.keys }, state: { type: "string", enum: Upload::STATES },
    expires_at: { type: "string", format: "date-time" }, rejection_reason: { type: [ "string", "null" ] }, files: { type: "array", items: FILE }
  }).freeze
  TOOLS = {
    "request_upload" => {
      description: "Start an upload of a screenshot (one PNG) or a video (an HLS package: index.m3u8 with MPEG-TS or " \
        "fragmented MP4 media and an optional chapters.vtt, see " \
        "https://github.com/arcadary/service/blob/main/docs/mcp.md#video-packages). PUT each file to upload_url followed " \
        "by its package-relative name, with the same Basic credentials, its Content-Type and its SHA-256 in Content-Digest " \
        "(sha-256=:BASE64:), within limits. A file over limits.part_bytes goes in parts with Content-Range, as " \
        "https://github.com/arcadary/service/blob/main/README.md#large-files-in-parts describes. Then call " \
        "confirm_upload. Expires 24 hours after this call.",
      input: { type: { type: "string", enum: Upload::LIMITS.keys } },
      output: McpToolService.object_schema(properties: {
        upload_id: { type: "string" }, type: { type: "string" }, expires_at: { type: "string", format: "date-time" },
        upload_url: { type: "string", format: "uri" }, limits: { type: "object" }
      }),
      annotations: { read_only_hint: false, destructive_hint: false, idempotent_hint: false }
    },
    "confirm_upload" => {
      description: "Close an upload to further files and check it as a whole in the background: one PNG, or an HLS package " \
        "whose playlists, segments and chapters agree, which is then copied to the public media bucket, not yet linked from " \
        "any release. Returns state checking; call it again until it is confirmed, or rejected with rejection_reason (its " \
        "files are deleted). Back at receiving means the check could not finish: confirm again. upload_incomplete means " \
        "a file still lacks parts: send them first.",
      input: { upload_id: UPLOAD_ID },
      output: UPLOAD,
      annotations: { read_only_hint: false, destructive_hint: false, idempotent_hint: true }
    },
    "upload_screenshot" => {
      description: "Add a confirmed screenshot upload to the release. kind title replaces the release's title screenshot; " \
        "gameplay goes after its last gameplay screenshot, at most #{Screenshot::GAMEPLAY_LIMIT} (screenshot_limit_reached). An image the release " \
        "already has, of either kind, returns that screenshot unchanged. The PNG must decode within the release system's " \
        "size limits. Uses the game's image licence; grants no new rights.",
      input: { upload_id: UPLOAD_ID, release_id: McpToolService::RELEASE_ID, kind: { type: "string", enum: Screenshot::KINDS } },
      output: McpToolService.object_schema(properties: { release_id: { type: "string" }, screenshot: McpScreenshotToolsService::SCREENSHOT }),
      annotations: { read_only_hint: false, destructive_hint: true, idempotent_hint: false }
    },
    "upload_video" => {
      description: "Publish a confirmed video upload on the release. Without video_id it adds a new video of the given kind " \
        "(playthrough) after the kind's last one, with the required title, at most #{Video::LIMIT} per kind (video_limit_reached). " \
        "With video_id it replaces that video's encoding instead: the video keeps its id, position, connections, compatibility " \
        "attachments and, unless title is given, its title; its url changes, and the old encoding's files are deleted and purged " \
        "from the CDN. Sending a video again without video_id adds a second video. The release's videos share one chapter budget, " \
        "#{Video::CHAPTER_CUES} cues and #{Video::CHAPTER_BYTES / 1.megabyte} MiB of chapters.vtt in total (chapter_budget_exceeded). " \
        "The release's public JSON links it for anyone to watch. source_sha1 is the captured medium's SHA-1 and must belong to the " \
        "release, unless verification attests how it differs from a release medium.",
      input: { upload_id: UPLOAD_ID, release_id: McpToolService::RELEASE_ID, kind: { type: "string", enum: Video::KINDS },
               source_sha1: McpToolService::SHA1, capture: VideoService::CAPTURE, verification: VideoService::VERIFICATION,
               title: McpVideoToolsService::TITLE.merge(description: "What the launcher shows for the video. Required without video_id."),
               video_id: McpVideoToolsService::VIDEO_ID.merge(description: "The release's video, from list_videos, whose encoding this upload replaces.") },
      optional: %w[verification title video_id],
      output: McpToolService.object_schema(properties: { release_id: { type: "string" }, video: McpVideoToolsService::VIDEO }),
      annotations: { read_only_hint: false, destructive_hint: true, idempotent_hint: false }
    }
  }.freeze

  def self.tools
    McpToolService.tools(definitions: TOOLS, errors: ERRORS) { |name, arguments, context| perform(tool: name, arguments: arguments, context: context) }
  end

  def self.perform(tool:, arguments:, context:)
    case tool
    when "request_upload"
      upload = UploadService.create(kind: arguments.fetch(:type))
      UploadDecorator.decorate(upload).as_json.slice("upload_id", "type", "expires_at").merge(
        "upload_url" => "#{context.fetch(:base_url)}/v1/uploads/#{upload.public_id}/files/", "limits" => upload.limits)
    when "confirm_upload"
      UploadDecorator.decorate(UploadService.confirm(**arguments)).as_json
    when "upload_screenshot"
      screenshot = ScreenshotService.create(**arguments)
      { "release_id" => arguments.fetch(:release_id), "screenshot" => ScreenshotDecorator.decorate(screenshot).admin_json }
    when "upload_video"
      video = VideoService.create(**arguments, verifier: context.fetch(:admin))
      { "release_id" => arguments.fetch(:release_id), "video" => VideoDecorator.decorate(video).internal_json }
    end
  end
  private_class_method :perform
end
