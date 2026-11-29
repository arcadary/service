class McpCatalogToolsService
  SCHEMA = CatalogDocumentSchema
  TEXT = McpToolService::TEXT
  EDITOR = TEXT.merge(description: "Name of the person making this change.").freeze
  POSITIVE_INTEGER = { type: "integer", minimum: 1 }.freeze
  EDITABLE_GAME = {
    title: TEXT, developer: SCHEMA::NULL_TEXT, genre: SCHEMA::NULL_TEXT, players: SCHEMA::NULL_NUMBER,
    about: SCHEMA::NULL_TEXT.merge(maxLength: 300), impact: SCHEMA::NULL_TEXT, significance: SCHEMA::NULL_TEXT,
    cover_picture_id: SCHEMA::NULL_NUMBER
  }.freeze
  EDITABLE_RELEASE = { label: SCHEMA::NULL_TEXT, year: SCHEMA::NULL_NUMBER, publisher: SCHEMA::NULL_TEXT }.freeze
  SEARCH = { query: TEXT, after_id: POSITIVE_INTEGER, limit: POSITIVE_INTEGER.merge(maximum: 50) }.freeze
  GAME_SUMMARY = SCHEMA.object(id: SCHEMA::TEXT, title: SCHEMA::TEXT)
  ADMIN_FILE = SCHEMA.object(sha1: SCHEMA::SHA1, status: SCHEMA::FILE_STATUS, source: SCHEMA::TEXT, note: SCHEMA::NULL_TEXT, size: SCHEMA::NULL_NUMBER)
  ADMIN_RELEASE = SCHEMA.object(**SCHEMA::RELEASE.fetch(:properties).merge(id: POSITIVE_INTEGER, game_id: SCHEMA::TEXT,
    dat_name: SCHEMA::TEXT, files: SCHEMA.array(ADMIN_FILE)))
  ADMIN_GAME = SCHEMA.object(**SCHEMA::GAME.fetch(:properties).merge(releases: SCHEMA.array(ADMIN_RELEASE)))
  SEARCH_GAME = SCHEMA.object(items: SCHEMA.array(GAME_SUMMARY), next_after_id: SCHEMA::NULL_NUMBER)
  SEARCH_RELEASE = SCHEMA.object(items: SCHEMA.array(ADMIN_RELEASE), next_after_id: SCHEMA::NULL_NUMBER)
  READ = { read_only_hint: true, idempotent_hint: true }.freeze
  EDIT = { read_only_hint: false, destructive_hint: true, idempotent_hint: true }.freeze

  ERRORS = {
    Game::NotFound => "not_found", Release::NotFound => "not_found", CatalogFile::NotFound => "not_found", Picture::NotFound => "not_found",
    CatalogFile::InvalidSha1 => "invalid_input", CatalogEditService::InvalidInput => "invalid_input",
    ActiveRecord::RecordInvalid => "invalid_input", ActiveRecord::RecordNotUnique => "conflict"
  }.freeze
  TOOLS = {
    "search_games" => {
      description: "Find games by title or public ID. Returns a page of game IDs and titles.",
      input: SEARCH, optional: %w[query after_id limit], output: SEARCH_GAME, annotations: READ
    },
    "search_releases" => {
      description: "Find catalog releases by game title or DAT entry name.",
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
    "edit_game" => {
      description: "Update game facts and text. Set cover_picture_id to a picture of this game, or null to restore the title screenshot fallback.",
      input: { id: TEXT, editor: EDITOR, **EDITABLE_GAME }, optional: EDITABLE_GAME.keys.map(&:to_s), output: ADMIN_GAME, annotations: EDIT
    },
    "edit_release" => {
      description: "Update a release label, year or publisher. Null clears a field.",
      input: { id: POSITIVE_INTEGER, editor: EDITOR, **EDITABLE_RELEASE }, optional: EDITABLE_RELEASE.keys.map(&:to_s),
      output: ADMIN_RELEASE, annotations: EDIT
    },
    "add_file" => {
      description: "Add a SHA-1 for an equivalent copy of a release. Record why the copy belongs to this release in note.",
      input: { release_id: POSITIVE_INTEGER, sha1: SCHEMA::SHA1, status: SCHEMA::FILE_STATUS, note: TEXT, editor: EDITOR, size: POSITIVE_INTEGER },
      optional: %w[size], output: ADMIN_FILE, annotations: { read_only_hint: false, destructive_hint: false, idempotent_hint: false }
    },
    "set_verification" => {
      description: "Replace the current result for one verification layer. Identify the file you played by sha1. Attention requires a public reason. " \
        "A played result requires core_version and tested_at with a time zone and applies to equivalent files on the same release. " \
        "Unknown withdraws the current result.",
      input: { release_id: POSITIVE_INTEGER, sha1: SCHEMA::SHA1, layer: { type: "string", enum: Release::VERIFICATION_LAYERS.keys.map(&:to_s) },
        status: { type: "string", enum: Release::VERIFICATION_STATUSES }, reason: TEXT, core_version: TEXT,
        tested_at: { type: "string", format: "date-time" }, editor: EDITOR },
      optional: %w[reason core_version tested_at], output: ADMIN_RELEASE, annotations: EDIT
    }
  }.freeze

  def self.tools
    McpToolService.tools(definitions: TOOLS, errors: ERRORS) { |name, arguments| perform(tool: name, arguments: arguments) }
  end

  def self.perform(tool:, arguments:)
    input = arguments.except(:editor)
    case tool
    when "search_games" then search(scope: Game.all, **input) { |game| { "id" => game.public_id, "title" => game.title } }
    when "search_releases" then search(scope: Release.joins(:game).includes(:game, :files), **input) { |release| release_json(release: release) }
    when "get_game" then game_json(game: get_game(**input))
    when "get_release" then release_json(release: get_release(**input))
    when "edit_game" then game_json(game: CatalogEditService.game(id: input.fetch(:id), attributes: input.except(:id)))
    when "edit_release" then release_json(release: CatalogEditService.release(id: input.fetch(:id), attributes: input.except(:id)))
    when "add_file" then file_json(file: CatalogEditService.add_file(**input))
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
      scope = scope.where(game[:title].matches(pattern, "\\").or(secondary.matches(pattern, "\\")))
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
    GameDecorator.decorate(game).merge("releases" => game.releases.map { |release| release_json(release: release) })
  end
  private_class_method :game_json

  def self.release_json(release:)
    ReleaseDecorator.decorate(release).merge("id" => release.id, "game_id" => release.game.public_id, "dat_name" => release.dat_name,
      "files" => release.files.map { |file| file_json(file: file) })
  end
  private_class_method :release_json

  def self.file_json(file:)
    file.slice(:sha1, :status, :source, :note, :size)
  end
  private_class_method :file_json
end
