require "swagger_helper"
require_relative "../support/screenshot_helpers"

RSpec.describe "Uploads", type: :request do
  include ScreenshotHelpers
  include ActiveSupport::Testing::TimeHelpers

  let(:Authorization) { admin_authorization }
  let(:upload) { UploadService.create(kind: "screenshot") }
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
      consumes "image/png", "application/vnd.apple.mpegurl", "video/mp2t", "text/vtt"
      produces "application/json"
      security [ private_service_basic: [] ]
      description "Stores one file, exactly as sent, on the service host's own disk until the upload is confirmed, used or expires 24 hours after request_upload. The upload_id comes from the MCP tool request_upload, whose limits apply; name is the file's package-relative path. Send the file's Content-Type and its SHA-256 in Content-Digest (sha-256=:BASE64:). A body is at most 32 MiB (limits.part_bytes). A larger file goes in parts, in order: each PUT carries Content-Range: bytes FIRST-LAST/TOTAL, where FIRST is the file's received bytes so far and TOTAL its whole size, and the part's own SHA-256 in Content-Digest. When the last byte arrives the file is complete: its whole SHA-256 is computed and its file type checked. Each file is checked on arrival: digest, size and file type. Sending a complete file again whole with the same digest changes nothing; after an interruption, GET the upload and send each file from its received bytes."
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
        "400" => [ "interrupted read, or a malformed Content-Range or one that does not match the body", %w[interrupted_transfer invalid_range] ],
        "401" => [ "authentication failed", %w[unauthorized] ],
        "404" => [ "unknown upload", %w[not_found] ],
        "409" => [ "upload no longer takes files, the name holds a different file, or a part does not start at the received bytes or races another PUT of the file", %w[upload_conflict] ],
        "410" => [ "the 24-hour lease ran out", %w[upload_expired] ],
        "413" => [ "a file or the upload exceeds its cap, or a body exceeds 32 MiB", %w[upload_too_large part_too_large] ],
        "422" => [ "digest, size, name, type or file check failed", %w[upload_rejected] ],
        "503" => [ "storage unavailable", %w[storage_unavailable] ],
        "507" => [ "stored uploads already total 10 GB", %w[uploads_full] ]
      }.each do |status, (summary, codes)|
        response status, summary do
          schema error_schema.call(codes)
          header "Cache-Control", schema: { type: :string, enum: [ "no-store" ] }
          let(:Authorization) { "Basic wrong" } if status == "401"
          let(:upload_id) { "unknown" } if status == "404"
          let(:"Content-Digest") { content_digest("other") } if status == "422"
          before { put_file && UploadService.confirm(upload_id: upload_id) } if status == "409"
          before { upload && travel(25.hours) } if status == "410"
          let(:file) { png(chunks: [ png_chunk("tEXt", "a" * 1.megabyte) ]) } if status == "413"
          before { stub_const("Upload::QUOTA_BYTES", 10) } if status == "507"
          before { allow(UploadStorageService).to receive(:write).and_raise(Upload::StorageUnavailable) } if status == "503"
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
      description "Lists every file with its size, the bytes received so far and whether it is complete, so an interrupted upload resumes exactly: send each missing file, and each incomplete file from its received bytes. A complete file has its whole SHA-256. States: requested, receiving, checking (confirm_upload is checking it in the background), confirmed, rejected (with rejection_reason) and used."
      parameter name: :upload_id, in: :path, required: true, schema: { type: :string }

      response "200", "upload" do
        schema "$ref" => "#/components/schemas/Upload"
        header "Cache-Control", schema: { type: :string, enum: [ "no-store" ] }
        before { put_file }
        run_test! do
          expect(response.parsed_body).to include("state" => "receiving", "files" => [ include("name" => "screenshot.png") ])
        end
      end

      response "404", "unknown upload" do
        schema error_schema.call(%w[not_found])
        let(:upload_id) { "unknown" }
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
    video = UploadService.create(kind: "video")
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

  it "keeps a second screenshot file out of a screenshot upload" do
    put_file
    put_file(name: "second.png", bytes: png(pixel: "\xff\0\0\xff".b))
    expect(response).to have_http_status(:content_too_large)
  end

  it "requires credentials before reading the body and keeps uploads out of the logs" do
    path = "/v1/uploads/#{upload_id}/files/screenshot.png"
    output = StringIO.new
    capture = ActiveSupport::Logger.new(output)
    Rails.logger.broadcast_to(capture)
    begin
      expect(UploadService).not_to receive(:receive)
      put path, params: png, headers: { "CONTENT_TYPE" => "image/png" }
      expect(response).to have_http_status(:unauthorized)
      expect(response.headers["Cache-Control"]).to eq("no-store")
    ensure
      Rails.logger.stop_broadcasting_to(capture)
    end
    expect(output.string).not_to include(upload_id)
  end

  describe "a file in parts" do
    let(:video) { UploadService.create(kind: "video") }
    let(:segment) { ("\x47".b + "\0".b * 187) * 6 }

    def put_part(range, bytes: segment, name: "media.ts", **options)
      put_upload_part("/v1/uploads/#{video.public_id}/files/#{name}", bytes: bytes, range: range, content_type: "video/mp2t", **options)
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

    it "refuses a part that skips ahead, overlaps, changes the total or races another, and keeps what arrived" do
      put_part(0..375)
      [ -> { put_part(752..1127) }, -> { put_part(0..375) }, -> { put_part(300..751) }, -> { put_part(376..751, total: 2000) },
        -> { put_upload_file("/v1/uploads/#{video.public_id}/files/media.ts", bytes: segment, content_type: "video/mp2t") },
        -> { put_part(376..751, name: "other.ts") } ].each do |request|
        request.call
        expect(response).to have_http_status(:conflict)
        expect(response.parsed_body).to eq("error" => "upload_conflict")
      end
      UploadStorageService.lock(upload: video, name: "media.ts") { put_part(376..751) }
      expect(response).to have_http_status(:conflict)
      expect(listed.sole).to include("received" => 376)
    end

    it "refuses malformed ranges, bodies over the part size and files over the type's size" do
      put_part(0..375, total: 300)
      expect(response.parsed_body).to eq("error" => "invalid_range")
      put_part(0..375, body: segment[0..99])
      expect(response.parsed_body).to eq("error" => "invalid_range")
      put_part(0..375, total: 480.megabytes + 1)
      expect(response.parsed_body).to eq("error" => "upload_too_large")
      stub_const("Upload::PART_BYTES", 188)
      put_part(0..375)
      expect(response).to have_http_status(:content_too_large)
      expect(response.parsed_body).to eq("error" => "part_too_large")
      put_upload_file("/v1/uploads/#{video.public_id}/files/media.ts", bytes: segment, content_type: "video/mp2t")
      expect(response.parsed_body).to eq("error" => "part_too_large")
      expect(listed).to be_empty
    end

    it "keeps a part out when its digest does not match, and drops a completed file that is not its type" do
      put_part(0..375)
      put_part(376..1127, digest: content_digest("other"))
      expect(response).to have_http_status(:unprocessable_content)
      expect(listed.sole).to include("received" => 376)

      text = "not a transport stream".b.ljust(376, "!")
      put_part(0..187, bytes: text, name: "text.ts")
      put_part(188..375, bytes: text, name: "text.ts")
      expect(response.parsed_body).to eq("error" => "upload_rejected")
      expect(listed.map { |file| file.fetch("name") }).to eq([ "media.ts" ])
    end

    it "tells the client the part size and refuses to confirm until every file is complete" do
      host! "localhost"
      requested = mcp_tool(name: "request_upload", type: "screenshot")
      expect(requested.fetch("limits")).to include("part_bytes" => 32.megabytes)
      upload_id = requested.fetch("upload_id")
      path = "/v1/uploads/#{upload_id}/files/title.png"
      put_upload_part(path, bytes: png, range: 0..39, content_type: "image/png")
      expect(mcp_tool(name: "confirm_upload", upload_id: upload_id)).to eq("code" => "upload_incomplete")
      put_upload_part(path, bytes: png, range: 40..(png.bytesize - 1), content_type: "image/png")
      expect(mcp_tool(name: "confirm_upload", upload_id: upload_id).fetch("state")).to eq("checking")
    end
  end
end
