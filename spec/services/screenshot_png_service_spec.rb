require "rails_helper"
require_relative "../support/screenshot_helpers"

RSpec.describe ScreenshotPngService do
  include ScreenshotHelpers

  def decode(bytes, system: "gb")
    described_class.new(bytes: bytes, limit: described_class::LIMITS.fetch(system)).decode
  end

  it "keeps only pixels and measures and hashes the stored PNG" do
    bytes = png(chunks: [ png_chunk("tEXt", "Comment\0private metadata") ])
    result = decode(bytes)
    expect(result.slice(:width, :height)).to eq(width: 2, height: 2)
    expect(result.fetch(:bytes)).not_to include("private metadata")
    expect(result.fetch(:sha256)).to eq(Digest::SHA256.hexdigest(result.fetch(:bytes)))
    image = Vips::Image.pngload_buffer(result.fetch(:bytes))
    expect(image.write_to_memory).to eq("\x12\x34\x56\xff".b * 4)
    expect(decode(result.fetch(:bytes))).to eq(result)
  end

  ScreenshotPngService::LIMITS.each do |system, (width, height)|
    it "accepts the fixed #{system} ceilings and rejects either dimension beyond them before decoding" do
      expect(decode(png(width: width, height: height), system: system).slice(:width, :height)).to eq(width: width, height: height)
      expect(Vips::Image).not_to receive(:pngload_buffer)
      expect { decode(png(width: width + 1, height: 1), system: system) }.to raise_error(Picture::InvalidImage)
      expect { decode(png(width: 1, height: height + 1), system: system) }.to raise_error(Picture::InvalidImage)
    end
  end

  it "rejects malformed, animated and truncated PNGs, including corrupt compressed pixels" do
    broken_pixels = ScreenshotPngService::SIGNATURE + png_chunk("IHDR", [ 2, 2, 8, 6, 0, 0, 0 ].pack("NNC5")) + png_chunk("IDAT", "broken") + png_chunk("IEND", "")
    [ "not a PNG", png.byteslice(0...-1), png(chunks: [ png_chunk("acTL", [ 1, 0 ].pack("NN")) ]), broken_pixels ].each do |bytes|
      expect { decode(bytes) }.to raise_error(Picture::InvalidImage)
    end
    zero_dimensions = png
    zero_dimensions[8, 25] = png_chunk("IHDR", [ 0, 2, 8, 6, 0, 0, 0 ].pack("NNC5"))
    expect { decode(zero_dimensions) }.to raise_error(Picture::InvalidImage)
  end

  it "rejects PNGs libvips warns about without writing to stderr" do
    header = png_chunk("IHDR", [ 2, 2, 8, 6, 0, 0, 0 ].pack("NNC5"))
    rows = ("\0".b + "\x12\x34\x56\xff".b * 2) * 2
    compressed = Zlib.deflate(rows)
    corrupt = [ Zlib.deflate(rows.byteslice(0, 5)), compressed.byteslice(0...-6), compressed.byteslice(0...-4) + "\0\0\0\0".b ].map do |data|
      ScreenshotPngService::SIGNATURE + header + png_chunk("IDAT", data) + png_chunk("IEND", "")
    end

    expect do
      corrupt.each { |bytes| expect { decode(bytes) }.to raise_error(Picture::InvalidImage) }
    end.not_to output.to_stderr_from_any_process
  end
end
