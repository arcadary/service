require "rails_helper"
require_relative "../support/screenshot_helpers"
require_relative "../support/video_package_helpers"

RSpec.describe "Admin uploads", type: :request do
  include ScreenshotHelpers
  include VideoPackageHelpers

  let(:headers) { { "Authorization" => admin_authorization } }

  before { stub_admin_credentials }

  it "filters waiting, attached, rejected and expired records" do
    waiting = create_upload(state: "checking", name: "Checking uploader")
    attached = create_upload(state: "used", name: "Attached uploader", expires_at: 1.day.ago)
    rejected = create_upload(state: "rejected", name: "Rejected uploader", reason: "invalid_png")
    expired = create_upload(state: "confirmed", name: "Expired uploader", expires_at: 1.day.ago)

    { waiting: waiting, attached: attached, rejected: rejected, expired: expired }.each do |state, selected|
      get admin_uploads_path, params: { state: state }, headers: headers
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(selected.public_id)
      expect(response.body).not_to include(*([ waiting, attached, rejected, expired ] - [ selected ]).map(&:public_id))
    end

    get admin_uploads_path, params: { state: "rejected", query: "Rejected uploader" }, headers: headers
    expect(response.body).to include("Invalid png", rejected.public_id)
  end

  it "previews a checked screenshot privately and attaches it with a licence" do
    release = create(:release)
    upload = confirmed_screenshot
    preview = admin_upload_preview_path(upload.public_id)
    attach = admin_attach_upload_path(upload.public_id)

    get preview
    expect(response).to have_http_status(:unauthorized)
    get preview, headers: headers
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("image/png")
    expect(response.headers["Cache-Control"]).to eq("no-store")

    get attach, params: { game: release.game.public_id }, headers: headers
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Attach to a game", release.dat_name)

    post attach, params: { release_id: release.id, kind: "title" }, headers: headers
    expect(response).to have_http_status(:unprocessable_content)
    expect(upload.reload.state).to eq("confirmed")

    post attach, params: { release_id: release.id, kind: "title", licence: "CC BY 4.0" }, headers: headers
    expect(response).to redirect_to(admin_game_path(release.game.public_id, anchor: "pictures"))
    expect(response.headers["Cache-Control"]).to eq("no-store")
    picture = release.game.reload.cover
    expect(picture).to have_attributes(upload_id: upload.id, licence: "CC BY 4.0", kind: "title")
    expect(upload.reload.state).to eq("used")
  end

  it "uses only a checked video and positions it on the recorded file's game" do
    file = create(:catalog_file)
    files = video_package_files
    first = confirmed_upload(kind: "video", files: files)
    VideoService.create(upload_id: first.public_id, sha1: file.sha1, kind: "playthrough", uploader: first.uploader, title: "Existing")
    video_upload = confirmed_upload(kind: "video", files: files)
    path = admin_attach_upload_path(video_upload.public_id)

    get path, headers: headers
    expect(response.body).to include("Recorded from SHA-1", file.sha1, "Gameplay sample", "Full playthrough")

    post path, params: { sha1: file.sha1, title: "First to play", position: "-1" }, headers: headers
    expect(response).to have_http_status(:unprocessable_content)
    expect(video_upload.reload.state).to eq("confirmed")

    post path, params: { sha1: file.sha1, title: "First to play", position: "0", is_sample: "true" }, headers: headers
    expect(response).to redirect_to(admin_game_path(file.release.game.public_id, anchor: "videos"))
    expect(file.release.game.videos.pluck(:title, :position, :is_sample)).to eq([ [ "First to play", 0, true ], [ "Existing", 1, false ] ])

    post path, params: { sha1: file.sha1, title: "Duplicate" }, headers: headers
    expect(response).to have_http_status(:conflict)
  end

  it "refuses to attach a checked upload owned by a different login" do
    release = create(:release)
    upload = confirmed_screenshot(uploader: "other-admin")

    post admin_attach_upload_path(upload.public_id),
      params: { release_id: release.id, kind: "title", licence: "CC BY 4.0", uploader: upload.uploader }, headers: headers
    expect(response).to have_http_status(:conflict)
    expect(upload.reload.state).to eq("confirmed")
    expect(release.pictures).to be_empty
  end

  it "attaches a screenshot and a video to the Atari 2600 release of a game with three systems" do
    game = create(:game)
    create(:release, game: game)
    create(:release, game: game, system: "atari7800")
    release = create(:release, game: game, system: "atari2600")
    file = create(:catalog_file, release: release)
    screenshot = confirmed_screenshot(bytes: png(width: 160, height: 268))
    video = confirmed_upload(kind: "video", files: video_package_files)

    get admin_attach_upload_path(screenshot.public_id), headers: headers
    expect(response.body).to include("Atari 2600 · #{release.dat_name}")

    post admin_attach_upload_path(screenshot.public_id),
      params: { release_id: release.id, kind: "title", licence: "CC BY 4.0" }, headers: headers
    expect(response).to redirect_to(admin_game_path(game.public_id, anchor: "pictures"))
    expect(game.pictures.sole).to have_attributes(system: "atari2600", release: release, width: 160, height: 268)

    post admin_attach_upload_path(video.public_id), params: { sha1: file.sha1, title: "Atari playthrough" }, headers: headers
    expect(response).to redirect_to(admin_game_path(game.public_id, anchor: "videos"))
    expect(game.videos.sole).to have_attributes(system: "atari2600", file: file)
  end

  it "attaches a poster to a game without releases and replaces its current poster" do
    game = create(:game)
    old, new = [ png(width: 4, height: 6, pixel: "\xff\0\0\xff".b), png(width: 4, height: 6) ].map { |bytes| confirmed_screenshot(bytes: bytes) }
    input = { game_id: game.public_id, kind: "poster", licence: "CC BY 4.0" }

    get admin_attach_upload_path(old.public_id), headers: headers
    expect(Nokogiri::HTML(response.body).css("#attach-artwork-game option").pluck("value")).to include(game.public_id)
    post admin_attach_upload_path(old.public_id), params: input.except(:game_id), headers: headers
    expect(response).to have_http_status(:unprocessable_content)
    expect(old.reload.state).to eq("confirmed")

    post admin_attach_upload_path(old.public_id), params: input, headers: headers
    replaced = game.pictures.sole
    post admin_attach_upload_path(new.public_id), params: input, headers: headers
    expect(response).to redirect_to(admin_game_path(game.public_id, anchor: "pictures"))
    expect(game.reload.cover).to have_attributes(upload: new, system: nil, release: nil)
    expect(game.pictures.count).to eq(1)
    perform_enqueued_jobs(only: PictureCleanupJob)
    expect(StorageConfigurationService.media_service.exist?(replaced.storage_key)).to be(false)

    get admin_game_path(game.public_id, tab: "pictures"), headers: headers
    expect(response.body).to include("All systems · Poster")
  end

  it "attaches SNES media to the source release's system" do
    game = create(:game)
    create(:release, game: game)
    release = create(:release, game: game, system: "snes")
    file = create(:catalog_file, release: release)
    screenshot = confirmed_screenshot(bytes: png(width: 512, height: 448))
    video = confirmed_upload(kind: "video", files: video_package_files)

    get admin_attach_upload_path(screenshot.public_id), headers: headers
    expect(response.body).to include("SNES · #{release.dat_name}")

    post admin_attach_upload_path(screenshot.public_id),
      params: { release_id: release.id, kind: "title", licence: "CC BY 4.0" }, headers: headers
    expect(response).to redirect_to(admin_game_path(game.public_id, anchor: "pictures"))
    expect(game.pictures.sole).to have_attributes(system: "snes", release: release, width: 512, height: 448)

    post admin_attach_upload_path(video.public_id), params: { sha1: file.sha1, title: "SNES playthrough" }, headers: headers
    expect(response).to redirect_to(admin_game_path(game.public_id, anchor: "videos"))
    expect(game.videos.sole).to have_attributes(system: "snes", file: file)
  end

  it "keeps a confirmed screenshot when its pixels already belong to another system on the game" do
    nes = create(:release)
    atari = create(:release, game: nes.game, system: "atari7800")
    original = upload_screenshot(release: nes)
    upload = confirmed_screenshot

    post admin_attach_upload_path(upload.public_id),
      params: { release_id: atari.id, kind: "gameplay", licence: "CC BY 4.0" }, headers: headers
    expect(response).to have_http_status(:unprocessable_content)
    expect(upload.reload.state).to eq("confirmed")
    expect(atari.game.pictures.sole).to eq(original)
  end

  it "refuses to attach a confirmed video whose chapter file no longer has the WebM header" do
    file = create(:catalog_file)
    files = video_package_files
    upload = confirmed_upload(kind: "video", files: files)
    UploadStorageService.path(upload: upload, name: "chapter-002.webm").binwrite("not WebM")

    post admin_attach_upload_path(upload.public_id), params: { sha1: file.sha1, title: "Run" }, headers: headers
    expect(response).to have_http_status(:unprocessable_content)
    expect(upload.reload.state).to eq("confirmed")
    expect(file.release.game.videos).to be_empty
  end

  def create_upload(state:, name:, expires_at: 1.hour.from_now, reason: nil)
    Upload.create!(kind: "screenshot", uploader: name, state: state, expires_at: expires_at, rejection_reason: reason)
  end
end
