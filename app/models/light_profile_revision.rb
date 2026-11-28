class LightProfileRevision < ApplicationRecord
  TEXT_LENGTH = 500
  SHORT_LENGTH = 100

  belongs_to :light_profile, inverse_of: :revisions
  has_and_belongs_to_many :media_files, join_table: :light_profile_revision_files

  scope :current, -> { where(withdrawn_at: nil).where(<<~SQL.squish) }
    NOT EXISTS (SELECT 1 FROM light_profile_revisions newer WHERE newer.light_profile_id = light_profile_revisions.light_profile_id
    AND newer.withdrawn_at IS NULL AND newer.number > light_profile_revisions.number)
  SQL

  validates :number, numericality: { only_integer: true, greater_than: 0 }, uniqueness: { scope: :light_profile_id }
  validates :document, presence: true
  validates :observed, presence: true, length: { maximum: TEXT_LENGTH }, format: { with: CompatibilityService::PRINTABLE }
  validates :reviewer, presence: true, length: { maximum: SHORT_LENGTH }, format: { with: CompatibilityService::PRINTABLE }
  validates :withdrawal_reason, presence: true, if: :withdrawn_at
  validates :withdrawal_reason, length: { maximum: TEXT_LENGTH }, format: { with: CompatibilityService::PRINTABLE }, allow_nil: true
  validates :withdrawal_reason, absence: true, unless: :withdrawn_at
  validate :withdrawal_is_final, on: :update
  attr_readonly :light_profile_id, :number, :document, :observed, :reviewer

  after_save :touch_releases

  private
    def withdrawal_is_final
      errors.add(:withdrawn_at, "cannot change once withdrawn") if withdrawn_at_was && (withdrawn_at_changed? || withdrawal_reason_changed?)
    end

    def touch_releases
      files = MediaFile.joins(:light_profile_revisions).where(light_profile_revisions: { light_profile_id: light_profile_id }).select(:id)
      Release.where(id: ReleaseMedium.where(media_file_id: files).select(:release_id)).touch_all
    end
end
