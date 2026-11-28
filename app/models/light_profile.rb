class LightProfile < ApplicationRecord
  class InvalidInput < StandardError; end
  class NotFound < StandardError; end
  class TargetMismatch < StandardError; end
  class RevisionConflict < StandardError; end

  ID = /\A[a-z0-9][a-z0-9-]{0,63}\z/

  has_many :revisions, -> { order(:number) }, class_name: "LightProfileRevision", dependent: :restrict_with_exception, inverse_of: :light_profile

  validates :public_id, format: { with: ID }, uniqueness: true
  validates :system, inclusion: { in: Release::SYSTEMS }
  attr_readonly :public_id, :system
end
