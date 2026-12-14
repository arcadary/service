class CatalogFile < ApplicationRecord
  self.table_name = "files"

  class NotFound < StandardError; end
  class InvalidSha1 < StandardError; end
  class HasVideos < StandardError; end
  class HasRecordings < StandardError; end
  class Shared < StandardError; end
  class LastFile < StandardError; end

  SHA1 = /\A[0-9a-f]{40}\z/
  STATUSES = %w[verified unverified].freeze
  SOURCES = %w[dat admin].freeze

  belongs_to :release, touch: true
  has_many :shared_disks, foreign_key: :file_id, dependent: :restrict_with_exception
  has_many :videos, foreign_key: :file_id, inverse_of: :file
  has_many :recordings, foreign_key: :file_id, inverse_of: :file

  validates :sha1, format: { with: SHA1 }, uniqueness: true
  validates :status, inclusion: { in: STATUSES }
  validates :source, inclusion: { in: SOURCES }
  validates :note, presence: true, if: -> { source == "admin" }
  validates :size, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validates :disk_number, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validate :valid_disk_number
  validate :shared_disk_identity, on: :update

  after_commit :purge_lookup

  private
    def valid_disk_number
      if release&.system == "amiga" && release.disk_count
        errors.add(:disk_number, "must be between 1 and #{release.disk_count}") unless disk_number&.between?(1, release.disk_count)
      elsif disk_number
        errors.add(:disk_number, "is only supported on multi-disk Amiga releases")
      end
    end

    def shared_disk_identity
      return unless (will_save_change_to_release_id? || will_save_change_to_disk_number? || will_save_change_to_sha1?) && shared_disks.exists?

      errors.add(:base, "Clear the file's shared disk references before changing its release, disk number or SHA-1.")
    end

    def purge_lookup
      checksums = previous_changes.fetch("sha1", [ sha1 ]).compact
      CdnService.purge_later(files: checksums.map { |checksum| CatalogService.file_url(sha1: checksum) })
    end
end
