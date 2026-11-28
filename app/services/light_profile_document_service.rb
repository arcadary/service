require "json_schemer"

class LightProfileDocumentService
  MAX_BYTES = 8 * 1024
  WHOLE_NUMBERS = %w[length bit settle led].freeze
  NAME = { type: "string", pattern: "^[a-z][a-z0-9_]{0,31}$" }.freeze
  COLOUR = { type: "string", pattern: "^#[0-9a-f]{6}$" }.freeze
  SECONDS = { type: "number", exclusiveMinimum: 0, maximum: 10, description: "Seconds." }.freeze
  TESTS = {
    equals: { type: "number" }, in: { type: "array", minItems: 1, maxItems: 32, items: { type: "number" } },
    above: { type: "number" }, below: { type: "number" }, decreased_within: SECONDS, increased_within: SECONDS
  }.freeze
  CONDITION = McpToolService.object_schema(properties: { value: NAME, **TESTS, not: { type: "boolean" } }, required: %w[value],
    oneOf: TESTS.keys.map { |test| { required: [ test.to_s ] } }).freeze
  CONDITIONS = { type: "array", maxItems: 8, items: CONDITION }.freeze
  SETTLE = { type: "integer", minimum: 0, maximum: 600, description: "Frames a new value must stay before it counts." }.freeze
  MASK = { type: "string", pattern: "^0x[0-9a-fA-F]{1,2}$" }.freeze
  READINGS = {
    %w[u8 bitcount] => { mask: MASK },
    %w[u16le u16be] => {},
    %w[bcd digits] => { length: { type: "integer", minimum: 1, maximum: 8 } },
    %w[bit] => { bit: { type: "integer", minimum: 0, maximum: 7 }, mask: MASK }
  }.freeze
  MEMORY = { source: { enum: %w[system_ram save_ram] }, offset: { type: "string", pattern: "^0x[0-9a-fA-F]{1,6}$" }, settle: SETTLE }.freeze
  VALUE = { oneOf: [
    McpToolService.object_schema(properties: { source: { enum: [ "led" ] }, led: { type: "integer", minimum: 0, maximum: 15 }, settle: SETTLE }, required: %w[source led]),
    *READINGS.map do |types, fields|
      McpToolService.object_schema(properties: { **MEMORY, type: { enum: types }, **fields }, required: types.include?("u8") ? %w[source offset] : %w[source offset type])
    end
  ] }.freeze
  LAYER_FIELDS = {
    value: NAME, max: { oneOf: [ { type: "number", exclusiveMinimum: 0 }, NAME ] }, unit: { type: "number", exclusiveMinimum: 0 },
    colour: COLOUR, colours: { type: "array", minItems: 1, maxItems: 8,
      items: McpToolService.object_schema(properties: { upto: { type: "number", minimum: 0, maximum: 1 }, colour: COLOUR }) },
    map: { type: "object", minProperties: 1, maxProperties: 32, propertyNames: { pattern: "^(0|-?[1-9][0-9]{0,9})$" }, additionalProperties: COLOUR },
    warn: { type: "number", minimum: 0, maximum: 1 }, hold: { type: "number", minimum: 0, maximum: 10 }, fill: { enum: %w[edge centre] }
  }.freeze
  EVERY_LAYER = { rate: { type: "number", exclusiveMinimum: 0, maximum: 2, description: "Flashes a second." }, when: CONDITIONS, flash_when: CONDITIONS }.freeze
  SHOWN = LAYER_FIELDS.keys.map(&:to_s).freeze
  SHOWS = {
    "bar" => { required: %w[value max], optional: %w[colour colours fill] },
    "countdown" => { required: %w[value max], optional: %w[colour colours fill warn] },
    "segments" => { required: %w[value max], optional: %w[unit colour colours fill] },
    "colour" => { required: %w[value map], optional: [] },
    "rainbow" => { required: [], optional: [] },
    "flash" => { required: [], optional: %w[colour] },
    "activity" => { required: %w[value], optional: %w[colour hold] }
  }.freeze
  LAYER = McpToolService.object_schema(properties: { show: { enum: SHOWS.keys }, **LAYER_FIELDS, **EVERY_LAYER }, required: %w[show],
    oneOf: SHOWS.map do |show, fields|
      unused = SHOWN - fields.fetch(:required) - fields.fetch(:optional)
      { properties: { show: { enum: [ show ] } }, **(fields.fetch(:required).empty? ? {} : { required: fields.fetch(:required) }),
        not: { anyOf: unused.map { |name| { required: [ name ] } } } }
    end,
    not: { required: %w[colour colours] }).freeze
  SCHEMA = McpToolService.object_schema(properties: {
    schema: { enum: [ 1 ] },
    id: { type: "string", pattern: "^[a-z0-9][a-z0-9-]{0,63}$", description: "The profile's stable id." },
    revision: { type: "integer", minimum: 1, description: "The profile's next revision number: 1 for a new profile." },
    title: McpToolService::TEXT,
    system: { enum: Release::SYSTEMS },
    files: { type: "array", minItems: 1, maxItems: 16, uniqueItems: true, items: McpToolService::SHA1,
      description: "SHA-1s of the exact game files the values were verified with." },
    tested: McpToolService.object_schema(properties: { core: McpToolService::CORE, core_version: McpToolService::TEXT.merge(maxLength: 100) }),
    values: { type: "object", minProperties: 1, maxProperties: 32, propertyNames: NAME, additionalProperties: VALUE },
    active_when: CONDITIONS,
    layers: { type: "array", minItems: 1, maxItems: 8, items: LAYER }
  }, required: %w[schema id revision title system files tested values layers],
    description: "A light profile, schema 1: values read from the running game, the conditions under which it shows, and the layers drawn on the light strip. Data only.").freeze
  VALIDATOR = JSONSchemer.schema(SCHEMA.deep_stringify_keys, regexp_resolver: "ecma")
  RULES = {
    "must be at most #{MAX_BYTES} bytes as JSON" => ->(document) { JSON.generate(document).bytesize <= MAX_BYTES },
    "must use integers for whole numbers" => ->(document) { whole_numbers(document: document).all?(Integer) },
    "must not contain control characters" => lambda do |document|
      [ document.fetch("title"), document.dig("tested", "core_version") ].all? { |text| CompatibilityService::PRINTABLE.match?(text) }
    end,
    "conditions and layers must name defined values" => ->(document) { (references(document: document) - document.fetch("values").keys).empty? },
    "colour stops must ascend" => ->(document) { document.fetch("layers").all? { |layer| ascending?(stops: layer.fetch("colours", [])) } }
  }.freeze

  def self.check!(document:)
    raise LightProfile::InvalidInput, "must follow light profile schema 1" unless VALIDATOR.valid?(document)

    broken = RULES.find { |_, holds| !holds.call(document) }
    raise LightProfile::InvalidInput, broken.first if broken

    document
  end

  def self.whole_numbers(document:)
    [ document.fetch("schema"), document.fetch("revision"), *document.fetch("values").values.flat_map { |reading| reading.values_at(*WHOLE_NUMBERS).compact } ]
  end
  private_class_method :whole_numbers

  def self.ascending?(stops:)
    stops.each_cons(2).all? { |lower, higher| lower.fetch("upto") < higher.fetch("upto") }
  end
  private_class_method :ascending?

  def self.references(document:)
    layers = document.fetch("layers")
    conditions = document.fetch("active_when", []) + layers.flat_map { |layer| layer.fetch("when", []) + layer.fetch("flash_when", []) }
    conditions.map { |condition| condition.fetch("value") } + layers.filter_map { |layer| layer["value"] } + layers.map { |layer| layer["max"] }.grep(String)
  end
  private_class_method :references
end
