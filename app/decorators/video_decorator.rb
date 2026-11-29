class VideoDecorator
  def self.decorate(video)
    video.slice(:system, :kind, :title, :position, :duration, :chapters).merge(
      "id" => video.public_id, "url" => StorageConfigurationService.media_url(key: video.storage_key)
    )
  end

  def self.admin(video)
    decorate(video).merge("sha1" => video.file.sha1, "uploader" => video.upload.uploader)
  end
end
