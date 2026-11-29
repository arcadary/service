class McpReleaseToolsService
  ERRORS = {
    CatalogAuthoringService::InvalidInput => "invalid_input", CatalogAuthoringService::Conflict => "conflict", ActiveRecord::RecordNotFound => "not_found",
    CatalogAuthoringService::MissingAdminName => "admin_unavailable", ActiveRecord::RecordInvalid => "invalid_input"
  }.freeze
  REASON = McpToolService::TEXT.merge(maxLength: 2000, description: "Why, for the audit history.").freeze
  MEDIUM = {
    type: "object", additionalProperties: false, required: %w[sha1],
    properties: {
      sha1: McpToolService::SHA1, size: { type: "integer", minimum: 0 },
      crc32: { type: "string", pattern: "^[0-9a-f]{8}$" }, md5: { type: "string", pattern: "^[0-9a-f]{32}$" },
      format: { type: "string", pattern: "^[a-z0-9]+$" }, label: McpToolService::TEXT.merge(maxLength: 80),
      key: { type: "string", pattern: "^[a-z0-9-]{1,32}$", description: "Defaults to medium-1, medium-2 and so on." },
      role: { type: "string", enum: %w[game save], description: "Defaults to game." }
    }
  }.freeze
  TOOLS = {
    "register_release" => {
      description: "Add a release to the catalog by its checksum metadata alone; no game file is ever sent. Name an existing " \
        "game_id, or new_game {id, title} to create the game too. Each medium's SHA-1 must be new to the catalog. " \
        "Returns the release as get_release does. Retrying with the same idempotency_key and arguments returns it again.",
      input: {
        reason: REASON, idempotency_key: McpToolService::TEXT, game_id: McpToolService::TEXT,
        new_game: { type: "object", additionalProperties: false, required: %w[id title], properties: {
          id: { type: "string", pattern: "^[a-z0-9-]{1,100}$", description: "Stable public game id, e.g. tobu-tobu-girl." }, title: McpToolService::TEXT } },
        system: { type: "string", enum: Release::SYSTEMS }, region: McpToolService::TEXT, revision: McpToolService::TEXT,
        media: { type: "array", minItems: 1, maxItems: 32, items: MEDIUM }
      },
      optional: %w[game_id new_game region revision],
      output: McpCatalogToolsService.result_schema(name: "get_release"),
      annotations: { read_only_hint: false, destructive_hint: false, idempotent_hint: true }
    },
    "add_alternate_sha1" => {
      description: "Register another SHA-1 for one medium of a release: a copy known to be equivalent, such as the same program in a dump " \
        "with another header or a tape with an extra picture entry. A lookup by it then finds the release exactly as the medium's own SHA-1 does, " \
        "and the release JSON lists it under that medium's alternate_sha1s. The SHA-1 must be new to the catalog (conflict otherwise), and " \
        "reason must say why the copies are equivalent, for the audit history. A medium shared by several releases gives the SHA-1 to all of them. " \
        "Returns the release as get_release does. Retrying with the same idempotency_key and arguments returns it again.",
      input: {
        reason: REASON, idempotency_key: McpToolService::TEXT, release_id: McpToolService::RELEASE_ID,
        medium: { type: "string", pattern: "^[a-z0-9-]{1,32}$", description: "The medium's key in the release, as get_release shows it." },
        sha1: McpToolService::SHA1, size: { type: "integer", minimum: 0 }, format: { type: "string", pattern: "^[a-z0-9]+$" }
      },
      optional: %w[size format],
      output: McpCatalogToolsService.result_schema(name: "get_release"),
      annotations: { read_only_hint: false, destructive_hint: false, idempotent_hint: true }
    },
    "remove_alternate_sha1" => {
      description: "Remove an alternate SHA-1 from one release's medium; a lookup by it is unknown again. The audit history keeps it. " \
        "Returns the release as get_release does. Retrying with the same idempotency_key and arguments returns it again.",
      input: { reason: REASON, idempotency_key: McpToolService::TEXT, release_id: McpToolService::RELEASE_ID, sha1: McpToolService::SHA1 },
      output: McpCatalogToolsService.result_schema(name: "get_release"),
      annotations: { read_only_hint: false, destructive_hint: true, idempotent_hint: true }
    }
  }.freeze

  def self.tools
    McpToolService.tools(definitions: TOOLS, errors: ERRORS) do |name, arguments, _context|
      id = case name
      when "register_release" then ReleaseRegistrationService.register(**arguments)
      when "add_alternate_sha1" then ReleaseAlternateService.add(**arguments)
      when "remove_alternate_sha1" then ReleaseAlternateService.remove(**arguments)
      end
      McpCatalogReadService.call(tool: "get_release", id: id)
    end
  end
end
