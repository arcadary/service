class McpLightProfileToolsService
  ERRORS = {
    LightProfile::InvalidInput => "invalid_input", ActiveRecord::RecordInvalid => "invalid_input", LightProfile::NotFound => "not_found",
    LightProfile::TargetMismatch => "target_mismatch", LightProfile::RevisionConflict => "revision_conflict",
    LightProfile::LimitReached => "light_profile_limit_reached"
  }.freeze
  PROFILE_ID = LightProfileDocumentService::SCHEMA.dig(:properties, :id)
  REVISION = { type: "integer", minimum: 1 }.freeze
  DOCUMENT = { type: "object", description: "A light profile document exactly as recorded, in record_light_profile's profile schema." }.freeze
  CURRENT = { anyOf: [ { type: "null" }, DOCUMENT ], description: "Exactly what launchers receive in release.lights for this profile, or null when every revision is withdrawn." }.freeze
  RESULT = McpToolService.object_schema(properties: { profile_id: { type: "string" }, revision: { type: "integer" }, current: CURRENT }).freeze
  HISTORY_ITEM = McpToolService.object_schema(properties: {
    revision: { type: "integer" }, observed: { type: "string" }, reviewer: { type: "string" }, created_at: { type: "string", format: "date-time" },
    withdrawal: { anyOf: [ { type: "null" },
      McpToolService.object_schema(properties: { withdrawn_at: { type: "string", format: "date-time" }, reason: { type: "string" } }) ] }
  }).freeze
  TOOLS = {
    "record_light_profile" => {
      description: "Record a revision of a light profile, the declarative document the launcher interprets to drive the light strip while one of " \
        "the exact files it lists runs, after a named reviewer saw it work on those files. profile.revision must be the profile's next number " \
        "(1 for a new one). It is public at once in release.lights. A release shows at most #{LightProfile::RELEASE_LIMIT} current profiles: " \
        "a profile that would be a further one on any release its files belong to is light_profile_limit_reached, while a new revision of a " \
        "profile already shown there is not. Recording the same revision again with equal arguments returns it; anything else " \
        "for an existing revision is revision_conflict. See docs/mcp.md#light-profiles for the rules outside the schema.",
      input: {
        profile: LightProfileDocumentService::SCHEMA,
        observed: McpToolService::TEXT.merge(maxLength: LightProfileRevision::TEXT_LENGTH, description: "What the reviewer saw the lights do, one paragraph without control characters."),
        reviewer: McpToolService::TEXT.merge(maxLength: LightProfileRevision::SHORT_LENGTH, description: "The reviewer's display name. Internal, never public.")
      },
      output: RESULT,
      annotations: { read_only_hint: false, destructive_hint: false, idempotent_hint: true }
    },
    "get_light_profile" => {
      description: "Inspect one light profile: its system, current (the document launchers receive, or null) and every revision newest first " \
        "with observed, reviewer, created_at and withdrawal. Pass revision to also get that revision's document.",
      input: { profile_id: PROFILE_ID, revision: REVISION },
      optional: %w[revision],
      output: McpToolService.object_schema(properties: {
        profile_id: { type: "string" }, system: { type: "string", enum: Release::SYSTEMS }, current: CURRENT,
        history: { type: "array", items: HISTORY_ITEM },
        document: { anyOf: [ { type: "null" }, DOCUMENT ], description: "The asked revision's document, or null when no revision was asked." }
      }),
      annotations: { read_only_hint: true, destructive_hint: false, idempotent_hint: true }
    },
    "withdraw_light_profile" => {
      description: "Withdraw one revision of a light profile with a reason. It stays in the history, and the newest revision not withdrawn becomes current, " \
        "or the profile leaves release.lights. Withdrawing it again with the same reason returns it; with another reason, revision_conflict.",
      input: {
        profile_id: PROFILE_ID, revision: REVISION,
        reason: McpToolService::TEXT.merge(maxLength: LightProfileRevision::TEXT_LENGTH, description: "Why it is withdrawn, one paragraph without control characters. Internal.")
      },
      output: RESULT,
      annotations: { read_only_hint: false, destructive_hint: false, idempotent_hint: true }
    }
  }.freeze

  def self.tools
    McpToolService.tools(definitions: TOOLS, errors: ERRORS) do |name, arguments, _context|
      case name
      when "record_light_profile" then result(revision: LightProfileService.record(**arguments))
      when "withdraw_light_profile" then result(revision: LightProfileService.withdraw(**arguments))
      when "get_light_profile" then profile(light_profile: LightProfileService.find(profile_id: arguments.fetch(:profile_id)), number: arguments[:revision])
      end
    end
  end

  def self.result(revision:)
    { profile_id: revision.light_profile.public_id, revision: revision.number, current: current(light_profile: revision.light_profile) }
  end
  private_class_method :result

  def self.profile(light_profile:, number:)
    asked = number && LightProfileRevisionDecorator.decorate(LightProfileService.revision(light_profile: light_profile, number: number)).as_json
    { profile_id: light_profile.public_id, system: light_profile.system, current: current(light_profile: light_profile),
      history: light_profile.revisions.reverse.map { |revision| LightProfileRevisionDecorator.decorate(revision).history_json }, document: asked }
  end
  private_class_method :profile

  def self.current(light_profile:)
    revision = LightProfileService.current(light_profile: light_profile)
    revision && LightProfileRevisionDecorator.decorate(revision).as_json
  end
  private_class_method :current
end
