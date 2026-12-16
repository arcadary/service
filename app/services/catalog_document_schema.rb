module CatalogDocumentSchema
  NULL_TEXT = { type: [ "string", "null" ] }.freeze
  NULL_NUMBER = { type: [ "integer", "null" ] }.freeze
  TEXT = { type: "string" }.freeze
  INTEGER = { type: "integer" }.freeze
  SHA1 = { type: "string", pattern: "^[0-9a-f]{40}$" }.freeze
  FILE_STATUS = { type: "string", enum: CatalogFile::STATUSES }.freeze

  def self.object(optional: [], **properties)
    { type: "object", additionalProperties: false, required: properties.keys.map(&:to_s) - optional, properties: properties }
  end

  def self.array(items)
    { type: "array", items: items }
  end

  DISK_COUNT = { type: "integer", minimum: 2, maximum: Release::MAX_DISK_COUNT, description: "Number of disks in a multi-disk Amiga release." }.freeze
  DISK_NUMBER = { type: "integer", minimum: 1, maximum: Release::MAX_DISK_COUNT, description: "The file's disk slot in a multi-disk Amiga release, numbered from 1." }.freeze
  SHARED_DISK = object(sha1: SHA1, disk_number: DISK_NUMBER.merge(minimum: 2,
    description: "The shared file's secondary disk slot, which must match the owning release's slot.")).freeze
  SHARED_DISKS = array(SHARED_DISK).merge(uniqueItems: true,
    description: "Compatible secondary disks explicitly shared by other Amiga releases of the same game at the same slot. Each checksum retains its original release.").freeze
  AMIGA_DRIVE_COUNT = { type: "integer", minimum: 2, maximum: Release::MAX_AMIGA_DRIVE_COUNT,
    description: "Confirmed simultaneous floppy drives for a multi-disk Amiga release. Must equal the smaller of disk_count and 4. Omit for one drive." }.freeze
  FILE = object(optional: %w[disk_number], sha1: SHA1, status: FILE_STATUS, disk_number: DISK_NUMBER).freeze
  LOOKUP = object(sha1: SHA1, status: FILE_STATUS, game_id: TEXT, system: TEXT, region: NULL_TEXT, revision: NULL_TEXT).freeze
  PICTURE = object(system: NULL_TEXT, kind: { type: "string", enum: Picture::KINDS }, position: INTEGER,
    width: INTEGER, height: INTEGER, licence: TEXT, url: TEXT).freeze
  VIDEO = object(id: TEXT, system: TEXT, kind: { type: "string", enum: Video::KINDS }, title: TEXT, position: INTEGER,
    is_sample: { type: "boolean" }, duration: INTEGER, chapters: array(object(start: { type: "number" }, title: TEXT, url: TEXT))).freeze
  RECORDING_REFERENCE = object(optional: %w[amiga_setup], id: TEXT, video_id: TEXT, amiga_setup: Recording::AMIGA_SETUP_SCHEMA).freeze
  VIDEO_TIMELINE = object(frames_per_second: INTEGER.merge(enum: [ 50, 60 ]),
    segments: array(array(INTEGER.merge(minimum: 1)).merge(minItems: 2, maxItems: 2,
      description: "First source frame after power-on and number of consecutive frames"))
      .merge(minItems: 1, maxItems: RecordingService::MAX_VIDEO_SEGMENTS)).freeze
  RECORDING = object(optional: %w[input_overrides video_timeline amiga_setup], id: TEXT, video_id: TEXT, core: object(name: TEXT, version: TEXT), video_start: INTEGER, frames: INTEGER,
    inputs: array(oneOf: [
      array(INTEGER).merge(minItems: 2, maxItems: 2, description: "Buttons and frames"),
      array(INTEGER).merge(minItems: 6, maxItems: 6, description: "N64 buttons, frames, stick X/Y and C-stick X/Y")
    ]),
    checkpoints: array(object(frame: INTEGER, picture_sha1: SHA1)), input_overrides: Recording::INPUT_OVERRIDES_SCHEMA,
    video_timeline: VIDEO_TIMELINE, amiga_setup: Recording::AMIGA_SETUP_SCHEMA).freeze
  VERIFICATION = object(status: { type: "string", enum: Release::VERIFICATION_STATUSES }, reason: NULL_TEXT,
    core_version: NULL_TEXT, tested_at: NULL_TEXT.merge(format: "date-time")).freeze
  KICKSTART = { type: "string", enum: Release::KICKSTARTS.keys, description: "Required Amiga model and Kickstart for the release: a500-1.3 (A500, Kickstart 1.3), a500plus-2.04 (A500+, Kickstart 2.04) or a1200-3.1 (A1200, Kickstart 3.1)." }.freeze
  AMIGA_KICKSTART_RULE = { oneOf: [
    { required: %w[kickstart], properties: { system: { enum: %w[amiga] } } },
    { not: { anyOf: [ { required: %w[kickstart] }, { properties: { system: { enum: %w[amiga] } } } ] } }
  ] }.freeze
  AMIGA_DISK_RULE = { oneOf: [
    { required: %w[disk_count], properties: { system: { enum: %w[amiga] }, files: array({ required: %w[disk_number] }) } },
    { not: { anyOf: [ { required: %w[disk_count] }, { required: %w[amiga_drive_count] }, { required: %w[shared_disks] } ] },
      properties: { files: array({ not: { required: %w[disk_number] } }) } }
  ] }.freeze
  MAME_SHORTNAME = TEXT.merge(pattern: "^[a-z0-9_]+$", maxLength: Release::MAX_MAME_SHORTNAME_LENGTH,
    description: "Arcade machine shortname from the pinned MAME catalog, without the .zip extension.").freeze
  MAME_SHORTNAME_RULE = { oneOf: [
    { required: %w[mame_shortname], properties: { system: { enum: %w[arcade] } } },
    { not: { required: %w[mame_shortname] } }
  ] }.freeze
  OPTIONAL_RELEASE_FIELDS = %w[controls kickstart disk_count amiga_drive_count shared_disks mame_shortname].freeze
  RELEASE_RULES = { allOf: [ AMIGA_KICKSTART_RULE, AMIGA_DISK_RULE, MAME_SHORTNAME_RULE ] }.freeze
  RELEASE = object(optional: OPTIONAL_RELEASE_FIELDS, system: TEXT, region: NULL_TEXT, revision: NULL_TEXT, label: NULL_TEXT, year: NULL_NUMBER, publisher: NULL_TEXT,
    preferred: { type: "boolean" }, files: array(FILE), verification: object(emulator: VERIFICATION, steam_machine: VERIFICATION, steam_deck: VERIFICATION),
    recorded_video_ids: array(TEXT), recordings: array(RECORDING_REFERENCE), input_overrides: InputOverrides.schema(settings: InputOverrides.settings.merge(ControllerProfile::SETTINGS)),
    kickstart: KICKSTART, mame_shortname: MAME_SHORTNAME,
    disk_count: DISK_COUNT, amiga_drive_count: AMIGA_DRIVE_COUNT, shared_disks: SHARED_DISKS.merge(minItems: 1),
    controls: Release::CONTROLS_SCHEMA.merge(minItems: 1, description: "Guidance for this release. When present, replaces the game's controls for this release."))
    .merge(RELEASE_RULES).freeze
  PREFERRED_SYSTEM = { type: [ "string", "null" ], enum: [ *Release::SYSTEMS.keys, nil ] }.freeze
  GAME = object(id: TEXT, title: TEXT, titles: Game::TITLES_SCHEMA.except(:propertyNames), preferred_system: PREFERRED_SYSTEM, developer: NULL_TEXT, genre: NULL_TEXT, players: NULL_NUMBER, about: NULL_TEXT,
    impact: NULL_TEXT, significance: NULL_TEXT, year: NULL_NUMBER, cover_picture: PICTURE.merge(type: [ "object", "null" ]),
    releases: array(RELEASE), pictures: array(PICTURE), videos: array(VIDEO), controls: ControlGuidance::SCHEMA).freeze
end
