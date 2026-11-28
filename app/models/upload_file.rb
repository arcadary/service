class UploadFile < ApplicationRecord
  belongs_to :upload, inverse_of: :files

  scope :incomplete, -> { where(arel_table[:received_bytes].lt(arel_table[:byte_size])) }

  validates :byte_size, numericality: { only_integer: true, greater_than: 0 }
  validates :received_bytes, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: :byte_size }
  validates :sha256, format: { with: /\A[0-9a-f]{64}\z/ }, if: :complete?
  validates :sha256, absence: true, unless: :complete?
  validate { errors.add(:name, :invalid) unless self.class.valid_name?(name.to_s) }
  attr_readonly :name, :byte_size, :content_type

  def self.valid_name?(name)
    /\A[^\s\\:%?#\x00-\x1f\x7f]{1,1024}\z/.match?(name) && name.split("/", -1).none? { |part| [ "", ".", ".." ].include?(part) }
  end

  def complete?
    received_bytes == byte_size
  end
end
