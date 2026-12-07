require "json_schemer"

class ControllerProfile < ApplicationRecord
  PAD_INPUTS = {
    "pad_south" => "Bottom face button", "pad_east" => "Right face button",
    "pad_west" => "Left face button", "pad_north" => "Top face button",
    "pad_lb" => "Left bumper", "pad_rb" => "Right bumper",
    "pad_lt" => "Left trigger", "pad_rt" => "Right trigger",
    "pad_sticks_when" => "Apply stick bindings when", "pad_swap_x" => "Swap horizontal axes when",
    "pad_swap_y" => "Swap vertical axes when", "pad_reverse_right_y" => "Reverse right-stick Y when",
    "pad_left_stick_action" => "Left stick action", "pad_right_stick_action" => "Right stick action"
  }.freeze
  # Byte offset in N64 RDRAM, mask and expected result, in guest byte order.
  BYTE_TEST = "[0-7][0-9a-f]{5}&[0-9a-f]{2}=[0-9a-f]{2}".freeze
  CONTROL_CHARACTER = { pattern: "[\\u0000-\\u001f\\u007f-\\u009f\\u2028\\u2029]" }.freeze
  STICK_RULE = { type: "string", maxLength: 25, pattern: "^(always|#{BYTE_TEST}(,#{BYTE_TEST})?)$", not: CONTROL_CHARACTER }.freeze
  ACTION = { type: "string", minLength: 1, maxLength: 24, not: CONTROL_CHARACTER }.freeze
  SYSTEM_SETTINGS = {
    "snes" => %w[pad_south pad_east pad_west pad_north pad_lb pad_rb pad_lt pad_rt].index_with { %w[a b x y l r] },
    "n64" => %w[pad_east pad_north pad_lt pad_rt].index_with { %w[a b z] }
      .merge(%w[pad_sticks_when pad_swap_x pad_swap_y pad_reverse_right_y].index_with { STICK_RULE })
      .merge("pad_left_stick_action" => ACTION, "pad_right_stick_action" => ACTION)
  }.freeze
  SETTINGS = SYSTEM_SETTINGS.values.reduce { |all, settings| all.merge(settings) { |_, old, added| old | added } }.freeze

  belongs_to :game, touch: true
  has_many :releases, dependent: :restrict_with_exception
  validates :name, presence: true, length: { maximum: 80 }, uniqueness: { scope: [ :game_id, :system ] }
  validates :system, inclusion: { in: SYSTEM_SETTINGS.keys }
  validate :valid_bindings

  private
    def valid_bindings
      errors.add(:bindings, :invalid) unless JSONSchemer.schema(InputOverrides.schema(settings: SYSTEM_SETTINGS.fetch(system, {}))).valid?(bindings)
    end
end
