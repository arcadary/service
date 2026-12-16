class Release < ApplicationRecord
  class NotFound < StandardError; end
  class InUse < StandardError; end
  class HasRecordings < StandardError; end

  SYSTEMS = { "nes" => "NES", "snes" => "SNES", "n64" => "Nintendo 64", "ps1" => "PlayStation", "gb" => "Game Boy", "gbc" => "Game Boy Color",
              "atari2600" => "Atari 2600", "atari7800" => "Atari 7800", "c64" => "Commodore 64", "amiga" => "Amiga", "arcade" => "Arcade" }.freeze
  MAME_SHORTNAME = /\A[a-z0-9_]+\z/
  MAX_MAME_SHORTNAME_LENGTH = 16
  VERIFICATION_LAYERS = { emulator: "emulator", steam_machine: "machine", steam_deck: "deck" }.freeze
  VERIFICATION_STATUSES = %w[works attention does_not_work unknown].freeze
  LOOKUP_FIELDS = %w[game_id system region revision].freeze
  STATUS_LABELS = { "works" => "Works", "attention" => "Needs attention", "does_not_work" => "Does not work", "unknown" => "Unknown" }.freeze
  LAYER_LABELS = { "emulator" => "Emulator", "machine" => "Steam Machine", "deck" => "Steam Deck" }.freeze

  C64_KEYBOARD = "c64-keyboard".freeze
  MAX_DISK_COUNT = 20
  MAX_AMIGA_DRIVE_COUNT = 4
  DEFAULT_AMIGA_KICKSTART = "a500-1.3".freeze
  KICKSTARTS = {
    DEFAULT_AMIGA_KICKSTART => "A500 Kickstart 1.3",
    "a500plus-2.04" => "A500+ Kickstart 2.04",
    "a1200-3.1" => "A1200 Kickstart 3.1"
  }.freeze
  CONTROLS_SCHEMA = ControlGuidance::EDIT_SCHEMA.deep_merge(items: { properties: {
    button: { enum: [ *ControlGuidance::BUTTONS, C64_KEYBOARD ] }
  } }).freeze

  belongs_to :controller_profile, optional: true
  belongs_to :game, touch: true
  has_many :files, -> { order(:id) }, class_name: "CatalogFile", inverse_of: :release
  has_many :shared_disks, inverse_of: :release, dependent: :destroy
  has_many :pictures
  has_many :recordings, -> { order(:id) }, inverse_of: :release

  validates :preferred, inclusion: { in: [ true, false ] }
  validates :system, format: { with: /\A[a-z0-9]+\z/ }
  validates :dat_name, presence: true, uniqueness: { scope: :system }
  validates :year, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validates :kickstart, inclusion: { in: KICKSTARTS.keys }, if: -> { system == "amiga" }
  validates :kickstart, inclusion: { in: [ nil ] }, unless: -> { system == "amiga" }
  validates :mame_shortname, format: { with: MAME_SHORTNAME }, length: { maximum: MAX_MAME_SHORTNAME_LENGTH }, allow_nil: true
  validates :mame_shortname, presence: true,
    if: -> { system == "arcade" && (new_record? || will_save_change_to_system? || will_save_change_to_mame_shortname?) }
  validates :mame_shortname, absence: true, unless: -> { system == "arcade" }
  validates :disk_count, numericality: { only_integer: true, in: 2..MAX_DISK_COUNT }, allow_nil: true
  validates :amiga_drive_count, numericality: { only_integer: true, in: 2..MAX_AMIGA_DRIVE_COUNT }, allow_nil: true
  VERIFICATION_LAYERS.each_value do |layer|
    validates "#{layer}_status", inclusion: { in: VERIFICATION_STATUSES }
    validates "#{layer}_reason", presence: true, if: -> { public_send("#{layer}_status") == "attention" }
  end

  validate :valid_controls, if: -> { will_save_change_to_controls? || will_save_change_to_system? }
  validate :matching_controller_profile
  validate :valid_input_overrides, if: -> { will_save_change_to_input_overrides? || will_save_change_to_system? }
  validate :valid_disk_count, if: -> { will_save_change_to_disk_count? || will_save_change_to_system? }
  validate :shared_disks_stay_in_game, if: :will_save_change_to_game_id?, on: :update
  validate :valid_amiga_drive_count, if: :amiga_drive_count

  after_update :schedule_lookup_purge, if: -> { (saved_changes.keys & LOOKUP_FIELDS).any? }

  def amiga_settings
    return unless system == "amiga"

    { "kickstart" => kickstart, "disk_count" => disk_count || 1, "drive_count" => amiga_drive_count || 1,
      "button_actions" => input_overrides.select { |setting, _| setting.end_with?("_action") } }
  end

  def system_label
    self.class.system_label(system)
  end

  def self.system_label(system)
    SYSTEMS.fetch(system) { system.upcase }
  end

  private
    def valid_disk_count
      errors.add(:disk_count, "is only supported on Amiga") if disk_count && system != "amiga"
      if persisted? && files.where("disk_number > ?", disk_count || 1).exists?
        errors.add(:disk_count, "is below an existing disk number")
      end
      if persisted? && shared_disks.joins(:file).where("files.disk_number > ?", disk_count || 1).exists?
        errors.add(:disk_count, "is below a shared disk number")
      end
    end

    def shared_disks_stay_in_game
      return unless persisted? && (shared_disks.exists? || SharedDisk.where(file_id: files.select(:id)).exists?)

      errors.add(:game, "cannot change while disks are shared")
    end

    def valid_amiga_drive_count
      unless system == "amiga" && disk_count && amiga_drive_count == [ disk_count, MAX_AMIGA_DRIVE_COUNT ].min
        errors.add(:amiga_drive_count, "must equal the Amiga disk count or 4, whichever is smaller")
      end
    end

    def valid_controls
      if !ControlGuidance.valid?(entries: controls, schema: CONTROLS_SCHEMA) ||
          (system != "c64" && controls.as_json.pluck("button").include?(C64_KEYBOARD))
        errors.add(:controls, :invalid)
      end
    end

    def matching_controller_profile
      if controller_profile && (controller_profile.game_id != game_id || controller_profile.system != system)
        errors.add(:controller_profile, :invalid)
      end
    end

    def valid_input_overrides
      errors.add(:input_overrides, :invalid) unless InputOverrides.valid?(system: system, overrides: input_overrides)
    end

    def schedule_lookup_purge
      ActiveRecord.after_all_transactions_commit do
        files.pluck(:sha1).each_slice(30) do |checksums|
          CdnService.purge_later(files: checksums.map { |sha1| CatalogService.file_url(sha1: sha1) })
        end
      end
    end
end
