class VideoDecorator
  def self.decorate(video)
    directory = File.dirname(video.storage_key)
    chapters = video.chapters.map.with_index(1) do |chapter, number|
      key = "#{directory}/#{VideoChaptersService.filename(number: number)}"
      chapter.slice("start", "title").merge("url" => StorageConfigurationService.media_url(key: key))
    end
    video.slice(:system, :kind, :title, :position, :duration).merge(
      "id" => video.public_id, "url" => StorageConfigurationService.media_url(key: video.storage_key), "chapters" => chapters
    )
  end

  def self.admin(video)
    decorate(video).merge("sha1" => video.file.sha1, "uploader" => video.upload.uploader)
  end
end
