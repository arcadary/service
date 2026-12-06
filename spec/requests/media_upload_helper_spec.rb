require "rails_helper"
require_relative "../support/recording_helpers"
require_relative "../support/screenshot_helpers"

load Rails.root.join("bin/media-upload")

RSpec.describe "Local media upload helper", type: :request do
  include ActiveJob::TestHelper
  include RecordingHelpers
  include ScreenshotHelpers

  before do
    host! "localhost"
    stub_admin_credentials
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with("ARCADARY_CATALOG_BASE_URL", MediaUpload::ORIGIN).and_return("http://localhost")
    allow(ENV).to receive(:fetch).with("ARCADARY_CATALOG_AUTHORIZATION", "").and_return(admin_authorization)
    stub_const("MediaUpload::POLL_INTERVAL", 0)
  end

  def fake_http(&handler)
    allow(Net::HTTP).to receive(:new).and_wrap_original do |new_http, *arguments|
      expect(arguments.first).to eq("localhost")
      new_http.call(*arguments).tap do |http|
        allow(http).to receive(:start).and_yield
        allow(http).to receive(:request, &handler)
      end
    end
  end

  def dispatch(request)
    expect(request["Authorization"]).to eq(admin_authorization)
    public_send(request.method.downcase, request.path, params: request.body, headers: request.each_capitalized.to_h)
    answer = instance_double(Net::HTTPResponse, code: response.status.to_s, body: response.body)
    perform_enqueued_jobs(only: UploadCheckJob)
    answer
  end

  it "uploads a native PNG unchanged and resumes after a successful PUT loses its response" do
    bytes = png(width: 256, height: 240)
    part_size = bytes.bytesize - 28
    stub_const("Upload::PART_BYTES", part_size)
    sequence = []
    fake_http do |request|
      name = JSON.parse(request.body).dig("params", "name") if request.method == "POST"
      sequence << (name || request.method)
      answer = dispatch(request)
      if request.method == "PUT"
        expect(request["Content-Digest"]).to eq(content_digest(request.body))
        if sequence.size == 2
          expect(answer.code).to eq("200")
          raise EOFError
        end
        expect(request["Content-Range"]).to eq("bytes #{part_size}-#{bytes.bytesize - 1}/#{bytes.bytesize}")
      end
      answer
    end

    Dir.mktmpdir do |folder|
      path = File.join(folder, "title.png")
      File.binwrite(path, bytes)
      id, state = MediaUpload.run([ "screenshot", path ])
      expect(state).to eq("confirmed")
      upload = Upload.find_by!(public_id: id)
      expect(upload.uploader).to eq(admin_username)
      expect(UploadStorageService.read(upload: upload, name: "screenshot.png")).to eq(bytes)
      expect(sequence).to eq(%w[request_upload PUT GET PUT confirm_upload confirm_upload])
    end
  end

  { "2:3 poster PNG" => [ "screenshot.png", -> { png(width: 1280, height: 1920) } ],
    "landscape JPEG" => [ "screenshot.jpg", -> { jpeg(width: 1584, height: 672) } ] }.each do |artwork, (name, image)|
    it "uploads a 4K #{artwork} unchanged through confirmation" do
      bytes = instance_exec(&image)
      fake_http { |request| dispatch(request) }

      Dir.mktmpdir do |folder|
        path = File.join(folder, "artwork")
        File.binwrite(path, bytes)
        id, state = MediaUpload.run([ "screenshot", path ])

        expect(state).to eq("confirmed")
        upload = Upload.find_by!(public_id: id)
        expect(UploadStorageService.read(upload: upload, name: name)).to eq(bytes)
      end
    end
  end

  [ [ 160, 228 ], [ 160, 268 ], [ 320, 223 ], [ 512, 448 ], [ 640, 480 ] ].each do |width, height|
    it "stages a native #{width}×#{height} screenshot unchanged through confirmation" do
      bytes = png(width: width, height: height)
      fake_http { |request| dispatch(request) }

      Dir.mktmpdir do |folder|
        path = File.join(folder, "native.png")
        File.binwrite(path, bytes)
        id, state = MediaUpload.run([ "screenshot", path ])

        expect(state).to eq("confirmed")
        upload = Upload.find_by!(public_id: id)
        expect(UploadStorageService.read(upload: upload, name: "screenshot.png")).to eq(bytes)
      end
    end
  end

  it "stages a recording.json unchanged through confirmation" do
    bytes = JSON.generate(recording_source)
    fake_http { |request| dispatch(request) }

    Dir.mktmpdir do |folder|
      path = File.join(folder, "run.json")
      File.write(path, bytes)
      id, state = MediaUpload.run([ "recording", path ])

      expect(state).to eq("confirmed")
      expect(Upload.find_by!(public_id: id)).to have_attributes(kind: "recording", uploader: admin_username)
    end
  end

  def stub_video_tools(encoders: " V....D libsvtav1 AV1\n A....D libopus Opus\n", duration: "2.500000\n")
    ffmpeg = "/opt/homebrew/bin/ffmpeg"
    ffprobe = "/opt/homebrew/bin/ffprobe"
    allow(MediaUpload).to receive(:ffmpeg_path).and_return(ffmpeg)
    allow(IO).to receive(:popen).and_call_original
    allow(IO).to receive(:popen).with(MediaUpload::FFMPEG_ENV, [ ffmpeg, "-hide_banner", "-encoders" ], err: File::NULL).and_return(encoders)
    allow(IO).to receive(:popen).with(MediaUpload::FFMPEG_ENV, [ ffprobe, "-v", "error", "-protocol_whitelist", "file", "-show_entries",
      "format=duration", "-of", "default=noprint_wrappers=1:nokey=1", end_with("/recording.mp4") ], err: File::NULL).and_return(duration)
    allow(Process).to receive(:last_status).and_return(instance_double(Process::Status, success?: true))
  end

  it "sends WebVTT and an AV1 + Opus WebM file cut at each chapter start" do
    stub_video_tools
    cuts = []
    allow(MediaUpload).to receive(:system) do |environment, _ffmpeg, *args, chdir:, **|
      expect(environment).to include("ARCADARY_CATALOG_AUTHORIZATION" => nil)
      expect(args).to include("libsvtav1", "libopus", "40", "6", "64k", "yuv420p", "keyint=10s")
      offset = args.fetch(args.index("-ss") + 1)
      length = args[args.index("-t") + 1] if args.include?("-t")
      cuts << [ args.last, offset, length ]
      File.binwrite(File.join(chdir, args.last), webm_bytes)
      true
    end
    fake_http { |request| dispatch(request) }

    Dir.mktmpdir do |folder|
      recording = File.join(folder, "recording.mp4")
      chapters = File.join(folder, "chapters.txt")
      File.binwrite(recording, "")
      File.write(chapters, "0 | Start\n1.25 | Next room\n")
      id, state = MediaUpload.run([ "video", recording, "--chapters", chapters ])
      expect(state).to eq("confirmed")
      upload = Upload.find_by!(public_id: id)
      expect(cuts).to eq([ [ "chapter-001.webm", "00:00:00.000", "00:00:01.250" ], [ "chapter-002.webm", "00:00:01.250", nil ] ])
      expect(upload.files.pluck(:name, :content_type)).to contain_exactly(
        [ "chapters.vtt", "text/vtt" ], [ "chapter-001.webm", "video/webm" ], [ "chapter-002.webm", "video/webm" ])
      expect(UploadStorageService.read(upload: upload, name: "chapters.vtt")).to eq(<<~VTT)
        WEBVTT

        00:00:00.000 --> 00:00:01.250
        Start

        00:00:01.250 --> 00:00:02.500
        Next room
      VTT
    end
  end

  it "names the missing encoder before encoding the recording" do
    stub_video_tools(encoders: " A....D libopus Opus\n")
    expect(MediaUpload).not_to receive(:system)

    expect { MediaUpload.package(path: "recording.mp4", chapters: "chapters.txt", folder: ".") }
      .to raise_error(MediaUpload::Error, "ffmpeg is missing required encoders: libsvtav1.")
  end

  it "rejects a chapter that starts at the recording duration before encoding" do
    stub_video_tools
    expect(MediaUpload).not_to receive(:system)

    Dir.mktmpdir do |folder|
      chapters = File.join(folder, "chapters.txt")
      File.write(chapters, "0 | Start\n2.5 | Too late\n")
      expect { MediaUpload.package(path: "recording.mp4", chapters: chapters, folder: folder) }
        .to raise_error(MediaUpload::Error, "Chapter starts must increase and fall within the recording.")
    end
  end
end
