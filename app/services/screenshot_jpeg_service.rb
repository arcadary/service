class ScreenshotJpegService
  SIGNATURE = "\xFF\xD8\xFF".b.freeze
  QUALITY = 92

  def initialize(bytes:, limit:)
    @bytes, @limit = bytes, limit
  end

  def decode
    raise Picture::InvalidImage unless @bytes.start_with?(SIGNATURE)

    require "vips"
    ScreenshotPngService::DECODE_LOCK.synchronize { reencode_pixels }
  end

  private
    def reencode_pixels
      Vips.vips_error_clear
      image = Vips::Image.jpegload_buffer(@bytes, access: :sequential, fail_on: :warning)
      raise Picture::InvalidImage unless [ image.width, image.height ].zip(@limit).all? { |value, maximum| value <= maximum }

      image = image.colourspace(:srgb)
      memory = image.write_to_memory
      raise Vips::Error unless Vips.vips_error_buffer.empty?

      pixels = Vips::Image.new_from_memory(memory, image.width, image.height, image.bands, image.format).copy(interpretation: :srgb)
      jpeg = pixels.jpegsave_buffer(Q: QUALITY, strip: true)
      { bytes: jpeg, width: pixels.width, height: pixels.height, sha256: Digest::SHA256.hexdigest(jpeg), content_type: "image/jpeg" }
    rescue Vips::Error
      raise Picture::InvalidImage
    ensure
      Vips.vips_error_clear
    end
end
