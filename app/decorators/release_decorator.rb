class ReleaseDecorator
  def self.decorate(release)
    release.slice(:system, :region, :revision, :label, :year, :publisher, :preferred).merge(
      "input_overrides" => release.input_overrides.merge(release.controller_profile&.bindings || {}),
      "files" => release.files.map { |file| file.slice(:sha1, :status) },
      "verification" => Release::VERIFICATION_LAYERS.transform_values { |layer| verification(release: release, layer: layer) }.stringify_keys,
      "recorded_video_ids" => release.files.flat_map { |file| file.videos.map(&:public_id) },
      "recordings" => release.recordings.map { |recording| RecordingDecorator.reference(recording) }
    ).tap do |document|
      document["controls"] = release.controls if release.controls.present?
      document["kickstart"] = release.kickstart if release.kickstart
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
