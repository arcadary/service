FactoryBot.define do
  factory :video do
    transient do
      encoding_id { nil }
      media { nil }
      files { nil }
    end

    release
    kind { "playthrough" }
    position { release.videos.where(kind: kind).count }
    title { "A playthrough" }
    encoding do
      association :video_encoding, strategy: :build, video: instance, **{ public_id: encoding_id, media: media, files: files }.compact
    end
  end

  factory :video_encoding do
    video { association :video, encoding: instance }
    public_id { SecureRandom.uuid }
    source_sha1 { video.release.sha1 }
    capture { { "tool" => "synthetic-capture", "version" => "1", "captured_at" => "2026-11-28T11:00:00.000000Z" } }
    files { [] }
    media { { "format" => "ts", "audio" => true, "duration" => 2.5, "chapters" => [] } }
  end

  factory :video_connection do
    source_video factory: :video
    target_video { association :video, release: source_video.release }
    position { source_video.connections.count }
  end
end
