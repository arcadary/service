class Picture < ApplicationRecord
  class NotFound < StandardError; end
  class InvalidInput < StandardError; end
  class InvalidImage < StandardError; end
  class TargetMismatch < StandardError; end
  class StorageUnavailable < StandardError; end

  KINDS = %w[title gameplay].freeze
  REVIEW_STATUSES = %w[pending approved rejected].freeze

  belongs_to :game, touch: true
  belongs_to :release
  belongs_to :upload

  validates :kind, inclusion: { in: KINDS }
  validates :review_status, inclusion: { in: REVIEW_STATUSES }, allow_nil: true
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :sha256, format: { with: /\A[0-9a-f]{64}\z/ }, uniqueness: { scope: :game_id }
  validates :width, :height, numericality: { only_integer: true, greater_than: 0 }
  validates :storage_key, :licence, presence: true
  validate :source_matches_game

  private
    def source_matches_game
      errors.add(:release, :invalid) unless release && release.game_id == game_id && release.system == system
    end
end
