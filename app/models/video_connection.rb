class VideoConnection < ApplicationRecord
  belongs_to :source_video, class_name: "Video", touch: true, inverse_of: :connections
  belongs_to :target_video, class_name: "Video", inverse_of: :incoming_connections

  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, uniqueness: { scope: :source_video_id }
  validates :target_video_id, uniqueness: { scope: :source_video_id }
  validates :label, presence: true, length: { maximum: Video::TEXT_LENGTH }, format: { with: CompatibilityService::PRINTABLE }, allow_nil: true
  validate :target_is_a_sibling
  attr_readonly :source_video_id, :target_video_id

  private
    def target_is_a_sibling
      return unless source_video && target_video
      return if source_video != target_video && source_video.release_id == target_video.release_id && source_video.kind == target_video.kind

      errors.add(:target_video, "must be another video of the same release and kind")
    end
end
