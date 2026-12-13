class Game < ApplicationRecord
  class NotFound < StandardError; end
  class MergeConflict < StandardError
    REASONS = %w[same_game poster landscape picture video preferred_release controller_profile controls].freeze
  end

  PUBLIC_ID = /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/
  TITLES_SCHEMA = {
    type: "object", propertyNames: { pattern: "^[a-z]{2}$" }, additionalProperties: { type: "string", pattern: "\\S" }
  }.freeze

  self.ignored_columns += [ "cover_picture_id" ]

  has_many :releases, -> { order(:id) }, inverse_of: :game
  has_many :controller_profiles, dependent: :destroy
  has_many :pictures, -> { order(:system, :kind, :position) }, inverse_of: :game
  has_many :videos, -> { order(:system, :kind, :position) }, inverse_of: :game

  validates :public_id, format: { with: PUBLIC_ID }, uniqueness: true
  validates :title, presence: true
  validates :players, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validates :about, length: { maximum: 300 }
  validates :preferred_system, inclusion: { in: Release::SYSTEMS.keys }, allow_nil: true
  validate :stable_public_id, on: :update
  validate :valid_titles, if: :will_save_change_to_titles?
  validate :valid_controls, if: :will_save_change_to_controls?
  validate :released_preferred_system, if: -> { preferred_system && will_save_change_to_preferred_system? }

  after_commit :purge_document
  after_save :mark_cache_purge
  after_touch :mark_cache_purge
  after_destroy :mark_cache_purge

  def self.with_alternative_title(query:)
    term = fold_title(query)
    where(id: pluck(:id, :titles).filter_map { |id, titles| id if titles.values.any? { |title| fold_title(title).include?(term) } })
  end

  def self.fold_title(title)
    title.unicode_normalize(:nfd).gsub(/\p{Mn}/, "").downcase
  end
  private_class_method :fold_title

  def cover
    pictures.find { |picture| picture.kind == "poster" } || pictures.find { |picture| picture.kind == "title" }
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

    def valid_titles
      errors.add(:titles, "need a two-letter language code and a title") unless JSONSchemer.schema(TITLES_SCHEMA).valid?(titles.as_json)
    end

    def released_preferred_system
      errors.add(:preferred_system, "needs a release on that system") unless releases.exists?(system: preferred_system)
    end

    def valid_controls
      errors.add(:controls, :invalid) unless ControlGuidance.valid?(entries: controls, schema: ControlGuidance::EDIT_SCHEMA)
    end

    def purge_document
      CdnService.purge_later(files: [ CatalogService.game_url(public_id: public_id) ])
    end
end
