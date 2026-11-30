class PictureDecorator
  def self.decorate(picture)
    picture.slice(:system, :kind, :position, :width, :height, :licence).merge("url" => StorageConfigurationService.media_url(key: picture.storage_key))
  end

  def self.admin(picture)
    decorate(picture).merge("id" => picture.id, "release_id" => picture.release_id, "uploader" => picture.upload.uploader,
      "review_status" => picture.review_status)
  end
end
