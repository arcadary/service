class Video < ApplicationRecord
  class InvalidHls < StandardError; end
  class InvalidInput < StandardError; end
  class TargetMismatch < StandardError; end
  class NotFound < StandardError; end
  class StorageUnavailable < StandardError; end
  class LimitReached < StandardError; end
  class ChapterBudgetExceeded < StandardError; end
  class InvalidConnection < StandardError
    REASONS = %w[other_release other_kind self cycle].freeze
  end

  KINDS = %w[playthrough].freeze
  LIMIT = 8
  TEXT_LENGTH = 100
  CHAPTER_CUES = 256
  CHAPTER_BYTES = Upload::LIMITS.dig("video", :file_bytes, "text/vtt")

  belongs_to :release, touch: true
  has_one :encoding, class_name: "VideoEncoding", dependent: :destroy, inverse_of: :video
  has_many :connections, -> { order(:position) }, class_name: "VideoConnection", foreign_key: :source_video_id,
    dependent: :delete_all, inverse_of: :source_video
  has_many :incoming_connections, class_name: "VideoConnection", foreign_key: :target_video_id, dependent: :delete_all, inverse_of: :target_video
  has_and_belongs_to_many :compatibility_results, join_table: :compatibility_result_videos

  attribute :public_id, :string, default: -> { SecureRandom.uuid }

  validates :public_id, presence: true, uniqueness: true
  validates :kind, inclusion: { in: KINDS }
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, uniqueness: { scope: [ :release_id, :kind ] }
  validates :title, presence: true, length: { maximum: TEXT_LENGTH }, format: { with: CompatibilityService::PRINTABLE }
  attr_readonly :public_id, :release_id, :kind
  after_destroy -> { release.touch_other_releases }, unless: -> { Video.exists?(release_id: release_id) }
end
