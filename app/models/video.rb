class Video < ApplicationRecord
  class NotFound < StandardError; end
  class AlreadyExists < StandardError; end
  class InvalidInput < StandardError; end
  class InvalidChapters < StandardError; end
  class StorageUnavailable < StandardError; end
  class TargetMismatch < StandardError; end

  CHAPTER_CUES = 256
  KINDS = %w[playthrough].freeze

  belongs_to :game, touch: true
  belongs_to :file, class_name: "CatalogFile", inverse_of: :videos
  belongs_to :upload
  has_many :recordings, -> { order(:id) }, dependent: :destroy, inverse_of: :video

  attribute :public_id, :string, default: -> { SecureRandom.uuid }
  attr_readonly :public_id

  validates :is_sample, inclusion: { in: [ true, false ] }
  validates :kind, inclusion: { in: KINDS }
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :duration, numericality: { only_integer: true, greater_than: 0 }
  validates :title, :storage_key, presence: true
  validate :source_matches_game

  private
    def source_matches_game
      release = file&.release
      errors.add(:file, :invalid) unless release && release.game_id == game_id && release.system == system
    end
end
