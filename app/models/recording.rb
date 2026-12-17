class Recording < ApplicationRecord
  class NotFound < StandardError; end
  class SettingsMismatch < StandardError; end

  PUBLIC_ID = /\A[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\z/
  CORES_BY_SYSTEM = { "nes" => "Mesen", "snes" => "bsnes", "gb" => "SameBoy", "gbc" => "SameBoy",
                      "atari2600" => "tia", "atari7800" => "ProSystem", "c64" => "VICE x64sc", "n64" => "Mupen64Plus-Next", "amiga" => "PUAE" }.freeze
  INPUT_SETTINGS = {
    "c64" => InputOverrides.settings(system: "c64").except("true_drive_emulation"),
    "amiga" => InputOverrides.settings(system: "amiga")
  }.freeze
  INPUT_OVERRIDES_SCHEMA = InputOverrides.schema(
    settings: InputOverrides.settings(system: INPUT_SETTINGS.keys).except("true_drive_emulation")).freeze
  AMIGA_SETUP_SCHEMA = {
    type: "object", additionalProperties: false, required: %w[kickstart disk_sha1s drive_count],
    properties: {
      kickstart: { type: "string", enum: Release::KICKSTARTS.keys },
      disk_sha1s: { type: "array", minItems: 1, maxItems: Release::MAX_DISK_COUNT, uniqueItems: true,
        items: { type: "string", pattern: "^[0-9a-f]{40}$" } },
      drive_count: { type: "integer", minimum: 1, maximum: Release::MAX_AMIGA_DRIVE_COUNT }
    }
  }.freeze
  SAMEBOY_MODELS_BY_SYSTEM = { "gb" => "Game Boy", "gbc" => "Game Boy Color" }.freeze
  CORE_VERSION = /\A[0-9A-Za-z](?:[0-9A-Za-z.+-]| (?=[0-9A-Za-z])){0,31}\z/
  FILE_BYTES = 4.megabytes
  MAX_FRAMES = 8_000_000

  belongs_to :video, inverse_of: :recordings
  belongs_to :release, touch: true, inverse_of: :recordings
  belongs_to :file, class_name: "CatalogFile", inverse_of: :recordings

  attribute :public_id, :string, default: -> { SecureRandom.uuid }
  attr_readonly :public_id

  validates :core_name, inclusion: { in: ->(recording) { Array(CORES_BY_SYSTEM[recording.release&.system]) } }
  validates :core_version, format: { with: CORE_VERSION }
  validates :frames, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: MAX_FRAMES }
  validates :video_start, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :inputs, :checkpoints, :uploader, presence: true
  validate :source_matches_video
  validate :supported_input_overrides
  validate :valid_amiga_setup

  scope :using_amiga_disk, ->(sha1) {
    where("EXISTS (SELECT 1 FROM json_each(recordings.amiga_setup, '$.disk_sha1s') WHERE value = ?)", sha1)
  }

  def amiga_settings
    return unless amiga_setup

    { "kickstart" => amiga_setup.fetch("kickstart"), "disk_count" => amiga_setup.fetch("disk_sha1s").size,
      "drive_count" => amiga_setup.fetch("drive_count"), "button_actions" => input_overrides }
  end

  private
    def supported_input_overrides
      return if input_overrides == {}

      settings = INPUT_SETTINGS[release&.system]
      return if settings && JSONSchemer.schema(InputOverrides.schema(settings: settings)).valid?(input_overrides) &&
        !InputOverrides.conflicting?(overrides: input_overrides)

      errors.add(:input_overrides, :invalid)
    end

    def valid_amiga_setup
      if release&.system == "amiga"
        return if JSONSchemer.schema(AMIGA_SETUP_SCHEMA).valid?(amiga_setup) && amiga_setup.fetch("disk_sha1s").first == file&.sha1 &&
          [ 1, [ amiga_setup.fetch("disk_sha1s").size, Release::MAX_AMIGA_DRIVE_COUNT ].min ].include?(amiga_setup.fetch("drive_count"))
      elsif amiga_setup.nil?
        return
      end

      errors.add(:amiga_setup, :invalid)
    end

    def source_matches_video
      errors.add(:file, :invalid) unless file && file.release_id == release_id
      errors.add(:release, :invalid) unless release && video && release.game_id == video.game_id && release.system == video.system
    end
end
