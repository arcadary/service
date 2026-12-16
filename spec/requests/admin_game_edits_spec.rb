require "rails_helper"
require_relative "../support/screenshot_helpers"
require_relative "../support/video_package_helpers"

RSpec.describe "Admin game publishing", type: :request do
  include ActiveJob::TestHelper
  include ScreenshotHelpers
  include VideoPackageHelpers

  let(:headers) { { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("test-admin", "test-password") } }
  let!(:game) { create(:game, title: "Star Quest", about: "Find the stars.") }
  let!(:release) { create(:release, game: game, dat_name: "Star Quest (USA)") }
  let!(:file) { create(:catalog_file, release: release) }

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("VALIDATION_REVIEWER_USERNAME").and_return("test-admin")
    allow(ENV).to receive(:[]).with("VALIDATION_REVIEWER_PASSWORD").and_return("test-password")
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
  end

  def token
    Nokogiri::HTML(response.body).at_css('input[name="review_token"]')["value"]
  end

  def review(draft)
    post admin_review_game_path(game.public_id), params: { version: GameEditorService.version(game: game.reload), draft: draft }, headers: headers
  end

  it "opens a private game editor and handles missing games" do
    get admin_game_path(game.public_id), headers: headers
    expect(response).to have_http_status(:ok)
    expect(response.headers["Cache-Control"]).to eq("no-store")
    expect(response.body).to include("Launcher preview", "Star Quest (USA)")

    get admin_game_path("missing-game"), headers: headers
    expect(response).to have_http_status(:not_found)
    expect(response.body).to include("Game not found")
  end

  it "reviews and publishes facts and release metadata together in one purge batch" do
    allow(Rails.application.config.x).to receive(:cdn_purge).and_return(true)
    review(facts: { about: "Explore a new world." }, releases: { release.id.to_s => { region: "Europe" } })
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(game.about, "Explore a new world.", "/v1/files/#{file.sha1}.json")
    expect(release.reload.region).to eq("USA")
    expect(game.reload.about).to eq("Find the stars.")
    reviewed = token

    expect {
      post admin_publish_game_path(game.public_id), params: { review_token: reviewed }, headers: headers
    }.to have_enqueued_job(CatalogPublishPurgeJob).once
    expect(response).to have_http_status(:see_other)
    expect(game.reload.about).to eq("Explore a new world.")
    expect(release.reload.region).to eq("Europe")
    follow_redirect!(headers: headers)
    expect(response.body).to include("Changes published")
  end

  it "reviews, publishes and clears a shared secondary disk" do
    source = create(:release, game: game, system: "amiga", kickstart: "a500-1.3", disk_count: 2)
    target = create(:release, game: game, system: "amiga", kickstart: "a500-1.3", disk_count: 2)
    disk = create(:catalog_file, release: source, disk_number: 2)
    text = "2 #{disk.sha1}"

    get admin_game_path(game.public_id), headers: headers
    expect(Nokogiri::HTML(response.body).at_css("textarea[name='draft[releases][#{target.id}][shared_disks]']")).to be_present
    review(releases: { target.id.to_s => { shared_disks: text } })
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(text)
    expect(target.shared_disks).to be_empty
    post admin_publish_game_path(game.public_id), params: { review_token: token }, headers: headers
    expect(response).to have_http_status(:see_other)
    expect(target.shared_disks.reload.sole.file).to eq(disk)

    review(releases: { target.id.to_s => { shared_disks: "" } })
    expect(response).to have_http_status(:ok)
    post admin_publish_game_path(game.public_id), params: { review_token: token }, headers: headers
    expect(response).to have_http_status(:see_other)
    expect(target.shared_disks.reload).to be_empty
  end

  it "adds and removes alternative titles and explains an invalid row" do
    review(titles: [ { language: "ja", title: "Hoshi no Tabi" }, { language: "", title: "" } ])
    expect(response.body).to include("ja: Hoshi no Tabi")
    post admin_publish_game_path(game.public_id), params: { review_token: token }, headers: headers
    expect(game.reload.titles).to eq("ja" => "Hoshi no Tabi")

    review(titles: [ { language: "Japanese", title: "Hoshi no Tabi" } ])
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("Titles need a two-letter language code and a title")

    review(titles: [ { language: "ja", title: "" } ])
    post admin_publish_game_path(game.public_id), params: { review_token: token }, headers: headers
    expect(game.reload.titles).to eq({})
  end

  it "offers only supported assignments in the N64 profile editor and publishes them" do
    usa = create(:release, game: game, system: "n64")
    create(:release, game: game, system: "snes")
    get admin_game_path(game.public_id), headers: headers
    form = Nokogiri::HTML(response.body).at_css('input[name="draft[controller_profile][system]"][value="n64"]').ancestors("form").first
    fields = form.css("select")
    expect(fields.map { |field| field["name"] }).to match_array(%w[pad_east pad_north pad_lt pad_rt].map { |key| "draft[controller_profile][bindings][#{key}]" })
    expect(fields.first.css("option").map { |option| option["value"] }).to eq([ "", "a", "b", "z" ])
    text_fields = form.css('input[type="text"][name*="[bindings]"]')
    expect(text_fields.map { |field| [ field["name"], field["maxlength"] ] }).to contain_exactly(
      [ "draft[controller_profile][bindings][pad_sticks_when]", "25" ],
      [ "draft[controller_profile][bindings][pad_swap_x]", "25" ],
      [ "draft[controller_profile][bindings][pad_swap_y]", "25" ],
      [ "draft[controller_profile][bindings][pad_reverse_right_y]", "25" ],
      [ "draft[controller_profile][bindings][pad_left_stick_action]", "24" ],
      [ "draft[controller_profile][bindings][pad_right_stick_action]", "24" ])
    expect(form.css('input[type="checkbox"]').map { |box| box["value"] }).to eq([ usa.id.to_s ])
    bindings = { "pad_north" => "z", "pad_swap_x" => "always", "pad_swap_y" => "000104&01=01",
      "pad_reverse_right_y" => "000105&01=00", "pad_sticks_when" => "000101&ff=04",
      "pad_left_stick_action" => "Move", "pad_right_stick_action" => "Look" }
    review(controller_profile: { system: "n64", name: "Gamepad", release_ids: [ usa.id ], bindings: bindings })
    post admin_publish_game_path(game.public_id), params: { review_token: token }, headers: headers
    expect(response).to have_http_status(:see_other)
    expect(usa.reload.controller_profile.bindings).to eq(bindings)
    get admin_game_path(game.public_id), headers: headers
    profile_form = Nokogiri::HTML(response.body).at_css('input[name="draft[controller_profile][name]"][value="Gamepad"]').ancestors("form").first
    expect(profile_form.at_css('input[name="draft[controller_profile][bindings][pad_left_stick_action]"]')["value"]).to eq("Move")
  end

  it "reviews one controller mapping and publishes it for the checked releases" do
    jp = create(:release, game: game, system: "snes", dat_name: "Lemmings (Japan)")
    eu = create(:release, game: game, system: "snes", dat_name: "Lemmings (Europe)")
    get admin_game_path(game.public_id), headers: headers
    html = Nokogiri::HTML(response.body)
    expect(html.css('input[name="draft[controller_profile][release_ids][]"]').map { |field| field["value"] })
      .to contain_exactly(eu.id.to_s, jp.id.to_s)
    input = { system: "snes", name: "Gamepad", bindings: { pad_lt: "l", pad_rt: "r", pad_lb: "" }, release_ids: [ eu.id, jp.id ] }
    review(controller_profile: input)
    expect(response).to have_http_status(:ok)
    expect(game.controller_profiles).to be_empty
    post admin_publish_game_path(game.public_id), params: { review_token: token }, headers: headers
    expect(response).to have_http_status(:see_other)
    expect(eu.reload.controller_profile_id).to eq(jp.reload.controller_profile.id)
    expect(eu.controller_profile.bindings).to eq("pad_lt" => "l", "pad_rt" => "r")

    review(controller_profile: input.except(:release_ids))
    post admin_publish_game_path(game.public_id), params: { review_token: token }, headers: headers
    expect(response).to have_http_status(:see_other)
    expect(eu.reload.controller_profile_id).to be_nil
    expect(jp.reload.controller_profile_id).to be_nil
  end

  it "reviews, replaces and clears a system's recommended release" do
    release.update!(preferred: true)
    replacement = create(:release, game: game)
    get admin_game_path(game.public_id, tab: "releases"), headers: headers
    selector = Nokogiri::HTML(response.body).at_css('select[name="draft[preferred_releases][nes]"]')
    expect(selector.at_css("option[selected]")["value"]).to eq(release.id.to_s)
    expect(selector.css("option").map(&:text)).to eq([ "None", release.dat_name, replacement.dat_name ])

    review(preferred_releases: { nes: replacement.id.to_s })
    expect(response).to have_http_status(:ok)
    changes = Nokogiri::HTML(response.body).at_css("#catalog-review dl")
    expect(changes.text).to include("Preferred NES release", release.dat_name, replacement.dat_name)
    expect(release.reload).to be_preferred
    post admin_publish_game_path(game.public_id), params: { review_token: token }, headers: headers
    expect(response).to have_http_status(:see_other)
    expect(game.releases.where(preferred: true)).to contain_exactly(replacement)

    review(preferred_releases: { nes: "" })
    post admin_publish_game_path(game.public_id), params: { review_token: token }, headers: headers
    expect(response).to have_http_status(:see_other)
    expect(game.releases.where(preferred: true)).to be_empty
  end

  it "offers, publishes and clears the preferred system among the game's release systems" do
    create(:release, game: game, system: "atari2600")
    get admin_game_path(game.public_id, tab: "releases"), headers: headers
    selector = Nokogiri::HTML(response.body).at_css('select[name="draft[preferred_system]"]')
    expect(selector.css("option").map { |option| [ option.text, option["value"] ] }).to eq([ [ "None", "" ], [ "NES", "nes" ], [ "Atari 2600", "atari2600" ] ])

    review(preferred_system: "atari2600")
    expect(Nokogiri::HTML(response.body).at_css("#catalog-review dl").text).to include("Preferred system", "Atari 2600")
    post admin_publish_game_path(game.public_id), params: { review_token: token }, headers: headers
    expect(game.reload.preferred_system).to eq("atari2600")

    review(preferred_system: "")
    post admin_publish_game_path(game.public_id), params: { review_token: token }, headers: headers
    expect(game.reload.preferred_system).to be_nil
  end

  it "sets, keeps and clears a release's input override through review and publish" do
    field = "draft[releases][#{release.id}][input_overrides][expansion_port]"
    publish = lambda do |draft|
      review(draft)
      expect(response).to have_http_status(:ok)
      changes = Nokogiri::HTML(response.body).css("#catalog-review dl > div").map do |row|
        row.css("dt, dd p.whitespace-pre-wrap").map { |node| node.text.strip }
      end
      post admin_publish_game_path(game.public_id), params: { review_token: token }, headers: headers
      expect(response).to have_http_status(:see_other)
      changes
    end

    get admin_game_path(game.public_id, tab: "releases"), headers: headers
    select = Nokogiri::HTML(response.body).at_css("select[name='#{field}']")
    expect(select.css("option").map { |option| [ option.text, option["value"] ] })
      .to eq([ [ "Emulator default", "" ], [ "Nothing connected (disable the expansion device)", "none" ] ])
    expect(select.at_css("option[selected]")["value"]).to eq("")

    expect(publish.call(releases: { release.id.to_s => { input_overrides: { expansion_port: "none" } } }))
      .to eq([ [ "Star Quest (USA) · Expansion port", "Emulator default", "Nothing connected (disable the expansion device)" ] ])
    expect(release.reload.input_overrides).to eq("expansion_port" => "none")
    get admin_game_path(game.public_id, tab: "releases"), headers: headers
    expect(Nokogiri::HTML(response.body).at_css("select[name='#{field}'] option[selected]")["value"]).to eq("none")

    publish.call(releases: { release.id.to_s => { region: "Europe" } }, facts: { title: "Star Quest II" })
    expect(release.reload).to have_attributes(region: "Europe", input_overrides: { "expansion_port" => "none" })

    expect(publish.call(releases: { release.id.to_s => { input_overrides: { expansion_port: "" } } }))
      .to eq([ [ "Star Quest (USA) · Expansion port", "Nothing connected (disable the expansion device)", "Emulator default" ] ])
    expect(release.reload.input_overrides).to eq({})
  end

  it "publishes the disk count and first disk of a multi-disk Amiga release together" do
    sha1 = "9" * 40
    review(new_release: { system: "amiga", dat_name: "Orbit Quest (Europe)", disk_count: "2", amiga_drive_count: "2",
      add_file: { sha1: sha1, status: "unverified", note: "First disk", disk_number: "1" } })
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Disk count", "Amiga drive count", "Disk 1")
    post admin_publish_game_path(game.public_id), params: { review_token: token }, headers: headers
    expect(response).to have_http_status(:see_other)
    disk = CatalogService.file(sha1: sha1)
    expect(disk.disk_number).to eq(1)
    expect(disk.release).to have_attributes(disk_count: 2, amiga_drive_count: 2)
  end

  it "offers a required Kickstart for an existing Amiga release" do
    amiga = create(:release, game: game, system: "amiga", kickstart: "a500-1.3")
    get admin_game_path(game.public_id, tab: "releases"), headers: headers
    document = Nokogiri::HTML(response.body)
    expect(document.at_css("select[name='draft[releases][#{release.id}][kickstart]']")).to be_nil
    options = document.css("select[name='draft[releases][#{amiga.id}][kickstart]'] option")
    expect(options.map { |option| option["value"] }).to eq(%w[a500-1.3 a500plus-2.04 a1200-3.1])

    review(releases: { amiga.id.to_s => { kickstart: "" } })
    expect(response).to have_http_status(:unprocessable_content)
    expect(amiga.reload.kickstart).to eq("a500-1.3")

    review(releases: { amiga.id.to_s => { kickstart: "a1200-3.1" } })
    post admin_publish_game_path(game.public_id), params: { review_token: token }, headers: headers
    expect(amiga.reload.kickstart).to eq("a1200-3.1")
  end

  it "rejects an input override the release's system does not support" do
    review(releases: { release.id.to_s => { input_overrides: { expansion_port: "zapper" } } })
    expect(response).to have_http_status(:unprocessable_content)
    expect(release.reload.input_overrides).to eq({})
  end

  it "autosaves one platform at a time and keeps the editor version current" do
    other = create(:release, game: game, dat_name: "Star Quest (Europe)")
    get admin_game_path(game.public_id, tab: "releases"), headers: headers
    editor = Nokogiri::HTML(response.body)
    rows = editor.css('table[aria-label="Release verification"] tbody tr')
    expect(rows.map { |row| row.at_css('th[scope="row"]').text }).to eq([ release.dat_name, other.dat_name ])
    expect(rows.first.css('td select:not([name])').size).to eq(3)
    expect(rows.first.css('td input[hidden]:not([name])').size).to eq(3)

    version = editor.at_css('input[name="version"]')["value"]
    path = admin_release_verification_path(game.public_id, release.id)
    patch path, params: { version: version, layer: "emulator", status: "works" }, headers: headers, as: :json
    expect(response).to have_http_status(:ok)
    expect(response.headers["Cache-Control"]).to eq("no-store")
    expect(release.reload).to have_attributes(emulator_status: "works", emulator_tested_at: nil, deck_status: "unknown", machine_status: "unknown")
    expect(other.reload.emulator_status).to eq("unknown")
    current_version = response.parsed_body.fetch("version")
    expect(current_version).not_to eq(version)

    patch path, params: { version: current_version, layer: "steam_deck", status: "attention" }, headers: headers, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(release.reload.deck_status).to eq("unknown")

    patch path, params: { version: current_version, layer: "steam_deck", status: "attention", reason: "Requires a keyboard" }, headers: headers, as: :json
    expect(response).to have_http_status(:ok)
    current_version = response.parsed_body.fetch("version")
    expect(release.reload).to have_attributes(deck_status: "attention", deck_reason: "Requires a keyboard", emulator_status: "works")

    patch path, params: { version: version, layer: "steam_machine", status: "does_not_work" }, headers: headers, as: :json
    expect(response).to have_http_status(:conflict)
    expect(release.reload.machine_status).to eq("unknown")

    patch path, params: { version: current_version, layer: "steam_deck", status: "does_not_work" }, headers: headers, as: :json
    expect(response).to have_http_status(:ok)
    expect(release.reload).to have_attributes(deck_status: "does_not_work", deck_reason: nil, emulator_status: "works")
    current_version = response.parsed_body.fetch("version")

    post admin_review_game_path(game.public_id), params: { version: current_version, draft: { facts: { title: "A new title" } } }, headers: headers
    expect(response).to have_http_status(:ok)
  end

  it "allows four lines and 360 combined characters for Why it matters" do
    impact = "a" * 60
    significance = [ "b" * 75, "c" * 75, "d" * 75, "e" * 71 ].join("\n")
    review(facts: { impact: impact, significance: significance })
    expect(response).to have_http_status(:ok)

    review(facts: { impact: impact, significance: significance + "f" })
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("360 characters and 4 lines")

    review(facts: { impact: impact, significance: "One\nTwo\nThree\nFour\nFive" })
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "leaves the catalog unchanged if a draft is invalid or changed since review" do
    review(facts: { about: "a" * 301 }, releases: { release.id.to_s => { region: "Japan" } })
    expect(response).to have_http_status(:unprocessable_content)
    expect(release.reload.region).to eq("USA")

    review(facts: { title: "Stale title" })
    reviewed = token
    CatalogEditService.game(id: game.public_id, attributes: { title: "Concurrent title" })
    post admin_publish_game_path(game.public_id), params: { review_token: reviewed }, headers: headers
    expect(response).to have_http_status(:conflict)
    expect(game.reload.title).to eq("Concurrent title")
  end

  it "requires the reviewing login to publish a reviewed edit" do
    review(facts: { title: "Reviewed title" })
    reviewed = token
    allow(ENV).to receive(:[]).with("VALIDATION_REVIEWER_USERNAME").and_return("replacement-admin")
    authorization = ActionController::HttpAuthentication::Basic.encode_credentials("replacement-admin", "test-password")

    post admin_publish_game_path(game.public_id), params: { review_token: reviewed }, headers: { "Authorization" => authorization }
    expect(response).to have_http_status(:conflict)
    expect(game.reload.title).to eq("Star Quest")
  end

  it "shows the owner of a conflicting SHA-1 and only moves it after review" do
    other = create(:release, dat_name: "A different release")
    original_game_time = game.reload.updated_at
    other_game_time = other.game.reload.updated_at
    add = { sha1: file.sha1, status: "unverified", note: "Equivalent copy" }

    post admin_review_game_path(other.game.public_id), params: {
      version: GameEditorService.version(game: other.game), draft: { releases: { other.id.to_s => { add_file: add } } }
    }, headers: headers
    expect(response).to have_http_status(:conflict)
    expect(response.body).to include("This SHA-1 belongs to Star Quest", release.dat_name)

    post admin_review_game_path(other.game.public_id), params: {
      version: GameEditorService.version(game: other.game.reload),
      draft: { releases: { other.id.to_s => { add_file: add.merge(move_conflict: "1") } } }
    }, headers: headers
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("/v1/games/#{game.public_id}.json", "/v1/games/#{other.game.public_id}.json")
    expect(file.reload.release_id).to eq(release.id)

    post admin_publish_game_path(other.game.public_id), params: { review_token: token }, headers: headers
    expect(response).to have_http_status(:see_other)
    expect(file.reload.release_id).to eq(other.id)
    expect(game.reload.updated_at).to be > original_game_time
    expect(other.game.reload.updated_at).to be > other_game_time
  end

  it "creates a game, release and equivalent file through the same review flow" do
    get admin_new_game_path, headers: headers
    expect(response).to have_http_status(:ok)

    sha1 = Digest::SHA1.hexdigest("new sample")
    post admin_review_new_game_path, params: { version: "new", draft: {
      public_id: "orbit-quest", facts: { title: "Orbit Quest" },
      new_release: { dat_name: "Orbit Quest (USA)", year: "1988", add_file: { sha1: sha1, status: "unverified", note: "Known equivalent." } }
    } }, headers: headers
    expect(response).to have_http_status(:ok)
    expect(Game.exists?(public_id: "orbit-quest")).to be(false)

    post admin_publish_new_game_path, params: { review_token: token }, headers: headers
    expect(response).to redirect_to(admin_game_path("orbit-quest"))
    expect(CatalogService.file(sha1: sha1).release).to have_attributes(system: "nes", year: 1988, dat_name: "Orbit Quest (USA)")
  end

  { "atari2600" => "Atari 2600", "atari7800" => "Atari 7800", "gb" => "Game Boy", "c64" => "Commodore 64",
    "ps1" => "PlayStation", "amiga" => "Amiga" }.each do |system, console|
    it "publishes a #{console} release on its existing game and returns it in both public lookups" do
      get admin_game_path(game.public_id, tab: "releases"), headers: headers
      systems = Nokogiri::HTML(response.body).css('select[name="draft[new_release][system]"] option')
      expect(systems.map { |option| [ option["value"], option.text ] }).to include([ system, console ])

      sha1 = "9" * 40
      review(new_release: { system: system, dat_name: "Star Quest (Europe)", region: "Europe",
        add_file: { sha1: sha1, status: "verified", note: "Matched the catalog entry." } })
      expect(response).to have_http_status(:ok)
      expect(game.releases.reload.pluck(:system)).to eq([ "nes" ])

      post admin_publish_game_path(game.public_id), params: { review_token: token }, headers: headers
      expect(response).to have_http_status(:see_other)

      get "/v1/files/#{sha1}.json"
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("sha1" => sha1, "game_id" => game.public_id, "system" => system, "region" => "Europe")
      get "/v1/games/#{game.public_id}.json"
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.fetch("releases")).to include(a_hash_including("system" => system, "region" => "Europe",
        "files" => [ { "sha1" => sha1, "status" => "verified" } ]))
      published = response.parsed_body.fetch("releases").find { |release| release.fetch("system") == system }
      if system == "amiga"
        expect(published).to include("kickstart" => "a500-1.3")
      else
        expect(published).not_to have_key("kickstart")
      end
    end
  end

  it "publishes the MAME shortname from the Arcade release editor" do
    get admin_game_path(game.public_id, tab: "releases"), headers: headers
    form = Nokogiri::HTML(response.body)
    expect(form.at_css('select[name="draft[new_release][system]"] option[value="arcade"]').text).to eq("Arcade")
    expect(form.at_css('input[name="draft[new_release][mame_shortname]"]')).to be_present

    review(new_release: { system: "arcade", dat_name: "Orbit Quest (World)", mame_shortname: "orbitq",
      add_file: { sha1: "9" * 40, status: "unverified", note: "Arcade ZIP." } })
    expect(response).to have_http_status(:ok)
    expect(game.releases.reload.pluck(:system)).to eq([ "nes" ])

    post admin_publish_game_path(game.public_id), params: { review_token: token }, headers: headers
    expect(response).to have_http_status(:see_other)
    expect(game.releases.find_by!(system: "arcade").mame_shortname).to eq("orbitq")
  end

  it "reorders pictures and deletes withdrawn media after publication" do
    title = upload_screenshot(release: release, kind: "title")
    first = upload_screenshot(release: release, bytes: red_png)
    second = upload_screenshot(release: release, bytes: green_png)

    review(pictures: {
      title.id.to_s => { remove: "1", position: "0" }, first.id.to_s => { position: "1" }, second.id.to_s => { position: "0" }
    })
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(title.storage_key)
    expect(title.reload).to be_persisted
    post admin_publish_game_path(game.public_id), params: { review_token: token }, headers: headers
    expect(response).to have_http_status(:see_other)
    expect([ second.reload.position, first.reload.position ]).to eq([ 0, 1 ])
    expect(Picture.exists?(title.id)).to be(false)

    perform_enqueued_jobs(only: CatalogPublishPurgeJob)
    expect(StorageConfigurationService.media_service.exist?(title.storage_key)).to be(false)
  end

  it "offers native previews of the published chapters without loading media on entry" do
    upload = confirmed_upload(kind: "video", files: video_package_files)
    video = VideoService.create(upload_id: upload.public_id, sha1: file.sha1, kind: "playthrough", uploader: upload.uploader, title: "Run")

    get admin_game_path(game.public_id, tab: "videos"), headers: headers

    expect(response).to have_http_status(:ok)
    panel = Nokogiri::HTML(response.body).at_css("#panel-videos:not([hidden])")
    player = panel.at_css("video[controls][preload=none]:not([src]):not([autoplay])")
    expect(player["aria-label"]).to eq(video.title)
    expect(player.css("source")).to be_empty
    expect(panel.css("select[data-video-preview-target=chapter]:not([name]) option").map { |option| [ option.text, option["value"] ] }).to eq([
      [ "1. First chapter", "https://media.example/videos/#{upload.public_id}/chapter-001.webm" ],
      [ "2. Second chapter", "https://media.example/videos/#{upload.public_id}/chapter-002.webm" ]
    ])
  end

  it "publishes chapter title edits while keeping the cuts aligned with their playback files" do
    files = video_package_files
    upload = confirmed_upload(kind: "video", files: files)
    video = VideoService.create(upload_id: upload.public_id, sha1: file.sha1, kind: "playthrough", uploader: upload.uploader, title: "Run")

    review(videos: { video.id.to_s => { chapters: "0 | Opening\n1.5 | Finish" } })
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("Replace the video package to change chapter starts")

    review(videos: { video.id.to_s => { chapters: "0 | Opening" } })
    expect(response).to have_http_status(:unprocessable_content)

    review(videos: { video.id.to_s => { title: "Highlights", is_sample: "true", chapters: "0 | Opening\n1.25 | Finish" } })
    expect(response).to have_http_status(:ok)
    post admin_publish_game_path(game.public_id), params: { review_token: token }, headers: headers
    expect(response).to have_http_status(:see_other)
    expect(video.reload).to have_attributes(title: "Highlights", is_sample: true, chapters: [
      { "start" => 0.0, "title" => "Opening" }, { "start" => 1.25, "title" => "Finish" }
    ])
  end

  it "lets the admin retry a failed batch without saving the game again" do
    allow(Rails.application.config.x).to receive(:cdn_purge).and_return(true)
    allow(CdnService).to receive(:purge).and_raise(CdnService::PurgeRefused)
    review(facts: { title: "New title" })
    post admin_publish_game_path(game.public_id), params: { review_token: token }, headers: headers
    receipt = Rack::Utils.parse_query(URI(response.location).query).fetch("purge")
    path = admin_game_purge_path(game.public_id, receipt)

    expect { perform_enqueued_jobs(only: CatalogPublishPurgeJob) }.to raise_error(CdnService::PurgeRefused)
    get path, headers: headers
    expect(response.body).to eq("failed")
    expect(response.headers["Cache-Control"]).to eq("no-store")

    expect { post path, headers: headers }.to have_enqueued_job(CatalogPublishPurgeJob)
    expect(response).to have_http_status(:see_other)
    expect(game.reload.title).to eq("New title")
  end
end
