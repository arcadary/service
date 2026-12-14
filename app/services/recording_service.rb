class RecordingService
  FILE = "recording.json"
  CONTENT_TYPE = "application/json"
  MAX_CHAPTERS = 1024
  MAX_BUTTONS = 65_535
  C64_REPLAY_DEFAULTS = {
    "vice_sound_sample_rate" => "48000", "vice_read_vicerc" => "disabled",
    "vice_drive_true_emulation" => "disabled", "vice_floppy_write_protection" => "enabled",
    "vice_autostart" => "enabled", "vice_easyflash_write_protection" => "enabled",
    "vice_mapper_select" => "---", "vice_mapper_start" => "---", "vice_mapper_r3" => "TOGGLE_VKBD"
  }.freeze
  C64_RECORDING_OPTIONS = {
    "vice_joyport" => [ "joystick_port", { "1" => "port_1", "2" => "port_2" } ],
    "vice_c64_model" => [ "video_standard", { "C64 PAL" => "pal", "C64 NTSC" => "ntsc" } ]
  }.freeze

  def self.find_by(public_id:)
    raise Recording::NotFound unless Recording::PUBLIC_ID.match?(public_id)

    recording = Recording.includes(video: :game).find_by(public_id: public_id)
    raise Recording::NotFound unless recording

    recording
  end

  def self.create(upload_id:, video_id:, sha1:, uploader:)
    file = CatalogService.file(sha1: sha1)
    release = file.release
    video = Video.find_by(public_id: video_id)
    raise Video::NotFound unless video
    unless release.game_id == video.game_id && release.system == video.system && Recording::CORES_BY_SYSTEM.key?(release.system)
      raise Video::TargetMismatch
    end

    UploadService.use(upload_id: upload_id, kind: "recording", uploader: uploader) do |upload|
      attributes = parse(bytes: staged(upload: upload), target_system: release.system)
      Recording.transaction do
        Recording.where(video: video, release: release).destroy_all
        Recording.create!(video: video, release: release, file: file, uploader: upload.uploader, **attributes)
      end
    end
  end

  def self.remove(recording_id:)
    recording = find_by(public_id: recording_id)
    recording.destroy!
    recording
  end

  def self.file_type?(content_type:, head:, size:)
    content_type == CONTENT_TYPE && head.lstrip.start_with?("{")
  end

  def self.check(upload:)
    parse(bytes: staged(upload: upload))
  end

  def self.expire(upload:); end

  def self.parse(bytes:, target_system: nil)
    source = decode(bytes: bytes)
    system, core_name, core_version = source.values_at("system", "coreName", "coreVersion")
    system = "gb" if system == "gameboy"
    expected_core = Recording::CORES_BY_SYSTEM[system]
    reject!("unsupported_system") unless expected_core
    raise Video::TargetMismatch if target_system && system != target_system
    reject!("unsupported_core") unless core_name == expected_core && core_version?(core_version)
    options = source["options"]
    input_overrides = if system == "c64"
      c64_input_overrides(options: options, keys: { "start_key" => source["startKey"], "select_key" => source["selectKey"] },
        button_actions: source["buttonActions"])
    elsif [ nil, {} ].include?(options) ||
        (expected_core == "SameBoy" && options == { "sameboy_model" => Recording::SAMEBOY_MODELS_BY_SYSTEM.fetch(system) })
      {}
    else
      reject!("unsupported_options")
    end

    chapters = valid_chapters(source: source)
    checkpoints = cumulative_checkpoints(chapters: chapters)
    video_start = source["videoStart"]
    chapter_starts = [ 0, *checkpoints.map { |checkpoint| checkpoint.fetch("frame") } ][0...-1]
    reject!("invalid_video_start") unless video_start.is_a?(Integer) && chapter_starts.include?(video_start)

    attributes = { core_name: core_name, core_version: core_version, video_start: video_start,
      frames: checkpoints.last.fetch("frame"), inputs: merged_inputs(chapters: chapters), checkpoints: checkpoints }
    attributes[:input_overrides] = input_overrides if input_overrides.present?
    attributes
  end

  def self.c64_input_overrides(options:, keys:, button_actions:)
    reject!("unsupported_options") unless options.nil? || options.is_a?(Hash)
    reject!("unsupported_options") unless button_actions.nil? || button_actions.is_a?(Hash)

    overrides = (options || {}).each_with_object({}) do |(option, value), result|
      if (mapping = C64_RECORDING_OPTIONS[option])
        setting, values = mapping
        result[setting] = values.fetch(value) { reject!("unsupported_options") }
      elsif !C64_REPLAY_DEFAULTS.key?(option) || value != C64_REPLAY_DEFAULTS[option]
        reject!("unsupported_options")
      end
    end
    keys.compact.each do |setting, key|
      reject!("unsupported_options") unless key.is_a?(String) && InputOverrides::C64_KEYS.key?(key.downcase)
      overrides[setting] = key.downcase
    end
    (button_actions || {}).each do |button, action|
      reject!("unsupported_options") unless InputOverrides::GAMEPAD_BUTTONS.include?(button) && InputOverrides::C64_ACTIONS.key?(action)
      overrides["#{button}_action"] = action
    end
    reject!("unsupported_options") if InputOverrides.conflicting?(overrides: overrides)
    overrides
  end
  private_class_method :c64_input_overrides

  def self.staged(upload:)
    files = upload.files.map { |file| [ file.name, file.content_type ] }
    reject!("invalid_recording_file") unless files == [ [ FILE, CONTENT_TYPE ] ]

    UploadStorageService.read(upload: upload, name: FILE)
  end
  private_class_method :staged

  def self.decode(bytes:)
    reject!("invalid_recording_file") if bytes.bytesize > Recording::FILE_BYTES

    text = bytes.dup.force_encoding(Encoding::UTF_8)
    source = JSON.parse(text) if text.valid_encoding?
    reject!("invalid_recording_file") unless source.is_a?(Hash)

    source
  rescue JSON::ParserError
    reject!("invalid_recording_file")
  end
  private_class_method :decode

  def self.core_version?(version)
    version.is_a?(String) && Recording::CORE_VERSION.match?(version)
  end
  private_class_method :core_version?

  def self.valid_chapters(source:)
    chapters = source["chapters"]
    unless chapters.is_a?(Array) && chapters.size.between?(1, MAX_CHAPTERS) && chapters.all? { |chapter| chapter?(chapter) } &&
        chapters.sum { |chapter| frames(chapter: chapter) } <= Recording::MAX_FRAMES
      reject!("invalid_recording_chapters")
    end

    chapters
  end
  private_class_method :valid_chapters

  def self.chapter?(chapter)
    return false unless chapter.is_a?(Hash)

    runs, picture = chapter.values_at("runs", "pictureSha1")
    picture.is_a?(String) && CatalogFile::SHA1.match?(picture) && runs.is_a?(Array) && runs.any? && runs.all? { |run| run?(run) }
  end
  private_class_method :chapter?

  def self.run?(run)
    return false unless run.is_a?(Array) && run.size == 2 && run.all?(Integer)

    buttons, count = run
    buttons.between?(0, MAX_BUTTONS) && count >= 1
  end
  private_class_method :run?

  def self.frames(chapter:)
    chapter.fetch("runs").sum(&:last)
  end
  private_class_method :frames

  def self.cumulative_checkpoints(chapters:)
    frame = 0
    chapters.map do |chapter|
      frame += frames(chapter: chapter)
      { "frame" => frame, "picture_sha1" => chapter.fetch("pictureSha1") }
    end
  end
  private_class_method :cumulative_checkpoints

  def self.merged_inputs(chapters:)
    chapters.flat_map { |chapter| chapter.fetch("runs") }.each_with_object([]) do |(buttons, count), merged|
      if merged.last&.first == buttons
        merged.last[1] += count
      else
        merged << [ buttons, count ]
      end
    end
  end
  private_class_method :merged_inputs

  def self.reject!(reason)
    raise Upload::Rejected, reason
  end
  private_class_method :reject!
end
