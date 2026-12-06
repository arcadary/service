class Picture < ApplicationRecord
  class NotFound < StandardError; end
  class InvalidInput < StandardError; end
  class InvalidImage < StandardError; end
  class TargetMismatch < StandardError; end
  class StorageUnavailable < StandardError; end

  ARTWORK_KINDS = %w[poster landscape].freeze
  KINDS = [ "title", "gameplay", *ARTWORK_KINDS ].freeze
  ARTWORK_LIMITS = { "poster" => [ 1280, 1920 ], "landscape" => [ 1920, 1080 ] }.freeze
  ARTWORK_BYTES = 4.megabytes
  SCREENSHOT_BYTES = 1.megabyte
  REVIEW_STATUSES = %w[pending approved rejected].freeze

  belongs_to :game, touch: true
  belongs_to :release, optional: true
  belongs_to :upload

  validates :kind, inclusion: { in: KINDS }
  validates :review_status, inclusion: { in: REVIEW_STATUSES }, allow_nil: true
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :sha256, format: { with: /\A[0-9a-f]{64}\z/ }, uniqueness: { scope: :game_id }
  validates :width, :height, numericality: { only_integer: true, greater_than: 0 }
  validates :storage_key, :licence, presence: true
  validate :source_matches_game
  validate :artwork_fits, if: :artwork?

  def self.fits_kind?(kind:, width:, height:)
    case kind
    when "poster" then height > width
    when "landscape" then width > height
    else true
    end
  end

  def artwork?
    ARTWORK_KINDS.include?(kind)
  end

  private
    def artwork_fits
      errors.add(:kind, :taken) if position.to_i.positive? || Picture.where(game_id: game_id, kind: kind).where.not(id: id).exists?
      errors.add(:kind, :invalid) unless self.class.fits_kind?(kind: kind, width: width.to_i, height: height.to_i)
    end

    def source_matches_game
      valid = artwork? ? release.nil? && system.nil? : release && release.game_id == game_id && release.system == system
      errors.add(:release, :invalid) unless valid
    end
end
