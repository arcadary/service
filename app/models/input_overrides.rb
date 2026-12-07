require "json_schemer"

module InputOverrides
  DEFAULT_LABEL = "Emulator default".freeze
  REGISTRY = {
    "n64" => {
      "stick_layouts" => { label: "Gamepad stick layouts", values: { "1.1_walk_turn_1.2_look_turn" => "Offer modern sticks for Control Styles 1.1 and 1.2" } }
    },
    "nes" => {
      "controller_port_2" => { label: "Controller port 2", values: { "zapper" => "NES Zapper (gamepad aim)" } },
      "expansion_port" => { label: "Expansion port", values: { "none" => "Nothing connected (disable the expansion device)" } }
    }
  }.freeze

  def self.settings(system: nil)
    systems = system ? REGISTRY.slice(system) : REGISTRY
    systems.values.each_with_object({}) do |settings, all|
      settings.each { |setting, details| all[setting] = (all.fetch(setting, []) + details.fetch(:values).keys).uniq }
    end
  end

  def self.schema(settings: self.settings, clearable: false)
    properties = settings.to_h do |setting, values|
      [ setting, clearable ? { type: [ "string", "null" ], enum: [ *values, nil ] } : { type: "string", enum: values } ]
    end
    { type: "object", additionalProperties: false, properties: properties }
  end

  def self.valid?(system:, overrides:)
    JSONSchemer.schema(schema(settings: settings(system: system))).valid?(overrides.as_json)
  end

  def self.setting_label(system:, setting:)
    REGISTRY.fetch(system).fetch(setting).fetch(:label)
  end

  def self.value_label(system:, setting:, value:)
    value.nil? ? DEFAULT_LABEL : REGISTRY.fetch(system).fetch(setting).fetch(:values).fetch(value)
  end
end
