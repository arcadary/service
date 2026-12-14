class SharedDisk < ApplicationRecord
  belongs_to :release, touch: true
  belongs_to :file, class_name: "CatalogFile"

  delegate :sha1, :disk_number, to: :file

  validates :file_id, uniqueness: { scope: :release_id }
  validate :compatible_release

  private
    def compatible_release
      return unless release && file

      owner = file.release
      unless release.system == "amiga" && owner.system == "amiga" && release.game_id == owner.game_id &&
          release.id != owner.id && file.disk_number&.between?(2, release.disk_count || 1)
        errors.add(:file, "must own a secondary disk of another Amiga release of this game, within this release's disk count")
      end
    end
end
