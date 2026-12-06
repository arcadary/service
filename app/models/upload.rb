class Upload < ApplicationRecord
  class InvalidInput < StandardError; end
  class NotFound < StandardError; end
  class Expired < StandardError; end
  class Conflict < StandardError; end
  class TooLarge < StandardError; end
  class Rejected < StandardError; end
  class Full < StandardError; end
  class InterruptedTransfer < StandardError; end
  class Incomplete < StandardError; end
  class StorageDisabled < StandardError; end
  class StorageUnavailable < StandardError; end

  LIFETIME = 24.hours
  QUOTA_BYTES = 10.gigabytes
  PART_BYTES = 32.megabytes
  STATES = %w[open checking confirmed rejected used].freeze
  LIMITS = {
    "screenshot" => { file_bytes: { "image/png" => Picture::ARTWORK_BYTES, "image/jpeg" => Picture::ARTWORK_BYTES },
                      upload_bytes: Picture::ARTWORK_BYTES, files: 1 },
    "video" => { file_bytes: { "text/vtt" => 1.megabyte, "video/webm" => 480.megabytes },
                 upload_bytes: 2.gigabytes, files: 1 + Video::CHAPTER_CUES },
    "recording" => { file_bytes: { "application/json" => Recording::FILE_BYTES }, upload_bytes: Recording::FILE_BYTES, files: 1 }
  }.freeze
  MEDIA_KINDS = %w[screenshot video].freeze

  has_many :files, -> { order(:name) }, class_name: "UploadFile", dependent: :delete_all, inverse_of: :upload

  attribute :public_id, :string, default: -> { SecureRandom.uuid }

  validates :kind, inclusion: { in: LIMITS.keys }
  validates :state, inclusion: { in: STATES }
  validates :uploader, presence: true, length: { maximum: 200 }
  attr_readonly :public_id, :kind, :expires_at

  def limits
    LIMITS.fetch(kind).merge(part_bytes: PART_BYTES)
  end

  def expired?
    expires_at <= Time.current
  end
end
