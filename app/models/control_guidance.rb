require "json_schemer"

module ControlGuidance
  BUTTONS = %w[a b select start dpad x y l r l2 r2 l3 r3 z stick c-buttons].freeze
  SCHEMA = {
    type: "array", maxItems: BUTTONS.size,
    items: {
      type: "object", additionalProperties: false, required: %w[button action],
      properties: {
        button: { type: "string", enum: BUTTONS },
        action: { type: "string", pattern: "\\S", maxLength: 24 },
        detail: { type: "string", pattern: "\\S" }
      }
    }
  }.freeze

  LABEL_LIMIT = 12
  EDIT_SCHEMA = SCHEMA.deep_merge(items: { properties: {
    action: { maxLength: LABEL_LIMIT, not: { pattern: "[\\u0000-\\u001f\\u007f-\\u009f\\u2028\\u2029]" } }
  } }).freeze

  def self.valid?(entries:, schema:)
    rows = entries.as_json
    JSONSchemer.schema(schema).valid?(rows) && rows.pluck("button").uniq.size == rows.size
  end
end
