class CatalogEditService
  class InvalidInput < StandardError; end

  def self.create_game(attributes:)
    Game.create!(attributes.reverse_merge(public_id: attributes.fetch(:title, "").parameterize))
  end

  def self.create_release(game_id:, attributes:, first_file: nil)
    attributes = attributes.reverse_merge(kickstart: Release::DEFAULT_AMIGA_KICKSTART) if attributes[:system] == "amiga"
    Release.transaction do
      release = CatalogService.game(public_id: game_id).releases.build
      save_release(release: release, attributes: attributes)
      if first_file
        file = first_file.reverse_merge(note: "Initial file for #{release.dat_name}")
        add_file(release_id: release.id, **file)
      end
      release
    end
  end

  def self.move_file(sha1:, release_id:, note: nil, disk_number: nil)
    CatalogFile.transaction do
      file = CatalogService.file(sha1: sha1)
      target = CatalogService.release(id: release_id)
      raise InvalidInput if file.release_id == target.id
      raise CatalogFile::Shared if file.shared_disks.exists?
      check_recorded_file(file: file)
      if file.videos.exists? && (file.release.game_id != target.game_id || file.release.system != target.system)
        raise Video::TargetMismatch
      end

      file.update!(release: target, note: note || file.note, disk_number: disk_number)
      file
    end
  end

  def self.remove_file(sha1:)
    CatalogFile.transaction do
      file = CatalogService.file(sha1: sha1)
      raise CatalogFile::HasVideos if file.videos.exists?
      raise CatalogFile::Shared if file.shared_disks.exists?
      check_recorded_file(file: file)
      raise CatalogFile::LastFile unless file.release.files.where.not(id: file.id).exists?

      file.destroy!
    end
  end

  def self.check_recorded_file(file:)
    if file.recordings.exists? || (file.release.system == "amiga" && Recording.using_amiga_disk(file.sha1).exists?)
      raise CatalogFile::HasRecordings
    end
  end
  private_class_method :check_recorded_file

  def self.remove_release(release_id:)
    Release.transaction do
      release = CatalogService.release(id: release_id)
      if release.files.exists? || release.pictures.exists? ||
          Release::VERIFICATION_LAYERS.values.any? { |layer| release.public_send("#{layer}_status") != "unknown" }
        raise Release::InUse
      end

      release.destroy!
      clear_preferred_system(game: release.game, system: release.system)
      release
    end
  end

  def self.clear_preferred_system(game:, system:)
    return unless game.preferred_system == system && !game.releases.exists?(system: system)

    game.update!(preferred_system: nil)
  end
  private_class_method :clear_preferred_system

  def self.game(id:, attributes:)
    raise InvalidInput if attributes.empty?

    game = CatalogService.game(public_id: id)
    game.update!(attributes)
    CatalogService.game(public_id: id)
  end

  def self.release(id:, attributes:)
    raise InvalidInput if attributes.empty?

    Release.transaction do
      save_release(release: CatalogService.release(id: id), attributes: attributes)
    end
  end

  def self.save_release(release:, attributes:)
    release.assign_attributes(merge_input_overrides(attributes: attributes.except(:shared_disks), current: release.input_overrides))
    if attributes.key?(:shared_disks)
      files = resolve_shared_disks(release: release, entries: attributes.fetch(:shared_disks))
      release.shared_disks.reject { |disk| files.include?(disk.file) }.each do |disk|
        raise CatalogFile::HasRecordings if release.recordings.using_amiga_disk(disk.sha1).exists?

        disk.destroy!
      end
      added_files = files - release.shared_disks.reload.map(&:file)
    end
    previous_count, next_count = release.disk_count_change_to_be_saved
    renumber_files = release.persisted? && previous_count.nil? != next_count.nil?
    if release.preferred?
      previous = Release.where(game_id: release.game_id, system: release.system, preferred: true).where.not(id: release.id).first
      previous&.update!(preferred: false)
    end
    raise Release::HasRecordings if release.recordings.any? { |recording| recording.amiga_settings != release.amiga_settings }

    release.save!
    if renumber_files
      release.files.each { |file| file.update!(disk_number: next_count && 1) }
    end
    added_files&.each { |file| release.shared_disks.create!(file: file) }
    release
  end
  private_class_method :save_release

  def self.resolve_shared_disks(release:, entries:)
    disks = entries.as_json
    unless JSONSchemer.schema(CatalogDocumentSchema::SHARED_DISKS).valid?(disks)
      release.errors.add(:shared_disks, "need a SHA-1 and a secondary disk number for each entry")
      raise ActiveRecord::RecordInvalid, release
    end

    checksums = disks.pluck("sha1")
    if checksums.uniq != checksums
      release.errors.add(:shared_disks, "must list each SHA-1 once")
      raise ActiveRecord::RecordInvalid, release
    end

    files = CatalogFile.where(sha1: checksums).includes(:release).index_by(&:sha1)
    disks.map do |disk|
      file = files[disk.fetch("sha1")]
      unless file && file.disk_number == disk.fetch("disk_number")
        release.errors.add(:shared_disks, "must use a registered SHA-1 at the requested disk number")
        raise ActiveRecord::RecordInvalid, release
      end

      file
    end
  end
  private_class_method :resolve_shared_disks

  def self.merge_input_overrides(attributes:, current:)
    return attributes unless attributes.key?(:input_overrides)

    attributes.merge(input_overrides: current.merge(attributes.fetch(:input_overrides).to_h.stringify_keys).compact)
  end
  private_class_method :merge_input_overrides

  def self.add_file(release_id:, sha1:, status:, note:, size: nil, disk_number: nil)
    CatalogFile.transaction do
      release = CatalogService.release(id: release_id)
      release.files.create!(sha1: sha1, status: status, note: note, size: size, source: "admin", disk_number: disk_number)
    end
  end

  def self.set_file_disk_number(release_id:, sha1:, disk_number:)
    CatalogFile.transaction do
      file = CatalogService.file(sha1: sha1)
      raise InvalidInput if file.release_id != release_id
      if file.disk_number != disk_number
        raise CatalogFile::Shared if file.shared_disks.exists?

        check_recorded_file(file: file)
      end

      file.update!(disk_number: disk_number)
      file
    end
  end

  def self.set_file_status(release_id:, sha1:, status:)
    CatalogFile.transaction do
      file = CatalogService.file(sha1: sha1)
      raise InvalidInput if file.release_id != release_id

      file.update!(status: status) if file.status != status
      file
    end
  end

  def self.verify(release_id:, sha1:, layer:, status:, core_version: nil, tested_at: nil, reason: nil)
    begin
      timestamp = Time.iso8601(tested_at) if tested_at
    rescue ArgumentError
      raise InvalidInput
    end
    raise InvalidInput if status != "unknown" && (core_version.blank? || timestamp.nil?)

    raise InvalidInput if status != "unknown" && sha1.blank?

    release = CatalogService.release(id: release_id)
    raise InvalidInput if sha1.present? && CatalogService.file(sha1: sha1).release_id != release.id

    prefix = Release::VERIFICATION_LAYERS.fetch(layer.to_sym) { raise InvalidInput }
    attributes = { status: status, reason: reason, core_version: core_version, tested_at: timestamp }
    if status == "unknown"
      attributes.merge!(reason: nil, core_version: nil, tested_at: nil)
    end
    release.update!(attributes.transform_keys { |field| "#{prefix}_#{field}" })
    release
  end
end
