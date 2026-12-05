class ControllerProfile < ApplicationRecord
  PAD_INPUTS = {
    "pad_south" => "Bottom face button", "pad_east" => "Right face button",
    "pad_west" => "Left face button", "pad_north" => "Top face button",
    "pad_lb" => "Left bumper", "pad_rb" => "Right bumper",
    "pad_lt" => "Left trigger", "pad_rt" => "Right trigger"
  }.freeze
  BUTTONS = %w[a b x y l r].freeze
  SETTINGS = PAD_INPUTS.keys.index_with { BUTTONS }.freeze

  belongs_to :game, touch: true
  has_many :releases, dependent: :restrict_with_exception
  validates :name, presence: true, length: { maximum: 80 }, uniqueness: { scope: [ :game_id, :system ] }
  validates :system, inclusion: { in: %w[snes] }
  validate :valid_bindings

  private
    def valid_bindings
      errors.add(:bindings, :invalid) unless JSONSchemer.schema(InputOverrides.schema(settings: SETTINGS)).valid?(bindings)
    end
end
