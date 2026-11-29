require "rails_helper"
require_relative "../support/screenshot_helpers"
require_relative "../support/video_hls_helpers"

load Rails.root.join("bin/media-upload")

RSpec.describe "Local media upload helper", type: :request do
  include ActiveJob::TestHelper
  include ScreenshotHelpers
  include VideoHlsHelpers

  before do
    host! "localhost"
    stub_admin_credentials
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with("ARCADARY_CATALOG_BASE_URL", MediaUpload::ORIGIN).and_return("http://localhost")
    allow(ENV).to receive(:fetch).with("ARCADARY_CATALOG_AUTHORIZATION", "").and_return(admin_authorization)
    allow(ENV).to receive(:fetch).with("ARCADARY_CATALOG_UPLOADER", "").and_return("Uploader")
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
      expect(UploadStorageService.read(upload: upload, name: "screenshot.png")).to eq(bytes)
      expect(sequence).to eq(%w[request_upload PUT GET PUT confirm_upload confirm_upload])
    end
  end

  it "sends the packaged HLS files and converts chapter starts to WebVTT" do
    files = hls_fmp4_files(parts: [ { name: "segment00000.m4s", init: "init.mp4" } ])
    allow(MediaUpload).to receive(:system) do |*_, chdir:, **|
      files.each { |name, bytes| File.binwrite(File.join(chdir, name), bytes) }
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
      expect(upload.files.map(&:name)).to contain_exactly(*files.keys, "chapters.vtt")
      expect(UploadStorageService.read(upload: upload, name: "chapters.vtt")).to eq(<<~VTT)
        WEBVTT

        00:00:00.000 --> 00:00:01.250
        Start

        00:00:01.250 --> 00:00:02.500
        Next room
      VTT
    end
  end
end
