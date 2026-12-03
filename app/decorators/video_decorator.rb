class VideoDecorator
  def self.decorate(video)
    video.slice(:system, :kind, :is_sample, :title, :position, :duration).merge("id" => video.public_id, "chapters" => chapters(video))
  end

  def self.chapters(video)
    directory = File.dirname(video.storage_key)
    video.chapters.map.with_index(1) do |chapter, number|
      key = "#{directory}/#{VideoChaptersService.filename(number: number)}"
      chapter.slice("start", "title").merge("url" => StorageConfigurationService.media_url(key: key))
    end
  end

  def self.admin(video)
    decorate(video).merge("sha1" => video.file.sha1, "uploader" => video.upload.uploader,
      "recordings" => video.recordings.map { |recording| RecordingDecorator.admin(recording) })
  end
end
