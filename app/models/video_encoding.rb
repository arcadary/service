class VideoEncoding < ApplicationRecord
  belongs_to :video, touch: true, inverse_of: :encoding

  validates :public_id, presence: true, uniqueness: true
  validates :video_id, uniqueness: true
  validates :source_sha1, format: { with: /\A[0-9a-f]{40}\z/ }
  attr_readonly :public_id, :video_id, :source_sha1, :capture, :verification, :files, :media
end
