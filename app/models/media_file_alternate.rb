# A SHA-1 of a copy known to be equivalent to a media file: the same program
# in another dump, with a different header or an extra picture entry. A lookup
# by it finds the releases of the media file; it is never a media file itself.
class MediaFileAlternate < ApplicationRecord
  belongs_to :media_file, inverse_of: :alternates

  validates :sha1, presence: true, uniqueness: true, format: { with: /\A[0-9a-f]{40}\z/ }
  validates :size, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validates :format, format: { with: /\A[a-z0-9]+\z/ }, allow_nil: true
  validates :reason, presence: true, length: { maximum: 2000 }
  validates :added_by, presence: true
  validate :sha1_is_not_a_media_file
  validate :sha1_is_stable, on: :update

  after_create :touch_releases
  after_destroy :touch_releases

  private
    def touch_releases
      media_file.releases.touch_all
    end

    def sha1_is_not_a_media_file
      errors.add(:sha1, :taken) if sha1 && MediaFile.exists?(sha1: sha1)
    end

    def sha1_is_stable
      errors.add(:sha1, "cannot change") if sha1_changed?
    end
end
