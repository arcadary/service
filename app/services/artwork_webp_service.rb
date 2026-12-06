class ArtworkWebpService
  QUALITY = 90

  def self.encode(image:)
    require "vips"
    webp = ScreenshotPngService::DECODE_LOCK.synchronize do
      Vips::Image.new_from_buffer(image.fetch(:bytes), "").webpsave_buffer(Q: QUALITY, strip: true)
    end
    image.merge(bytes: webp, sha256: Digest::SHA256.hexdigest(webp), content_type: "image/webp")
  rescue Vips::Error
    raise Picture::InvalidImage
  end
end
