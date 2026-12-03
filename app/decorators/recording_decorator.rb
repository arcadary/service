class RecordingDecorator
  DOC_VERSION = 1

  def self.decorate(recording)
    reference(recording).merge("core" => { "name" => recording.core_name, "version" => recording.core_version })
      .merge(recording.slice(:video_start, :frames, :inputs, :checkpoints))
  end

  def self.reference(recording)
    { "id" => recording.public_id, "video_id" => recording.video.public_id }
  end

  def self.admin(recording)
    recording.slice(:release_id, :core_version, :frames).merge("id" => recording.public_id, "sha1" => recording.file.sha1)
  end
end
