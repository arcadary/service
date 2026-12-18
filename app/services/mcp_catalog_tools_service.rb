class McpCatalogToolsService
  SCHEMA = CatalogDocumentSchema
  TEXT = McpToolService::TEXT
  POSITIVE_INTEGER = { type: "integer", minimum: 1 }.freeze
  EDITABLE_GAME = {
    title: TEXT,
    titles: Game::TITLES_SCHEMA.merge(description: "Titles in other languages by ISO 639-1 code, such as ja. Replaces the whole map. An empty object clears it."),
    preferred_system: SCHEMA::PREFERRED_SYSTEM.merge(description: "The system the launcher opens by default when the game has releases on several systems. " \
      "The game needs a release on it. Null clears it."),
    developer: SCHEMA::NULL_TEXT, genre: SCHEMA::NULL_TEXT, players: SCHEMA::NULL_NUMBER,
    about: SCHEMA::NULL_TEXT.merge(maxLength: 300), impact: SCHEMA::NULL_TEXT, significance: SCHEMA::NULL_TEXT
  }.freeze
  EDITABLE_RELEASE = { dat_name: TEXT, region: SCHEMA::NULL_TEXT, revision: SCHEMA::NULL_TEXT,
    label: SCHEMA::NULL_TEXT, year: SCHEMA::NULL_NUMBER, publisher: SCHEMA::NULL_TEXT,
    mame_shortname: SCHEMA::MAME_SHORTNAME,
    preferred: { type: "boolean", description: "True replaces the preferred release for this game and system. False clears this release's preference." },
    kickstart: SCHEMA::KICKSTART.merge(description: "#{SCHEMA::KICKSTART.fetch(:description)} " \
      "Use a500-1.3 for most floppy games, a500plus-2.04 for games that need Kickstart 2 and a1200-3.1 for AGA games. " \
      "Omit to use a500-1.3 on creation or keep the current value on edit."),
    disk_count: SCHEMA::DISK_COUNT.merge(type: [ "integer", "null" ],
      description: "Set the number of disks for a multi-disk Amiga release. Use null for a single-disk release."),
    amiga_drive_count: SCHEMA::AMIGA_DRIVE_COUNT.merge(type: [ "integer", "null" ], description: "#{SCHEMA::AMIGA_DRIVE_COUNT.fetch(:description)} Use null to restore one drive."),
    shared_disks: SCHEMA::SHARED_DISKS.merge(description: "#{SCHEMA::SHARED_DISKS.fetch(:description)} " \
      "Pass the full list, or an empty array to clear the links. Omit to keep existing links."),
    input_overrides: InputOverrides.schema(clearable: true),
    controls: Release::CONTROLS_SCHEMA.merge(description: "Replaces control guidance for this release only. " \
      "Use one line of up to #{ControlGuidance::LABEL_LIMIT} characters for each action and put longer instructions in detail. " \
      "Use c64-keyboard for the on-screen keyboard on a Commodore 64 release. Pass an empty array to fall back to the game's controls.") }.freeze
  SEARCH = { query: TEXT, after_id: POSITIVE_INTEGER, limit: POSITIVE_INTEGER.merge(maximum: 50) }.freeze
  GAME_SUMMARY = SCHEMA.object(id: SCHEMA::TEXT, title: SCHEMA::TEXT)
  ADMIN_FILE = SCHEMA.object(optional: %w[disk_number], **SCHEMA::FILE.fetch(:properties).merge(source: SCHEMA::TEXT, note: SCHEMA::NULL_TEXT, size: SCHEMA::NULL_NUMBER))
  ADMIN_RELEASE = SCHEMA.object(optional: SCHEMA::OPTIONAL_RELEASE_FIELDS, **SCHEMA::RELEASE.fetch(:properties).merge(id: POSITIVE_INTEGER, game_id: SCHEMA::TEXT,
    dat_name: SCHEMA::TEXT, files: SCHEMA.array(ADMIN_FILE))).merge(SCHEMA::RELEASE_RULES)
  PROFILE_BINDINGS = InputOverrides.schema(settings: ControllerProfile::SETTINGS)
  PROFILE_RELEASE_IDS = SCHEMA.array(POSITIVE_INTEGER).merge(uniqueItems: true)
  PROFILE = SCHEMA.object(system: TEXT, name: TEXT, bindings: PROFILE_BINDINGS, release_ids: PROFILE_RELEASE_IDS)
  ADMIN_GAME = SCHEMA.object(**SCHEMA::GAME.fetch(:properties).merge(releases: SCHEMA.array(ADMIN_RELEASE), controller_profiles: SCHEMA.array(PROFILE)))
  SEARCH_GAME = SCHEMA.object(items: SCHEMA.array(GAME_SUMMARY), next_after_id: SCHEMA::NULL_NUMBER)
  SEARCH_RELEASE = SCHEMA.object(items: SCHEMA.array(ADMIN_RELEASE), next_after_id: SCHEMA::NULL_NUMBER)
  READ = { read_only_hint: true, idempotent_hint: true }.freeze
  EDIT = { read_only_hint: false, destructive_hint: true, idempotent_hint: true }.freeze
  NEW = { read_only_hint: false, destructive_hint: false, idempotent_hint: false }.freeze
  REMOVE = EDIT.merge(idempotent_hint: false).freeze

  ERRORS = {
    Game::NotFound => "not_found", Release::NotFound => "not_found", CatalogFile::NotFound => "not_found", Picture::NotFound => "not_found",
    CatalogFile::InvalidSha1 => "invalid_input", CatalogEditService::InvalidInput => "invalid_input",
    ActiveRecord::RecordInvalid => "invalid_input", ActiveRecord::RecordNotUnique => "conflict",
    CatalogFile::Shared => "file_shared", CatalogFile::LastFile => "last_file", CatalogFile::HasVideos => "file_has_videos",
    CatalogFile::HasRecordings => "file_has_recordings",
    Release::InUse => "release_in_use", Release::HasRecordings => "release_has_recordings", Video::TargetMismatch => "target_mismatch", Game::MergeConflict => "merge_conflict"
  }.freeze
  TOOLS = {
    "search_games" => {
      description: "Find games by title, alternative title or public ID. Returns a page of game IDs and titles.",
      input: SEARCH, optional: %w[query after_id limit], output: SEARCH_GAME, annotations: READ
    },
    "search_releases" => {
      description: "Find catalog releases by game title, alternative title, catalog entry name or MAME shortname.",
      input: SEARCH, optional: %w[query after_id limit], output: SEARCH_RELEASE, annotations: READ
    },
    "get_game" => {
      description: "Read the game page and catalog release IDs. Supply exactly one of id or sha1.",
      input: { id: TEXT, sha1: SCHEMA::SHA1 }, optional: %w[id sha1], output: ADMIN_GAME, annotations: READ
    },
    "get_release" => {
      description: "Read a release, including its file notes and current verification. Supply exactly one of id or sha1.",
      input: { id: POSITIVE_INTEGER, sha1: SCHEMA::SHA1 }, optional: %w[id sha1], output: ADMIN_RELEASE, annotations: READ
    },
    "create_game" => {
      description: "Create a game with a stable public ID. Omit public_id to derive it from the title. " \
        "Search first: ports, regional names and versions for other systems of one game belong to that game. " \
        "Create a new game only for a clearly different game or a remake with a much updated experience.",
      input: { public_id: TEXT, **EDITABLE_GAME.except(:preferred_system) },
      optional: %w[public_id titles developer genre players about impact significance], output: ADMIN_GAME, annotations: NEW
    },
    "edit_game" => {
      description: "Update game facts, preferred system, text or native control actions. Use one line of up to #{ControlGuidance::LABEL_LIMIT} characters for each action. " \
        "Put longer instructions in detail. Pass an empty controls array to clear the labels.",
      input: { id: TEXT, **EDITABLE_GAME, controls: ControlGuidance::EDIT_SCHEMA },
      optional: [ *EDITABLE_GAME.keys.map(&:to_s), "controls" ], output: ADMIN_GAME, annotations: EDIT
    },
    "merge_games" => {
      description: "Merge a duplicate game into another and delete the duplicate. Releases, SHA-1s, pictures, videos, recordings and controller profiles move to target_id. " \
        "The target keeps its own facts and takes the source's only where it has none. The source ID stops working. A clash returns merge_conflict with a reason and changes nothing.",
      input: { source_id: TEXT, target_id: TEXT }, output: ADMIN_GAME, annotations: REMOVE
    },
    "create_release" => {
      description: "Create a release with its first SHA-1 and known-copy status. Use the confirmed catalog entry name as dat_name (Redump for PlayStation). " \
        "For Arcade, supply mame_shortname and the SHA-1 of the complete game ZIP. " \
        "For multi-disk Amiga releases, supply disk_count and the first file's disk_number. Register remaining disks with add_file. " \
        "Optional input_overrides set emulated hardware, kickstart selects the Amiga model and Kickstart ROM, controls set release-specific action guidance, " \
        "and shared_disks links compatible secondary disks, as in edit_release.",
      input: { game_id: TEXT, system: { type: "string", enum: Release::SYSTEMS.keys }, sha1: SCHEMA::SHA1, status: SCHEMA::FILE_STATUS,
        disk_number: SCHEMA::DISK_NUMBER, **EDITABLE_RELEASE }, optional: [ *EDITABLE_RELEASE.keys.map(&:to_s), "disk_number" ] - %w[dat_name],
      output: ADMIN_RELEASE, annotations: NEW.merge(destructive_hint: true)
    },
    "set_controller_profile" => {
      description: "Save a named SNES or N64 gamepad profile. Bindings replace the whole map. N64 maps pad_east, pad_north, pad_lt and pad_rt to a, b or z. " \
        "Supply release_ids to replace its membership, moving selected releases from any other profile. Omit release_ids to retain links." \
        " N64 stick rules accept always or a masked RDRAM byte test (000100&01=01). Separate two required tests with a comma. Publish stick action labels with the bindings.",
      input: { game_id: TEXT, system: { type: "string", enum: ControllerProfile::SYSTEM_SETTINGS.keys }, profile_name: TEXT.merge(maxLength: 80),
        bindings: PROFILE_BINDINGS, release_ids: PROFILE_RELEASE_IDS }, optional: %w[release_ids], output: PROFILE, annotations: EDIT
    },
    "edit_release" => {
      description: "Update a release's DAT entry name, region, revision, label, year, publisher, preference, input_overrides, kickstart or control guidance. Null clears optional text and number fields. Use false to clear preferred. " \
        "input_overrides configure emulator settings for the release's system: a setting with a value sets it, null restores the " \
        "emulator default, and settings left out keep their value. On NES, expansion_port none disconnects an expansion device " \
        "the emulator would select. Set controller_port_2 to zapper to aim and shoot with a gamepad. Set remove_sprite_limit to enabled to reduce NES sprite flicker. " \
        "On Arcade, mame_shortname sets the machine shortname. On Amiga, kickstart selects the machine model and Kickstart ROM. " \
        "Setting disk_count on a single-disk Amiga release puts its registered copies in slot 1. Null restores single-disk mode after disks above slot 1 are removed or reassigned. Use shared_disks to link compatible secondary disks by SHA-1 and slot. " \
        "On Commodore 64, joystick_port selects port_1 or port_2, and video_standard selects PAL or NTSC. " \
        "start_key and select_key send a keyboard key on a tap of Start or Select, respectively. Both accept space, return, or f1 through f8. " \
        "On NES, SNES, Nintendo 64, PlayStation, Game Boy, Game Boy Color, Atari 2600, Atari 7800, Amiga, Commodore 64 and Arcade, " \
        "<button>_action maps any gamepad button (a, b, x, y by their face labels, start, select, d-pad up to right, l, r, l2, r2, l3, r3) to any input of that system. " \
        "none switches a button off. Amiga and C64 accept keys, joystick actions and virtual keyboard; Amiga also accepts mouse clicks. C64 keys use their C64 names, such as run_stop, commodore, restore or f2. " \
        "A release sets start_key or start_action, and select_key or select_action, not both. Start applies to taps only. L/R swap Amiga disks when needed. " \
        "On Arcade, set two_player_start to select_start only when the players take turns on the first controller: hold Select and tap Start for two players. " \
        "While an Amiga release has a recording, changing its kickstart, disk_count, amiga_drive_count or a <button>_action returns release_has_recordings. " \
        "Set true_drive_emulation to enabled for disks whose loader or copy protection needs drive emulation, also in replays, or to disabled for disks that only load without it, also in live play. " \
        "SNES and N64 retain set_controller_profile; a button's <button>_action takes precedence over its profile binding.",
      input: { id: POSITIVE_INTEGER, **EDITABLE_RELEASE }, optional: EDITABLE_RELEASE.keys.map(&:to_s),
      output: ADMIN_RELEASE, annotations: EDIT
    },
    "add_file" => {
      description: "Add a SHA-1 for a file of this release. For a multi-disk Amiga release, supply the disk_number, allowing more than one equivalent copy per slot. " \
        "Record why the copy belongs to this release in note.",
      input: { release_id: POSITIVE_INTEGER, sha1: SCHEMA::SHA1, status: SCHEMA::FILE_STATUS, note: TEXT, size: POSITIVE_INTEGER, disk_number: SCHEMA::DISK_NUMBER },
      optional: %w[size disk_number], output: ADMIN_FILE, annotations: NEW
    },
    "set_file_status" => {
      description: "Set the known-copy status of one registered SHA-1 on its current release. Use verified when the checksum matches a known good dump. " \
        "This leaves emulator and device play-test results unchanged.",
      input: { release_id: POSITIVE_INTEGER, sha1: SCHEMA::SHA1, status: SCHEMA::FILE_STATUS },
      output: ADMIN_FILE, annotations: EDIT
    },
    "set_file_disk_number" => {
      description: "Correct the disk number of a registered SHA-1 on its current multi-disk Amiga release. Clear any shared disk links first.",
      input: { release_id: POSITIVE_INTEGER, sha1: SCHEMA::SHA1, disk_number: SCHEMA::DISK_NUMBER },
      output: ADMIN_FILE, annotations: EDIT
    },
    "move_file" => {
      description: "Move a SHA-1 to another release and record why it belongs there. Supply disk_number when the destination is a multi-disk Amiga release. " \
        "A recorded video prevents moving it to another game or system, and a recording checked with it prevents any move. Clear any shared disk links first.",
      input: { sha1: SCHEMA::SHA1, release_id: POSITIVE_INTEGER, note: TEXT, disk_number: SCHEMA::DISK_NUMBER },
      optional: %w[disk_number], output: ADMIN_FILE, annotations: REMOVE
    },
    "remove_file" => {
      description: "Remove a SHA-1 that has no recorded videos or recordings and is not the release's last file. Clear any shared disk links first.",
      input: { sha1: SCHEMA::SHA1 }, output: ADMIN_FILE, annotations: REMOVE
    },
    "remove_release" => {
      description: "Remove a release with no files or pictures and only unknown verification results. " \
        "Removing the game's last release on its preferred system clears the preferred system.",
      input: { release_id: POSITIVE_INTEGER }, output: ADMIN_RELEASE, annotations: REMOVE
    },
    "set_verification" => {
      description: "Replace the current result for one verification layer. Identify the file you played by sha1. Attention requires a public reason. " \
        "A played result requires core_version and tested_at with a time zone and applies to equivalent files on the same release. " \
        "Unknown withdraws the current result.",
      input: { release_id: POSITIVE_INTEGER, sha1: SCHEMA::SHA1, layer: { type: "string", enum: Release::VERIFICATION_LAYERS.keys.map(&:to_s) },
        status: { type: "string", enum: Release::VERIFICATION_STATUSES }, reason: TEXT, core_version: TEXT,
        tested_at: { type: "string", format: "date-time" } },
      optional: %w[reason core_version tested_at], output: ADMIN_RELEASE, annotations: EDIT
    }
  }.freeze

  def self.tools
    McpToolService.tools(definitions: TOOLS, errors: ERRORS) { |name, input| perform(tool: name, input: input) }
  end

  def self.perform(tool:, input:)
    case tool
    when "search_games" then search(scope: Game.all, **input) { |game| { "id" => game.public_id, "title" => game.title } }
    when "search_releases" then search(scope: Release.joins(:game).includes(:game, :controller_profile, files: :videos, recordings: :video, shared_disks: :file), **input) { |release| release_json(release: release) }
    when "get_game" then game_json(game: get_game(**input))
    when "get_release" then release_json(release: get_release(**input))
    when "create_game" then game_json(game: CatalogEditService.create_game(attributes: input))
    when "edit_game" then game_json(game: CatalogEditService.game(id: input.fetch(:id), attributes: input.except(:id)))
    when "merge_games" then game_json(game: GameMergeService.merge(**input))
    when "create_release"
      release_json(release: CatalogEditService.create_release(game_id: input.fetch(:game_id),
        attributes: input.except(:game_id, :sha1, :status, :disk_number), first_file: input.slice(:sha1, :status, :disk_number)))
    when "set_controller_profile"
      profile_json(profile: ControllerProfileService.save(game: CatalogService.game(public_id: input.fetch(:game_id)), name: input.fetch(:profile_name), **input.except(:game_id, :profile_name)))
    when "edit_release" then release_json(release: CatalogEditService.release(id: input.fetch(:id), attributes: input.except(:id)))
    when "add_file" then file_json(file: CatalogEditService.add_file(**input))
    when "set_file_status" then file_json(file: CatalogEditService.set_file_status(**input))
    when "set_file_disk_number" then file_json(file: CatalogEditService.set_file_disk_number(**input))
    when "move_file" then file_json(file: CatalogEditService.move_file(**input))
    when "remove_file" then file_json(file: CatalogEditService.remove_file(**input))
    when "remove_release" then release_json(release: CatalogEditService.remove_release(**input))
    when "set_verification" then release_json(release: CatalogEditService.verify(**input))
    end
  end
  private_class_method :perform

  def self.search(scope:, query: nil, after_id: 0, limit: 20)
    table = scope.klass.arel_table
    if query
      pattern = "%#{scope.klass.sanitize_sql_like(query)}%"
      game = Game.arel_table
      secondary = scope.klass == Game ? game[:public_id] : table[:dat_name]
      alternative = game[:id].in(Game.with_alternative_title(query: query).ids)
      matching = game[:title].matches(pattern, "\\").or(secondary.matches(pattern, "\\")).or(alternative)
      matching = matching.or(table[:mame_shortname].matches(pattern, "\\")) if scope.klass == Release
      scope = scope.where(matching)
    end
    records = scope.where(table[:id].gt(after_id)).order(table[:id].asc).limit(limit + 1).to_a
    has_more = records.size > limit
    records.pop if has_more
    { "items" => records.map { |record| yield(record) }, "next_after_id" => has_more ? records.last.id : nil }
  end
  private_class_method :search

  def self.get_game(id: nil, sha1: nil)
    raise CatalogEditService::InvalidInput unless id.nil? ^ sha1.nil?

    CatalogService.game(public_id: id || CatalogService.file(sha1: sha1).release.game.public_id)
  end
  private_class_method :get_game

  def self.get_release(id: nil, sha1: nil)
    raise CatalogEditService::InvalidInput unless id.nil? ^ sha1.nil?

    id ? CatalogService.release(id: id) : CatalogService.file(sha1: sha1).release
  end
  private_class_method :get_release

  def self.game_json(game:)
    GameDecorator.decorate(game).merge("releases" => game.releases.map { |release| release_json(release: release) },
      "controller_profiles" => game.controller_profiles.order(:system, :name).includes(:releases).map { |profile| profile_json(profile: profile) })
  end
  private_class_method :game_json

  def self.release_json(release:)
    ReleaseDecorator.decorate(release).merge("id" => release.id, "game_id" => release.game.public_id, "dat_name" => release.dat_name,
      "files" => release.files.map { |file| file_json(file: file) })
  end
  private_class_method :release_json

  def self.profile_json(profile:)
    profile.slice(:system, :name, :bindings).merge("release_ids" => profile.releases.map(&:id).sort)
  end
  private_class_method :profile_json

  def self.file_json(file:)
    ReleaseDecorator.decorate_file(file).merge(file.slice(:source, :note, :size))
  end
  private_class_method :file_json
end
