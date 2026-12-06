require "zlib"
require_relative "upload_helpers"

module ScreenshotHelpers
  include UploadHelpers

  def png_chunk(type, payload)
    [ payload.bytesize ].pack("N") + type + payload + [ Zlib.crc32(type + payload) ].pack("N")
  end

  def png(width: 2, height: 2, pixel: "\x12\x34\x56\xff".b, chunks: [])
    header = [ width, height, 8, 6, 0, 0, 0 ].pack("NNC5")
    rows = ("\0".b + pixel * width) * height
    ScreenshotPngService::SIGNATURE + png_chunk("IHDR", header) + chunks.join + png_chunk("IDAT", Zlib.deflate(rows)) + png_chunk("IEND", "")
  end

  def red_png
    png(pixel: "\xff\0\0\xff".b)
  end

  def green_png
    png(pixel: "\0\xff\0\xff".b)
  end

  def jpeg(width: 2, height: 2)
    require "vips"
    Vips::Image.black(width, height, bands: 3).jpegsave_buffer
  end

  def confirmed_screenshot(bytes: png, uploader: admin_username, content_type: "image/png")
    confirmed_upload(kind: "screenshot", files: { "screenshot.#{content_type.delete_prefix("image/")}" => [ bytes, content_type ] }, uploader: uploader)
  end

  def upload_screenshot(release:, kind: "gameplay", bytes: png)
    upload = confirmed_screenshot(bytes: bytes)
    target = Picture::ARTWORK_KINDS.include?(kind) ? { game_id: release.game.public_id } : { release_id: release.id }
    ScreenshotService.create(upload_id: upload.public_id, **target, kind: kind, licence: "CC BY 4.0", uploader: upload.uploader)
  end
end
