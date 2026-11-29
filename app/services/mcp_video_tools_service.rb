class McpVideoToolsService
  ERRORS = {
    Release::ReleaseNotFound => "not_found", Video::NotFound => "not_found", Video::StorageUnavailable => "storage_unavailable",
    Video::InvalidInput => "invalid_input", Video::InvalidConnection => "invalid_input", ActiveRecord::RecordInvalid => "invalid_input"
  }.freeze
  CHAPTER = {
    type: "object", additionalProperties: false, required: %w[start end title],
    properties: { start: { type: "number", minimum: 0 }, end: { type: "number", minimum: 0 }, title: { type: "string", minLength: 1 } }
  }.freeze
  TITLE = McpToolService::TEXT.merge(maxLength: Video::TEXT_LENGTH).freeze
  POSITION = { type: "integer", minimum: 0, maximum: Video::LIMIT - 1 }.freeze
  VIDEO_ID = McpToolService::TEXT.merge(description: "The video's id from upload_video or list_videos.").freeze
  CHOICE = {
    type: "object", additionalProperties: false, required: %w[video_id],
    properties: {
      video_id: { type: "string", description: "The id of the video this choice plays, of the same release and kind." },
      label: TITLE.merge(description: "What the choice says; without one, show the target's title.")
    }
  }.freeze
  PUBLIC_VIDEO = {
    type: "object", additionalProperties: false, required: %w[id kind title url duration chapters],
    properties: {
      id: { type: "string", description: "The video's stable id, a UUID: it stays when the video is re-encoded, while its url changes." },
      kind: { type: "string", enum: Video::KINDS }, title: TITLE,
      url: { type: "string", format: "uri", pattern: "^https://.*/index\\.m3u8$" },
      duration: { type: "number", minimum: 0 }, chapters: { type: "array", maxItems: Video::CHAPTER_CUES, items: CHAPTER },
      next: { type: "array", minItems: 1, maxItems: Video::LIMIT - 1, items: CHOICE,
              description: "The choices offered when this video ends, in order; absent when there are none." }
    }
  }.freeze
  ENCODING = McpToolService.object_schema(properties: {
    id: { type: "string", description: "The upload's id, which names the encoding's files in its url." },
    format: { type: "string", enum: %w[ts fmp4] }, audio: { type: [ "boolean", "null" ] },
    source_sha1: { type: "string" }, capture: { type: "object" }, verification: { type: [ "object", "null" ] },
    files: { type: "integer" }, created_at: { type: "string", format: "date-time" }
  }).freeze
  VIDEO = McpToolService.object_schema(properties: PUBLIC_VIDEO.fetch(:properties).merge(
    next: { type: "array", maxItems: Video::LIMIT - 1, items: CHOICE },
    position: POSITION.merge(description: "Its place among the release's videos of its kind; 0 is the entry."),
    created_at: { type: "string", format: "date-time" }, encoding: ENCODING,
    compatibility_result_ids: { type: "array", items: { type: "integer" } }
  )).freeze
  LISTING = McpToolService.object_schema(properties: { release_id: { type: "string" }, videos: { type: "array", items: VIDEO } }).freeze
  TOOLS = {
    "list_videos" => {
      description: "List the release's videos as its public JSON links them, each kind in position order, the entry (position 0) first, " \
        "with each video's id, position, title and connections (next: the choices offered when it ends), its encoding's internal fields " \
        "(the upload id in its url, source_sha1, capture, verification, format, audio, file count) and the ids of the compatibility " \
        "results it is attached to.",
      input: { release_id: McpToolService::RELEASE_ID },
      output: LISTING,
      annotations: { read_only_hint: true, destructive_hint: false, idempotent_hint: true }
    },
    "update_video" => {
      description: "Change a video's title, or move it to position among the release's videos of its kind; the others shift to make room. " \
        "Position 0 is the entry, which the launcher plays first. Returns the release's videos.",
      input: { video_id: VIDEO_ID, title: TITLE.merge(description: "What the launcher shows for the video."),
               position: POSITION.merge(description: "The new position, at most the index of the kind's last video.") },
      optional: %w[title position],
      output: LISTING,
      annotations: { read_only_hint: false, destructive_hint: false, idempotent_hint: true }
    },
    "connect_videos" => {
      description: "Offer target_video_id as a choice when source_video_id ends, with an optional label (the launcher shows the target's " \
        "title without one). Both must be videos of the same release and kind. Refused with invalid_input and a reason: self (the source " \
        "itself), other_release, other_kind, or cycle (the target already leads back to the source). Without position the choice goes " \
        "after the source's last one; with it, it is inserted there and later choices shift. Connecting a pair again sets its label " \
        "(none clears it) and, with position, moves it. Returns the release's videos.",
      input: { source_video_id: VIDEO_ID, target_video_id: VIDEO_ID, position: POSITION.merge(description: "Where the choice goes among the source's choices."),
               label: TITLE.merge(description: "What the choice says.") },
      optional: %w[position label],
      output: LISTING,
      annotations: { read_only_hint: false, destructive_hint: false, idempotent_hint: true }
    },
    "disconnect_videos" => {
      description: "Remove the choice of target_video_id from source_video_id; later choices move up. not_found when they are not connected. " \
        "Returns the release's videos.",
      input: { source_video_id: VIDEO_ID, target_video_id: VIDEO_ID },
      output: LISTING,
      annotations: { read_only_hint: false, destructive_hint: true, idempotent_hint: false }
    },
    "remove_video" => {
      description: "Withdraw a video: delete its encoding's files from the public media bucket and purge them from the CDN, detach it from " \
        "compatibility results (the results stay), remove its connections both ways and drop it from the release's public JSON. Later " \
        "videos of its kind move up, so removing the entry makes the next one the entry. Returns the release's remaining videos.",
      input: { video_id: VIDEO_ID },
      output: LISTING,
      annotations: { read_only_hint: false, destructive_hint: true, idempotent_hint: true }
    }
  }.freeze

  def self.tools
    McpToolService.tools(definitions: TOOLS, errors: ERRORS) { |name, arguments, _context| perform(tool: name, arguments: arguments) }
  end

  def self.perform(tool:, arguments:)
    case tool
    when "list_videos" then listing(release: ReleaseService.find(public_id: arguments.fetch(:release_id)))
    when "update_video" then listing(release: VideoService.update(**arguments))
    when "connect_videos" then listing(release: VideoConnectionService.connect(**arguments))
    when "disconnect_videos" then listing(release: VideoConnectionService.disconnect(**arguments))
    when "remove_video" then listing(release: VideoService.remove(**arguments))
    end
  end
  private_class_method :perform

  def self.listing(release:)
    videos = release.videos.includes(:compatibility_results, *VideoDecorator::PRELOAD)
    { "release_id" => release.public_id, "videos" => videos.map { |video| VideoDecorator.decorate(video).internal_json } }
  end
  private_class_method :listing
end
