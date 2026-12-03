require_relative "upload_helpers"
require_relative "video_package_helpers"

module RecordingHelpers
  include UploadHelpers
  include VideoPackageHelpers

  def recording_source(**changes)
    {
      "system" => "nes", "game" => "Synthetic Game", "media" => "NES/S/Synthetic Game.nes", "gameSha1" => "a" * 40,
      "options" => {}, "videoStart" => 3, "coreName" => "Mesen", "coreVersion" => "0.9.9", "coreSha256" => "b" * 64,
      "chapters" => [
        { "title" => "Boot", "state" => false, "runs" => [ [ 0, 3 ] ], "ramSha1" => "c" * 40, "pictureSha1" => "1" * 40 },
        { "title" => "First room", "state" => false, "runs" => [ [ 0, 2 ], [ 8, 1 ] ], "ramSha1" => "d" * 40, "pictureSha1" => "2" * 40 },
        { "title" => "Second room", "state" => false, "runs" => [ [ 8, 2 ], [ 129, 4 ] ], "ramSha1" => "e" * 40, "pictureSha1" => "3" * 40 }
      ],
      "complete" => true
    }.merge(changes.stringify_keys)
  end

  def recording_document
    {
      "core" => { "name" => "Mesen", "version" => "0.9.9" }, "video_start" => 3, "frames" => 12,
      "inputs" => [ [ 0, 5 ], [ 8, 3 ], [ 129, 4 ] ],
      "checkpoints" => [ { "frame" => 3, "picture_sha1" => "1" * 40 }, { "frame" => 6, "picture_sha1" => "2" * 40 },
        { "frame" => 12, "picture_sha1" => "3" * 40 } ]
    }
  end

  def confirmed_recording(source: recording_source)
    confirmed_upload(kind: "recording", files: { "recording.json" => [ JSON.generate(source), "application/json" ] })
  end

  def published_video(file:)
    upload = confirmed_upload(kind: "video", files: video_package_files)
    VideoService.create(upload_id: upload.public_id, sha1: file.sha1, kind: "playthrough", uploader: upload.uploader, title: "Full run")
  end

  def published_recording(file:, video: published_video(file: file))
    upload = confirmed_recording
    RecordingService.create(upload_id: upload.public_id, video_id: video.public_id, sha1: file.sha1, uploader: upload.uploader)
  end
end
