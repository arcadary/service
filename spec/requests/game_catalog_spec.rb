require "swagger_helper"
require_relative "../support/log_helpers"
require_relative "../support/recording_helpers"
require_relative "../support/screenshot_helpers"

RSpec.describe "Public game catalog", type: :request do
  include LogHelpers
  include RecordingHelpers
  include ScreenshotHelpers
  include ActiveSupport::Testing::TimeHelpers

  let(:file) { create(:catalog_file) }
  let(:game) { file.release.game }

  def self.openapi(schema)
    schema.to_h do |key, value|
      converted = case value
      when Hash then openapi(value)
      when Array then value.map { |item| item.is_a?(Hash) ? openapi(item) : item }
      else value
      end
      [ key, converted ]
    end.tap do |result|
      if result[:type].is_a?(Array)
        result[:type] = result[:type].first
        result[:nullable] = true
      end
    end
  end

  error = ->(code) { CatalogDocumentSchema.object(error: { type: "string", enum: [ code ] }) }
  cache = ->(seconds) { { type: :string, enum: [ "public, max-age=0, s-maxage=#{seconds}" ] } }

  path "/v1/files/{sha1}.json" do
    get "Find the game and release metadata for a file" do
      produces "application/json"
      parameter name: :sha1, in: :path, schema: CatalogDocumentSchema::SHA1, required: true
      let(:sha1) { file.sha1 }

      response "200", "known file" do
        schema openapi(CatalogDocumentSchema::LOOKUP)
        header "Cache-Control", schema: cache.call(604800)
        run_test! do
          expect(response.parsed_body).to eq("sha1" => file.sha1, "status" => "verified", "game_id" => game.public_id,
            "system" => "nes", "region" => "USA", "revision" => nil)
          expect(response.headers["Cache-Control"].split(", ").sort).to eq(%w[max-age=0 public s-maxage=604800])
          expect(response.headers["Cache-Tag"]).to eq("game-#{game.public_id}")
          expect(response.headers["Set-Cookie"]).to be_nil
        end
      end

      response "404", "unknown checksum" do
        let(:sha1) { "0" * 40 }
        schema error.call("not_found")
        header "Cache-Control", schema: cache.call(3600)
        run_test! do
          expect(response.headers["Cache-Control"]).to match(/s-maxage=3600/)
          expect(response.headers["Cache-Tag"]).to be_nil
        end
      end

      response "400", "invalid checksum" do
        let(:sha1) { "bad" }
        schema error.call("invalid_sha1")
        run_test! { expect(response.headers["Cache-Control"]).to eq("no-store") }
      end
    end
  end

  path "/v1/games/{public_id}.json" do
    get "Read the game page" do
      produces "application/json"
      parameter name: :public_id, in: :path, schema: { type: :string }, required: true
      parameter name: :"If-None-Match", in: :header, schema: { type: :string }, required: false
      let(:public_id) { game.public_id }

      response "200", "game page" do
        let(:controls) { [ { "button" => "dpad", "action" => "Move", "detail" => "Press left or right to move." } ] }

        before do
          file.release.update!(year: 1990)
          create(:release, game: game, year: 1988, preferred: true, machine_status: "works", controls: controls)
          amiga = create(:release, game: game, system: "amiga", kickstart: "a500-1.3", disk_count: 2, amiga_drive_count: 2)
          create(:catalog_file, release: amiga, disk_number: 1)
          create(:catalog_file, release: amiga, disk_number: 2)
          create(:catalog_file, release: create(:release, game: game, system: "arcade", mame_shortname: "orbitq"))
          game.update!(preferred_system: "nes")
          published_recording(file: file)
          upload_screenshot(release: file.release, kind: "poster", bytes: png(width: 2, height: 3))
          upload_screenshot(release: file.release, kind: "landscape", bytes: png(width: 16, height: 9))
        end
        schema openapi(CatalogDocumentSchema::GAME)
        header "Cache-Control", schema: cache.call(86400)
        header "ETag", schema: { type: :string }
        header "Last-Modified", schema: { type: :string }
        run_test! do
          expect(response.parsed_body).to include("year" => 1988, "preferred_system" => "nes", "cover_picture" => include("system" => nil, "kind" => "poster"), "controls" => [])
          expect(response.parsed_body.dig("releases", 1, "verification", "steam_machine", "status")).to eq("works")
          expect(response.parsed_body.fetch("releases").pluck("preferred")).to eq([ false, true, false, false ])
          expect(response.parsed_body.fetch("releases").pluck("controls")).to eq([ nil, controls, nil, nil ])
          expect(response.parsed_body.fetch("releases").pluck("input_overrides")).to eq([ {}, {}, {}, {} ])
          expect(response.parsed_body.fetch("releases").pluck("kickstart")).to eq([ nil, nil, "a500-1.3", nil ])
          expect(response.parsed_body.fetch("releases").pluck("mame_shortname")).to eq([ nil, nil, nil, "orbitq" ])
          amiga = response.parsed_body.fetch("releases").fetch(2)
          expect(amiga).to include("disk_count" => 2, "amiga_drive_count" => 2)
          expect(amiga.fetch("files").pluck("disk_number")).to eq([ 1, 2 ])
          expect(response.parsed_body.fetch("pictures")).to match([ include("system" => nil, "kind" => "landscape", "position" => 0, "width" => 16, "height" => 9),
            include("system" => nil, "kind" => "poster", "position" => 0, "width" => 2, "height" => 3) ])
          expect(response.parsed_body.fetch("videos").sole).to include("title" => "Full run", "duration" => 3)
          expect(response.parsed_body.fetch("releases").pluck("recordings")).to eq(
            [ [ { "id" => Recording.sole.public_id, "video_id" => Video.sole.public_id } ], [], [], [] ])
          expect(response.headers["ETag"]).to match(/\A"[^"]+"\z/)
          expect(response.headers["Last-Modified"]).to eq(game.reload.updated_at.httpdate)
          expect(response.headers["Cache-Control"].split(", ").sort).to eq(%w[max-age=0 public s-maxage=86400])
          expect(response.headers["Cache-Tag"]).to eq("game-#{public_id}")
          expect(response.headers["Set-Cookie"]).to be_nil
        end
      end

      response "304", "conditional request matched" do
        let(:"If-None-Match") do
          get "/v1/games/#{public_id}.json"
          response.headers.fetch("ETag")
        end
        header "Cache-Control", schema: cache.call(86400)
        header "ETag", schema: { type: :string }
        run_test! do
          expect(response.body).to be_empty
          expect(response.headers["Cache-Tag"]).to eq("game-#{public_id}")
        end
      end

      response "404", "unknown game" do
        let(:public_id) { "unknown" }
        schema error.call("not_found")
        run_test!
      end
    end
  end

  path "/v1/recordings/{public_id}.json" do
    get "Read the inputs and picture checkpoints recorded for a video on one release" do
      produces "application/json"
      parameter name: :public_id, in: :path, schema: { type: :string, format: :uuid }, required: true
      parameter name: :"If-None-Match", in: :header, schema: { type: :string }, required: false
      let(:recording) { published_recording(file: file) }
      let(:public_id) { recording.public_id }

      response "200", "recording" do
        schema openapi(CatalogDocumentSchema::RECORDING)
        header "Cache-Control", schema: cache.call(86400)
        header "ETag", schema: { type: :string }
        header "Last-Modified", schema: { type: :string }
        run_test! do
          expect(response.parsed_body).to eq(recording_document.merge("id" => public_id, "video_id" => recording.video.public_id))
          expect(response.body).not_to include("Synthetic Game", admin_username)
          expect(response.headers["ETag"]).to match(/\A"[^"]+"\z/)
          expect(response.headers["Cache-Control"].split(", ").sort).to eq(%w[max-age=0 public s-maxage=86400])
          expect(response.headers["Cache-Tag"]).to eq("game-#{game.public_id}")
          expect(response.headers["Set-Cookie"]).to be_nil
          expect(captured_log { get "/v1/recordings/#{public_id}.json" }).not_to include(public_id)
        end
      end

      response "304", "conditional request matched" do
        let(:"If-None-Match") do
          get "/v1/recordings/#{public_id}.json"
          response.headers.fetch("ETag")
        end
        header "Cache-Control", schema: cache.call(86400)
        header "ETag", schema: { type: :string }
        run_test! { expect(response.body).to be_empty }
      end

      response "404", "unknown recording" do
        let(:public_id) { SecureRandom.uuid }
        schema error.call("not_found")
        run_test! { expect(response.headers["Cache-Control"]).to eq("no-store") }
      end
    end
  end

  path "/v1/video-uploads/{upload_id}.json" do
    get "Find the game for a published video package" do
      produces "application/json"
      parameter name: :upload_id, in: :path, schema: { type: :string, format: :uuid }, required: true
      let(:upload) { confirmed_upload(kind: "video", files: video_package_files) }
      let(:upload_id) { upload.public_id }

      response "200", "published video package" do
        before do
          VideoService.create(upload_id: upload_id, sha1: file.sha1, kind: "playthrough", uploader: upload.uploader, title: "Full run")
        end
        schema openapi(CatalogDocumentSchema.object(game_id: { type: "string" }))
        header "Cache-Control", schema: cache.call(86400)
        run_test! do
          expect(response.parsed_body).to eq("game_id" => game.public_id)
          expect(response.headers["Cache-Tag"]).to eq("game-#{game.public_id}")
          expect(response.headers["Cache-Control"]).to match(/s-maxage=86400/)
        end
      end

      response "404", "unpublished video package" do
        schema error.call("not_found")
        run_test! { expect(response.headers["Cache-Control"]).to eq("no-store") }
      end
    end
  end

  it "attributes sample footage only to its source release without replay input" do
    alternate = create(:release, game: game, system: file.release.system)
    published_recording(file: file)
    Recording.sole.destroy!
    Video.sole.update!(is_sample: true)

    get "/v1/games/#{game.public_id}.json"

    releases = response.parsed_body.fetch("releases").index_by { |release| release.fetch("files").pluck("sha1") }
    expect(releases.fetch([ file.sha1 ])).to include("recorded_video_ids" => [ Video.sole.public_id ], "recordings" => [])
    expect(alternate.files).to be_empty
    expect(releases.fetch([])).to include("recorded_video_ids" => [], "recordings" => [])
  end

  it "refreshes a version-9 game document so cached clients receive alternative titles" do
    path = "/v1/games/#{game.public_id}.json"
    old_etag = RSpec::Mocks.with_temporary_scope do
      stub_const("GameDecorator::DOC_VERSION", 9)
      get path
      response.headers.fetch("ETag")
    end

    get path, headers: { "If-None-Match" => old_etag }

    expect(response).to have_http_status(:ok)
    expect(response.headers.fetch("ETag")).not_to eq(old_etag)
    expect(response.parsed_body.fetch("titles")).to eq({})
  end

  it "changes the game validator after a file changes, without logging the lookup" do
    get "/v1/games/#{game.public_id}.json"
    old_etag = response.headers.fetch("ETag")
    travel 1.second
    file.update!(status: "unverified")
    expect(captured_log { get "/v1/files/#{file.sha1}.json" }).not_to include(file.sha1)
    get "/v1/games/#{game.public_id}.json", headers: { "If-None-Match" => old_etag }
    expect(response).to have_http_status(:ok)
    expect(response.headers["ETag"]).not_to eq(old_etag)
    expect(response.parsed_body.dig("releases", 0, "files", 0, "status")).to eq("unverified")
  end
end
