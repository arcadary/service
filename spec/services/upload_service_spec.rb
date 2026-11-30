require "rails_helper"
require_relative "../support/screenshot_helpers"
require_relative "../support/video_package_helpers"

RSpec.describe UploadService do
  include ScreenshotHelpers
  include VideoPackageHelpers
  include ActiveSupport::Testing::TimeHelpers

  def stored_screenshot
    described_class.create(kind: "screenshot", uploader: "Uploader").tap do |upload|
      receive_file(upload: upload, name: "screenshot.png", bytes: png, content_type: "image/png")
    end
  end

  def partial_video(bytes)
    described_class.create(kind: "video", uploader: "Uploader").tap do |upload|
      receive_file(upload: upload, name: "chapter-001.webm", bytes: bytes, range: 0..15, content_type: "video/webm")
    end
  end

  it "deletes expired uploads, the unlinked media copy of a confirmed video nobody used and folders a crash left behind" do
    expired = stored_screenshot
    incomplete = partial_video(webm_bytes)
    video = confirmed_upload(kind: "video", files: video_package_files)
    chapters_key = VideoService.key(public_id: video.public_id, name: "chapters.vtt")
    expect(StorageConfigurationService.media_service.exist?(chapters_key)).to be(true)
    travel 25.hours
    live = stored_screenshot
    orphan = StorageConfigurationService.uploads_root.join(SecureRandom.uuid).tap(&:mkpath)

    UploadCleanupJob.perform_now

    expect(Upload.where(id: [ expired.id, video.id, incomplete.id ])).to be_empty
    expect(UploadFile.where(upload_id: incomplete.id)).to be_empty
    expect(StorageConfigurationService.uploads_root.join(expired.public_id)).not_to exist
    expect(StorageConfigurationService.uploads_root.join(incomplete.public_id)).not_to exist
    expect(StorageConfigurationService.media_service.exist?(chapters_key)).to be(false)
    expect(orphan).not_to exist
    expect(StorageConfigurationService.uploads_root.join(live.public_id, "screenshot.png")).to exist
  end

  it "counts only uploads still holding files against the disk quota" do
    stub_const("Upload::QUOTA_BYTES", png.bytesize)
    upload = stored_screenshot
    expect { stored_screenshot }.to raise_error(Upload::Full)
    described_class.confirm(upload_id: upload.public_id, uploader: "Uploader")
    UploadCheckJob.perform_now(upload.id)
    described_class.use(upload_id: upload.public_id, kind: "screenshot", uploader: "Uploader") { :used }
    expect(stored_screenshot.files.size).to eq(1)
  end

  it "counts an incomplete file's whole size against the disk quota from its first part" do
    stub_const("Upload::QUOTA_BYTES", webm_bytes.bytesize + png.bytesize - 1)
    partial_video(webm_bytes)
    expect { stored_screenshot }.to raise_error(Upload::Full)
  end
end
