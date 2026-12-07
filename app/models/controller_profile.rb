class ControllerProfile < ApplicationRecord
  PAD_INPUTS = {
    "pad_south" => "Bottom face button", "pad_east" => "Right face button",
    "pad_west" => "Left face button", "pad_north" => "Top face button",
    "pad_lb" => "Left bumper", "pad_rb" => "Right bumper",
    "pad_lt" => "Left trigger", "pad_rt" => "Right trigger"
  }.freeze
  SYSTEM_SETTINGS = {
    "snes" => PAD_INPUTS.keys.index_with { %w[a b x y l r] },
    "n64" => %w[pad_east pad_north pad_lt pad_rt].index_with { %w[a b z] }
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
