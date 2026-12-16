class ReleaseDecorator
  def self.decorate(release)
    release.slice(:system, :region, :revision, :label, :year, :publisher, :preferred).merge(
      "input_overrides" => release.input_overrides.merge(release.controller_profile&.bindings || {}),
      "files" => release.files.map { |file| decorate_file(file) },
      "verification" => Release::VERIFICATION_LAYERS.transform_values { |layer| verification(release: release, layer: layer) }.stringify_keys,
      "recorded_video_ids" => release.files.flat_map { |file| file.videos.map(&:public_id) },
      "recordings" => release.recordings.map { |recording| RecordingDecorator.reference(recording) }
    ).tap do |document|
      document["controls"] = release.controls if release.controls.present?
      document["kickstart"] = release.kickstart if release.kickstart
      document["mame_shortname"] = release.mame_shortname if release.mame_shortname
      document["disk_count"] = release.disk_count if release.disk_count
      document["amiga_drive_count"] = release.amiga_drive_count if release.amiga_drive_count
      shared = shared_disks(release)
      document["shared_disks"] = shared if shared.present?
    end
  end

  def self.shared_disks(release)
    release.shared_disks.sort_by { |disk| [ disk.disk_number, disk.sha1 ] }.map do |disk|
      { "sha1" => disk.sha1, "disk_number" => disk.disk_number }
    end
  end

  def self.decorate_file(file)
    file.slice(:sha1, :status).tap do |document|
      document["disk_number"] = file.disk_number if file.disk_number
    end
  end

  def self.verification(release:, layer:)
    %w[status reason core_version tested_at].to_h do |name|
      value = release.public_send("#{layer}_#{name}")
      [ name, name == "tested_at" ? value&.iso8601 : value ]
    end
  end
  private_class_method :verification
end
