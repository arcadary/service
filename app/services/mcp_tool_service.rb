class McpToolService
  MAX_RESULT_BYTES = 1024 * 1024
  TEXT = { type: "string", minLength: 1, maxLength: 200, pattern: "\\S" }.freeze
  SHA1 = { type: "string", pattern: "^[0-9a-f]{40}$" }.freeze

  def self.tools(definitions:, errors:, &perform)
    reasons = errors.keys.select { |error| reasoned?(error) }.flat_map { |error| error::REASONS }
    definitions.map do |name, tool|
      MCP::Tool.define(name: name, description: tool.fetch(:description), input_schema: input_schema(tool: tool),
        output_schema: output_schema(data: tool.fetch(:output), codes: [ "invalid_input", *errors.values ].uniq, reasons: reasons),
        annotations: tool.fetch(:annotations).merge(open_world_hint: false)) do |server_context: nil, **arguments|
        McpToolService.respond(tool: tool, arguments: arguments, errors: errors) { |input| perform.call(name, input, server_context) }
      end
    end
  end

  def self.respond(tool:, arguments:, errors:)
    return failure(code: "invalid_input") unless JSONSchemer.schema(input_schema(tool: tool)).valid?(arguments.deep_stringify_keys)

    response(result: { "data" => yield(arguments.deep_symbolize_keys) })
  rescue *errors.keys => error
    failure(code: errors.fetch(error.class), **(reasoned?(error.class) ? { reason: error.message } : {}))
  end

  def self.response(result:, error: false)
    serialized = JSON.generate(result)
    return failure(code: "invalid_input") if serialized.bytesize > MAX_RESULT_BYTES

    MCP::Tool::Response.new([ { type: "text", text: serialized } ], error: error, structured_content: result)
  end

  def self.failure(code:, **details)
    response(result: { "error" => { "code" => code }.merge(details.stringify_keys) }, error: true)
  end

  def self.object_schema(properties:, required: properties.keys.map(&:to_s), **constraints)
    { type: "object", additionalProperties: false, required: required, properties: properties, **constraints }
  end

  def self.input_schema(tool:)
    input = tool.fetch(:input)
    { type: "object", additionalProperties: false, required: input.keys.map(&:to_s) - tool.fetch(:optional, []), properties: input }
  end
  private_class_method :input_schema

  def self.reasoned?(error)
    error.const_defined?(:REASONS, false)
  end
  private_class_method :reasoned?

  def self.output_schema(data:, codes:, reasons:)
    error = { code: { type: "string", enum: codes } }
    error[:reason] = { type: "string", enum: reasons, description: "Which rule refused the call, for codes that name one." } if reasons.any?
    {
      type: "object", additionalProperties: false, oneOf: [ { required: [ "data" ] }, { required: [ "error" ] } ],
      properties: { data: open_objects(data), error: { type: "object", additionalProperties: false, required: [ "code" ], properties: error } }
    }
  end
  private_class_method :output_schema

  def self.open_objects(schema)
    case schema
    when Hash then schema.reject { |key, value| key.to_s == "additionalProperties" && value == false }.transform_values { |value| open_objects(value) }
    when Array then schema.map { |value| open_objects(value) }
    else schema
    end
  end
  private_class_method :open_objects
end
