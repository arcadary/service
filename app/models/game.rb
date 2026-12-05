class Game < ApplicationRecord
  class NotFound < StandardError; end

  PUBLIC_ID = /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/
  CONTROLS_SCHEMA = {
    type: "array", maxItems: 9,
    items: {
      type: "object", additionalProperties: false, required: %w[button action],
      properties: {
        button: { type: "string", enum: %w[a b select start dpad x y l r] },
        action: { type: "string", pattern: "\\S", maxLength: 24 },
        detail: { type: "string", pattern: "\\S" }
      }
    }
  }.freeze

  CONTROL_LABEL_LIMIT = 12
  CONTROL_EDIT_SCHEMA = CONTROLS_SCHEMA.deep_merge(items: { properties: {
    action: { maxLength: CONTROL_LABEL_LIMIT, not: { pattern: "[\\u0000-\\u001f\\u007f-\\u009f\\u2028\\u2029]" } }
  } }).freeze

  belongs_to :cover_picture, class_name: "Picture", optional: true
  has_many :releases, -> { order(:id) }, inverse_of: :game
  has_many :controller_profiles, dependent: :destroy
  has_many :pictures, -> { order(:system, :kind, :position) }, inverse_of: :game
  has_many :videos, -> { order(:system, :kind, :position) }, inverse_of: :game

  validates :public_id, format: { with: PUBLIC_ID }, uniqueness: true
  validates :title, presence: true
  validates :players, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validates :about, length: { maximum: 300 }
  validate :stable_public_id, on: :update
  validate :own_cover_picture
  validate :valid_controls, if: :will_save_change_to_controls?

  after_commit :purge_document
  after_save :mark_cache_purge
  after_touch :mark_cache_purge
  after_destroy :mark_cache_purge

  def cover
    cover_picture || pictures.find { |picture| picture.kind == "title" }
  end

  def year
    releases.filter_map(&:year).min
  end

  private
    def mark_cache_purge
      GameCachePurgeService.mark(game_id: public_id)
    end

    def stable_public_id
      errors.add(:public_id, :immutable) if will_save_change_to_public_id?
    end

    def own_cover_picture
      errors.add(:cover_picture, :invalid) if cover_picture && cover_picture.game_id != id
    end

    def valid_controls
      entries = controls.as_json
      unless JSONSchemer.schema(CONTROL_EDIT_SCHEMA).valid?(entries) && entries.pluck("button").uniq.size == entries.size
        errors.add(:controls, :invalid)
      end
    end

    def purge_document
      CdnService.purge_later(files: [ CatalogService.game_url(public_id: public_id) ])
    end
end
