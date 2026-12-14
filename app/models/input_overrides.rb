require "json_schemer"

module InputOverrides
  DEFAULT_LABEL = "Emulator default".freeze
  C64_KEYS = %w[space return f1 f2 f3 f4 f5 f6 f7 f8].index_with do |key|
    { "space" => "Space", "return" => "Return" }.fetch(key) { key.upcase }
  end.freeze

  AMIGA_BUTTONS = %w[a b x y start select up down left right l r l2 r2 l3 r3].freeze
  AMIGA_KEYS = (%w[
    backspace tab return escape space quote comma minus period slash semicolon less equals leftbracket backslash rightbracket backquote
    kp_period kp_divide kp_multiply kp_minus kp_plus kp_enter up down left right delete
    capslock lshift rshift lalt ralt help
    ctrl amiga_left amiga_right kp_leftparen kp_rightparen
  ] + ("a".."z").to_a + ("0".."9").to_a + (0..9).map { |n| "kp#{n}" } + (1..10).map { |n| "f#{n}" }).freeze
  AMIGA_ACTIONS = AMIGA_KEYS.index_with { |key| "Key: #{key.tr('_', ' ').upcase}" }.merge(
    "mouse_left" => "Left mouse click", "mouse_right" => "Right mouse click", "mouse_middle" => "Middle mouse click",
    "joy_up" => "Joystick up", "joy_down" => "Joystick down", "joy_left" => "Joystick left", "joy_right" => "Joystick right",
    "fire" => "Joystick fire", "fire_2" => "Joystick second fire", "keyboard" => "Toggle virtual keyboard"
  ).freeze

  REGISTRY = {
    "nes" => {
      "controller_port_2" => { label: "Controller port 2", values: { "zapper" => "NES Zapper (gamepad aim)" } },
      "expansion_port" => { label: "Expansion port", values: { "none" => "Nothing connected (disable the expansion device)" } },
      "remove_sprite_limit" => { label: "Remove sprite limit", values: { "enabled" => "On (reduce sprite flicker)" } }
    },
    "amiga" => AMIGA_BUTTONS.to_h do |button|
      label = button == "start" ? "Tap Start" : button.upcase
      [ "#{button}_action", { label: label, values: AMIGA_ACTIONS } ]
    end,
    "c64" => {
      "joystick_port" => { label: "Player 1 joystick port", values: { "port_1" => "Port 1", "port_2" => "Port 2" } },
      "start_key" => { label: "Key sent on a tap of Start", values: C64_KEYS },
      "select_key" => { label: "Key sent on a tap of Select", values: C64_KEYS },
      "video_standard" => { label: "Video standard", values: { "pal" => "PAL", "ntsc" => "NTSC" } },
      "true_drive_emulation" => { label: "True drive emulation", values: { "enabled" => "On (disk loaders and copy protection, also in replays)", "disabled" => "Off (disks that only load without it, also in live play)" } }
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
      next [ setting, values ] if values.is_a?(Hash)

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
