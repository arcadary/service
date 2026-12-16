class RecordingDecorator
  DOC_VERSION = 3

  def self.decorate(recording)
    document = reference(recording).merge("core" => { "name" => recording.core_name, "version" => recording.core_version })
      .merge(recording.slice(:video_start, :frames, :inputs, :checkpoints))
    document["input_overrides"] = recording.input_overrides if recording.input_overrides.present?
    document["video_timeline"] = recording.video_timeline.except("upload_id") if recording.video_timeline
    document
  end

  def self.reference(recording)
    attributes = { "id" => recording.public_id, "video_id" => recording.video.public_id }
    attributes["amiga_setup"] = recording.amiga_setup if recording.amiga_setup
    attributes
  end

  def self.admin(recording)
    recording.slice(:release_id, :core_version, :frames).merge("id" => recording.public_id, "sha1" => recording.file.sha1)
  end
end
