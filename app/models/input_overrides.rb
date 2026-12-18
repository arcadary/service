require "json_schemer"

module InputOverrides
  DEFAULT_LABEL = "Emulator default".freeze
  C64_KEYS = %w[space return f1 f2 f3 f4 f5 f6 f7 f8].index_with do |key|
    { "space" => "Space", "return" => "Return" }.fetch(key) { key.upcase }
  end.freeze

  NO_INPUT = "none".freeze
  GAMEPAD_BUTTONS = %w[a b x y start select up down left right l r l2 r2 l3 r3].freeze
  AMIGA_KEYS = (%w[
    backspace tab return escape space quote comma minus period slash semicolon less equals leftbracket backslash rightbracket backquote
    kp_period kp_divide kp_multiply kp_minus kp_plus kp_enter up down left right delete
    capslock lshift rshift lalt ralt help
    ctrl amiga_left amiga_right kp_leftparen kp_rightparen
  ] + ("a".."z").to_a + ("0".."9").to_a + (0..9).map { |n| "kp#{n}" } + (1..10).map { |n| "f#{n}" }).freeze
  AMIGA_ACTIONS = AMIGA_KEYS.index_with { |key| "Key: #{key.tr('_', ' ').upcase}" }.merge(
    "mouse_left" => "Left mouse click", "mouse_right" => "Right mouse click", "mouse_middle" => "Middle mouse click",
    "joy_up" => "Joystick up", "joy_down" => "Joystick down", "joy_left" => "Joystick left", "joy_right" => "Joystick right",
    "fire" => "Joystick fire", "fire_2" => "Joystick second fire", "keyboard" => "Toggle virtual keyboard", NO_INPUT => "Nothing"
  ).freeze

  C64_ACTIONS = {
    "run_stop" => "RUN/STOP", "restore" => "RESTORE", "commodore" => "Commodore (C=)", "ctrl" => "CTRL",
    "clr_home" => "CLR/HOME", "inst_del" => "INST/DEL", "return" => "RETURN", "space" => "Space",
    "left_shift" => "Left SHIFT", "right_shift" => "Right SHIFT", "shift_lock" => "SHIFT LOCK",
    "cursor_up" => "CRSR up", "cursor_down" => "CRSR down", "cursor_left" => "CRSR left", "cursor_right" => "CRSR right",
    "pound" => "£ (pound)", "up_arrow" => "↑ (up arrow)", "left_arrow" => "← (left arrow)", "at" => "@", "asterisk" => "*", "plus" => "+", "minus" => "-",
    "colon" => ":", "semicolon" => ";", "equals" => "=", "comma" => ",", "period" => ".", "slash" => "/"
  }.merge((1..8).to_h { |n| [ "f#{n}", "F#{n}" ] }, (("a".."z").to_a + ("0".."9").to_a).index_with(&:upcase))
    .transform_values { |key| "Key: #{key}" }.merge(
      "joy_up" => "Joystick up", "joy_down" => "Joystick down", "joy_left" => "Joystick left", "joy_right" => "Joystick right",
      "fire" => "Joystick fire", "swap_joystick_port" => "Swap joystick port", "keyboard" => "Toggle virtual keyboard", NO_INPUT => "Nothing"
    ).freeze
  DIRECTIONS = { "up" => "Up", "down" => "Down", "left" => "Left", "right" => "Right" }.freeze
  NINTENDO_PAD = { "a" => "A", "b" => "B", "select" => "Select", "start" => "Start" }.merge(DIRECTIONS).freeze
  SNES_PAD = NINTENDO_PAD.merge("x" => "X", "y" => "Y", "l" => "L", "r" => "R").freeze
  CONSOLE_INPUTS = {
    "nes" => NINTENDO_PAD,
    "gb" => NINTENDO_PAD,
    "gbc" => NINTENDO_PAD,
    "snes" => SNES_PAD,
    "arcade" => SNES_PAD.merge("l2" => "L2", "r2" => "R2", "l3" => "L3", "r3" => "R3", "select" => "Insert coin"),
    "n64" => { "a" => "A", "b" => "B", "z" => "Z", "l" => "L", "r" => "R", "start" => "Start",
      "c_up" => "C up", "c_down" => "C down", "c_left" => "C left", "c_right" => "C right" }.merge(DIRECTIONS),
    "ps1" => { "cross" => "Cross", "circle" => "Circle", "square" => "Square", "triangle" => "Triangle", "l1" => "L1", "r1" => "R1",
      "l2" => "L2", "r2" => "R2", "l3" => "L3", "r3" => "R3", "select" => "Select", "start" => "Start" }.merge(DIRECTIONS),
    "atari2600" => { "fire" => "Fire", "select" => "Game Select", "reset" => "Game Reset" }.merge(DIRECTIONS),
    "atari7800" => { "fire_1" => "Left fire button", "fire_2" => "Right fire button", "select" => "Select", "pause" => "Pause",
      "reset" => "Reset" }.merge(DIRECTIONS)
  }.transform_values { |inputs| inputs.merge(NO_INPUT => "Nothing").freeze }.freeze
  EXCLUSIVE_SETTINGS = [ %w[start_key start_action], %w[select_key select_action] ].freeze

  def self.button_actions(values:)
    GAMEPAD_BUTTONS.to_h do |button|
      label = button == "start" ? "Tap Start" : button.upcase
      [ "#{button}_action", { label: label, values: values } ]
    end
  end
  private_class_method :button_actions

  HARDWARE = {
    "nes" => {
      "controller_port_2" => { label: "Controller port 2", values: { "zapper" => "NES Zapper (gamepad aim)" } },
      "expansion_port" => { label: "Expansion port", values: { "none" => "Nothing connected (disable the expansion device)" } },
      "remove_sprite_limit" => { label: "Remove sprite limit", values: { "enabled" => "On (reduce sprite flicker)" } }
    },
    "amiga" => button_actions(values: AMIGA_ACTIONS),
    "c64" => {
      "joystick_port" => { label: "Player 1 joystick port", values: { "port_1" => "Port 1", "port_2" => "Port 2" } },
      "start_key" => { label: "Key sent on a tap of Start", values: C64_KEYS },
      "select_key" => { label: "Key sent on a tap of Select", values: C64_KEYS },
      "video_standard" => { label: "Video standard", values: { "pal" => "PAL", "ntsc" => "NTSC" } },
      "true_drive_emulation" => { label: "True drive emulation", values: { "enabled" => "On (disk loaders and copy protection, also in replays)", "disabled" => "Off (disks that only load without it, also in live play)" } },
      **button_actions(values: C64_ACTIONS)
    },
    "arcade" => {
      "two_player_start" => { label: "2P start on the first controller", values: { "select_start" => "Hold Select and tap Start (the players take turns)" } }
    }
  }.freeze
  REGISTRY = HARDWARE.merge(CONSOLE_INPUTS.transform_values { |inputs| button_actions(values: inputs) }) do |_, hardware, buttons|
    hardware.merge(buttons)
  end.freeze

  def self.settings(system: nil)
    systems = system ? REGISTRY.slice(*system) : REGISTRY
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
    JSONSchemer.schema(schema(settings: settings(system: system))).valid?(overrides.as_json) && !conflicting?(overrides: overrides)
  end

  def self.conflicting?(overrides:)
    keys = overrides.as_json.keys
    EXCLUSIVE_SETTINGS.any? { |pair| (pair - keys).empty? }
  end

  def self.setting_label(system:, setting:)
    REGISTRY.fetch(system).fetch(setting).fetch(:label)
  end

  def self.value_label(system:, setting:, value:)
    value.nil? ? DEFAULT_LABEL : REGISTRY.fetch(system).fetch(setting).fetch(:values).fetch(value)
  end
end
