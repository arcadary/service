require "swagger_helper"
require_relative "../support/log_helpers"
require_relative "../support/screenshot_helpers"

RSpec.describe "Uploads", type: :request do
  include LogHelpers
  include ScreenshotHelpers
  include ActiveSupport::Testing::TimeHelpers

  let(:Authorization) { admin_authorization }
  let(:upload) { UploadService.create(kind: "screenshot", uploader: "Uploader") }
  let(:upload_id) { upload.public_id }
  let(:file) { png }
  let(:"Content-Digest") { content_digest(file) }

  before { stub_admin_credentials }

  def put_file(name: "screenshot.png", bytes: png, content_type: "image/png", digest: content_digest(bytes), id: upload_id)
    put_upload_file("/v1/uploads/#{id}/files/#{name}", bytes: bytes, content_type: content_type, digest: digest)
  end

  error_schema = ->(codes) { { type: :object, required: [ "error" ], additionalProperties: false, properties: { error: { type: :string, enum: codes } } } }

  path "/v1/uploads/{upload_id}/files/{name}" do
    put "Store one file of an upload" do
      consumes "image/png", "application/vnd.apple.mpegurl", "video/mp2t", "video/mp4", "text/vtt", "video/ogg"
      produces "application/json"
      security [ private_service_basic: [] ]
      description "Stores one file, exactly as sent, on the service host's own disk until the upload is confirmed, used or expires 24 hours after request_upload. The upload_id comes from the MCP tool request_upload, whose limits apply; name is the file's package-relative path. Send the file's Content-Type and its SHA-256 in Content-Digest (sha-256=:BASE64:). A file over limits.part_bytes goes in parts with Content-Range, as https://github.com/arcadary/service/blob/main/README.md#large-files-in-parts describes. Sending a complete file again whole with the same digest changes nothing."
      parameter name: :upload_id, in: :path, required: true, schema: { type: :string }
      parameter name: :name, in: :path, required: true, schema: { type: :string }
      parameter name: :"Content-Digest", in: :header, required: true, schema: { type: :string, pattern: "^sha-256=:[A-Za-z0-9+/]{43}=:$" }
      parameter name: :"Content-Range", in: :header, required: false, schema: { type: :string, pattern: "^bytes [0-9]+-[0-9]+/[0-9]+$" },
        description: "Only for a file sent in parts: this part's first and last byte and the whole file's size."
      parameter name: :file, in: :body, required: true, schema: { type: :string, format: :binary }
      let(:name) { "screenshot.png" }

      response "200", "file or part stored, or the same file sent again" do
        schema "$ref" => "#/components/schemas/UploadFile"
        header "Cache-Control", schema: { type: :string, enum: [ "no-store" ] }
        run_test! do
          expect(response.parsed_body).to eq("name" => "screenshot.png", "size" => file.bytesize, "received" => file.bytesize, "complete" => true,
            "sha256" => Digest::SHA256.hexdigest(file))
        end
      end

      {
        "400" => [ "interrupted read", %w[interrupted_transfer] ],
        "401" => [ "authentication failed", %w[unauthorized] ],
        "404" => [ "unknown upload", %w[not_found] ],
        "409" => [ "upload no longer takes files, the name holds a different file, or a part does not start at the received bytes or races another PUT of the file", %w[upload_conflict] ],
        "410" => [ "the 24-hour lease ran out", %w[upload_expired] ],
        "413" => [ "a file, a part or the upload exceeds its cap", %w[upload_too_large] ],
        "422" => [ "digest, size, name, type, Content-Range or file check failed", %w[upload_rejected] ],
        "503" => [ "storage unavailable", %w[storage_unavailable] ],
        "507" => [ "stored uploads already total 10 GB", %w[uploads_full] ]
      }.each do |status, (summary, codes)|
        response status, summary do
          schema error_schema.call(codes)
          header "Cache-Control", schema: { type: :string, enum: [ "no-store" ] }
          let(:Authorization) { "Basic wrong" } if status == "401"
          let(:upload_id) { "unknown" } if status == "404"
          let(:"Content-Digest") { content_digest("other") } if status == "422"
          before { put_file && UploadService.confirm(upload_id: upload_id, uploader: "Uploader") } if status == "409"
          before { upload && travel(25.hours) } if status == "410"
          let(:file) { png(chunks: [ png_chunk("tEXt", "a" * 1.megabyte) ]) } if status == "413"
          before { stub_const("Upload::QUOTA_BYTES", 10) } if status == "507"
          before { allow(UploadStorageService).to receive(:lock).and_raise(Upload::StorageUnavailable) } if status == "503"
          before { allow(UploadService).to receive(:receive).and_raise(Upload::InterruptedTransfer) } if status == "400"
          run_test!
        end
      end
    end
  end

  path "/v1/uploads/{upload_id}.json" do
    get "An upload's state and files" do
      produces "application/json"
      security [ private_service_basic: [] ]
      description "Lists every file with its size, the bytes received so far, whether it is complete and, once complete, its SHA-256, so an interrupted upload resumes by sending what is missing. States: open, checking (confirm_upload is checking it in the background), confirmed, rejected (with rejection_reason) and used."
      parameter name: :upload_id, in: :path, required: true, schema: { type: :string }

      response "200", "upload" do
        schema "$ref" => "#/components/schemas/Upload"
        header "Cache-Control", schema: { type: :string, enum: [ "no-store" ] }
        before { put_file }
        run_test! do
          expect(response.parsed_body).to include("state" => "open", "files" => [ include("name" => "screenshot.png") ])
        end
      end

      response "404", "unknown upload" do
        schema error_schema.call(%w[not_found])
        let(:upload_id) { "unknown" }
        run_test!
      end

      response "410", "expired upload" do
        schema error_schema.call(%w[upload_expired])
        before { upload && travel(25.hours) }
        run_test!
      end
    end
  end

  it "accepts the same file again, keeps nested video paths and refuses a different file under a stored name" do
    put_file
    put_file
    expect(response).to have_http_status(:ok)
    put_file(bytes: png(pixel: "\xff\0\0\xff".b))
    expect(response).to have_http_status(:conflict)
    video = UploadService.create(kind: "video", uploader: "Uploader")
    put_file(id: video.public_id, name: "low/index.m3u8", bytes: "#EXTM3U\n", content_type: "application/vnd.apple.mpegurl")
    expect(response.parsed_body.fetch("name")).to eq("low/index.m3u8")
    expect(UploadStorageService.read(upload: video, name: "low/index.m3u8")).to eq("#EXTM3U\n")
  end

  it "rejects files of the wrong type for the upload, malformed names and missing digests before storing anything" do
    put_file(content_type: "video/mp2t")
    expect(response).to have_http_status(:unprocessable_content)
    put_file(bytes: "not a PNG")
    expect(response).to have_http_status(:unprocessable_content)
    put_file(name: "a%3Ab.png")
    expect(response).to have_http_status(:unprocessable_content)
    put_file(digest: "")
    expect(response).to have_http_status(:unprocessable_content)
    expect(upload.files.reload).to be_empty
  end

  it "accepts Ogg chapter bytes for a video upload and rejects a file without the Ogg header" do
    video = UploadService.create(kind: "video", uploader: "Uploader")
    put_file(id: video.public_id, name: "chapter-001.ogv", bytes: "not Ogg", content_type: "video/ogg")
    expect(response).to have_http_status(:unprocessable_content)

    bytes = "OggSsynthetic chapter"
    put_file(id: video.public_id, name: "chapter-001.ogv", bytes: bytes, content_type: "video/ogg")
    expect(response).to have_http_status(:ok)
    expect(UploadStorageService.read(upload: video, name: "chapter-001.ogv")).to eq(bytes)
  end

  it "keeps a second screenshot file out of a screenshot upload" do
    put_file
    put_file(name: "second.png", bytes: png(pixel: "\xff\0\0\xff".b))
    expect(response).to have_http_status(:content_too_large)
  end

  it "requires credentials before reading the body and keeps uploads out of the logs" do
    path = "/v1/uploads/#{upload_id}/files/screenshot.png"
    log = captured_log do
      expect(UploadService).not_to receive(:receive)
      put path, params: png, headers: { "CONTENT_TYPE" => "image/png" }
      expect(response).to have_http_status(:unauthorized)
      expect(response.headers["Cache-Control"]).to eq("no-store")
    end
    expect(log).not_to include(upload_id)
  end

  describe "a file in parts" do
    let(:video) { UploadService.create(kind: "video", uploader: "Uploader") }
    let(:segment) { ("\x47".b + "\0".b * 187) * 6 }

    def put_part(range, bytes: segment, name: "media.ts", content_type: "video/mp2t", total: bytes.bytesize, body: bytes[range],
      digest: content_digest(bytes[range]))
      put_upload_file("/v1/uploads/#{video.public_id}/files/#{name}", bytes: body, content_type: content_type, digest: digest,
        headers: { "Content-Range" => "bytes #{range.begin}-#{range.end}/#{total}" })
    end

    def listed
      get "/v1/uploads/#{video.public_id}.json", headers: { "Authorization" => admin_authorization }
      response.parsed_body.fetch("files")
    end

    it "assembles the parts in order and lists the file's progress until its last byte arrives" do
      put_part(0..375)
      progress = { "name" => "media.ts", "size" => 1128, "received" => 376, "complete" => false, "sha256" => nil }
      expect(response.parsed_body).to eq(progress)
      expect(listed).to eq([ progress ])
      put_part(376..751)
      put_part(752..1127)
      expect(response.parsed_body).to include("received" => 1128, "complete" => true, "sha256" => Digest::SHA256.hexdigest(segment))
      expect(UploadStorageService.read(upload: video, name: "media.ts")).to eq(segment)
    end

    it "resumes from the received bytes after a part was cut off or a restart left bytes behind" do
      put_part(0..375)
      cut = StringIO.new(segment[376..751])
      allow(cut).to receive(:read).and_wrap_original { |read, length, buffer| cut.pos.zero? ? read.call(100, buffer) : raise(Errno::ECONNRESET) }
      put_part(376..751, body: cut)
      expect(response.parsed_body).to eq("error" => "interrupted_transfer")
      expect(listed.sole).to include("received" => 376, "complete" => false)
      UploadStorageService.path(upload: video, name: "media.ts").open("ab") { |file| file.write("left behind") }

      put_part(376..751)
      put_part(752..1127)
      expect(response.parsed_body).to include("complete" => true, "sha256" => Digest::SHA256.hexdigest(segment))
      expect(UploadStorageService.read(upload: video, name: "media.ts")).to eq(segment)
    end

    it "refuses a part that skips ahead, changes the total or races another, and a whole file over an incomplete one" do
      put_part(0..375)
      [ -> { put_part(752..1127) }, -> { put_part(376..751, total: 2000) },
        -> { put_upload_file("/v1/uploads/#{video.public_id}/files/media.ts", bytes: segment, content_type: "video/mp2t") },
        -> { UploadStorageService.lock(upload: video, name: "media.ts") { put_part(376..751) } } ].each do |request|
        request.call
        expect(response.parsed_body).to eq("error" => "upload_conflict")
      end
      expect(listed.sole).to include("received" => 376)
    end

    it "refuses a part when the stored file is shorter than the bytes it claims" do
      put_part(0..375)
      UploadStorageService.path(upload: video, name: "media.ts").truncate(100)
      put_part(376..751)
      expect(response.parsed_body).to eq("error" => "storage_unavailable")
    end

    it "keeps each content type within its own cap and each body within the part size" do
      put_part(0..375, total: 8.megabytes + 1)
      expect(response.parsed_body).to eq("error" => "upload_too_large")
      playlist = "#EXTM3U\n".ljust(16, "#")
      put_part(0..15, bytes: playlist, name: "index.m3u8", content_type: "application/vnd.apple.mpegurl", total: 1.megabyte + 1)
      expect(response.parsed_body).to eq("error" => "upload_too_large")
      stub_const("Upload::PART_BYTES", 188)
      put_upload_file("/v1/uploads/#{video.public_id}/files/media.ts", bytes: segment, content_type: "video/mp2t")
      expect(response.parsed_body).to eq("error" => "upload_too_large")
      put_part(0..187)
      expect(response.parsed_body).to include("received" => 188)
    end

    it "refuses a malformed range, a part whose digest does not match and a first part that is not its type" do
      put_part(0..375, total: 300)
      expect(response.parsed_body).to eq("error" => "upload_rejected")
      put_part(0..7)
      expect(response.parsed_body).to eq("error" => "upload_rejected")
      put_part(0..375)
      put_part(376..1127, digest: content_digest("other"))
      expect(response.parsed_body).to eq("error" => "upload_rejected")
      expect(listed.sole).to include("received" => 376)

      put_part(0..187, bytes: "not a transport stream".b.ljust(376, "!"), name: "text.ts")
      expect(response.parsed_body).to eq("error" => "upload_rejected")
      expect(listed.map { |file| file.fetch("name") }).to eq([ "media.ts" ])
    end

    it "tells the client the part size and refuses to confirm until every file is complete" do
      host! "localhost"
      expect {
        expect(mcp_tool(name: "request_upload", type: "screenshot", uploader: "Forged uploader")).to eq("code" => "invalid_input")
      }.not_to change(Upload, :count)
      requested = mcp_tool(name: "request_upload", type: "screenshot")
      expect(requested.fetch("limits")).to include("part_bytes" => 32.megabytes)
      upload_id = requested.fetch("upload_id")
      expect(requested.fetch("uploader")).to eq(admin_username)
      expect(UploadService.find_by(upload_id: upload_id).uploader).to eq(admin_username)
      path = "/v1/uploads/#{upload_id}/files/title.png"
      [ 0..39, 40..(png.bytesize - 1) ].each_with_index do |range, index|
        put_upload_file(path, bytes: png[range], content_type: "image/png", headers: { "Content-Range" => "bytes #{range.begin}-#{range.end}/#{png.bytesize}" })
        expect(mcp_tool(name: "confirm_upload", upload_id: upload_id)).to eq("code" => "upload_incomplete") if index.zero?
      end
      expect(mcp_tool(name: "confirm_upload", upload_id: upload_id).fetch("state")).to eq("checking")
    end
  end
end
