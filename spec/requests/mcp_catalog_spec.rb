require "rails_helper"
require_relative "../support/recording_helpers"

RSpec.describe "Catalog curation over MCP", type: :request do
  include RecordingHelpers

  before do
    host! "localhost"
    stub_admin_credentials
    allow(Rails.application.config.x).to receive(:cdn_purge).and_return(true)
  end

  def purge_game(game_id)
    have_enqueued_job(CdnPurgeJob).with(files: [ CatalogService.game_url(public_id: game_id) ], prefixes: [])
  end

  def purge_file(sha1)
    have_enqueued_job(CdnPurgeJob).with(files: [ CatalogService.file_url(sha1: sha1) ], prefixes: [])
  end

  it "creates a game with a generated or explicit stable ID and purges the new page" do
    expect {
      expect(mcp_tool(name: "create_game", title: "Orbit Quest!", players: 2))
        .to include("id" => "orbit-quest", "players" => 2, "releases" => [])
    }.to purge_game("orbit-quest")
    expect(mcp_tool(name: "create_game", title: "Orbit Quest!", public_id: "orbit-quest-nes"))
      .to include("id" => "orbit-quest-nes")
  end

  it "refuses a generated or explicit ID already in use and an invalid explicit ID" do
    create(:game, public_id: "orbit-quest")
    [ {}, { public_id: "orbit-quest" }, { public_id: "Orbit Quest" } ].each do |id|
      expect(mcp_tool(name: "create_game", title: "Orbit Quest", **id)).to eq("code" => "invalid_input")
    end
  end

  it "publishes alternative titles, finds the game by them without accents and clears them" do
    game = create(:game, public_id: "castlevania-chronicles", title: "Castlevania Chronicles")
    create(:release, game: game)
    titles = { "ja" => "Akumajō Dracula" }
    expect(mcp_tool(name: "edit_game", id: game.public_id, titles: titles)).to include("titles" => titles)
    get "/v1/games/#{game.public_id}.json"
    expect(response.parsed_body.fetch("titles")).to eq(titles)

    expect(mcp_tool(name: "search_games", query: "akumajo").fetch("items").pluck("id")).to eq([ game.public_id ])
    expect(mcp_tool(name: "search_releases", query: "akumajo").fetch("items").pluck("game_id")).to eq([ game.public_id ])
    expect(mcp_tool(name: "search_games", query: "ja").fetch("items")).to be_empty
    expect(mcp_tool(name: "edit_game", id: game.public_id, titles: {})).to include("titles" => {})
  end

  it "publishes game control labels and invalidates the previously cached document" do
    game = create(:game)
    path = "/v1/games/#{game.public_id}.json"
    get path
    old_etag = response.headers.fetch("ETag")
    controls = [
      { "button" => "a", "action" => "Toss bean" },
      { "button" => "dpad", "action" => "Walk", "detail" => "Left and Right walk. On a trampoline, Up and Down raise or lower the bounce." }
    ]

    expect {
      expect(mcp_tool(name: "edit_game", id: game.public_id, controls: controls)).to include("controls" => controls)
    }.to purge_game(game.public_id)
    get path, headers: { "If-None-Match" => old_etag }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch("controls")).to eq(controls)

    expect(mcp_tool(name: "edit_game", id: game.public_id, controls: [])).to include("controls" => [])
  end

  it "accepts a single-line action at the limit and rejects longer or multiline replacements" do
    game = create(:game)
    controls = [ { "button" => "select", "action" => "Change modes", "detail" => "Press View to choose the game mode before starting." } ]
    expect(mcp_tool(name: "edit_game", id: game.public_id, controls: controls)).to include("controls" => controls)

    [ "Choose game mode", "Game\nmode", "Game\rmode", "Game\u2028mode", "Game mode\n" ].each do |action|
      expect(mcp_tool(name: "edit_game", id: game.public_id, controls: [ controls.first.merge("action" => action) ]))
        .to eq("code" => "invalid_input")
    end
    expect(game.reload.controls).to eq(controls)
  end

  it "keeps older control labels readable while editing other game facts" do
    game = create(:game)
    old_controls = [ { "button" => "select", "action" => "Choose game mode" } ]
    game.update_column(:controls, old_controls)

    expect(mcp_tool(name: "edit_game", id: game.public_id, players: 2)).to include("controls" => old_controls)
    get "/v1/games/#{game.public_id}.json"
    expect(response.parsed_body.fetch("controls")).to eq(old_controls)
  end

  it "refuses conflicting actions for the same control" do
    game = create(:game)
    controls = [ { button: "a", action: "Toss bean" }, { button: "a", action: "Whistle" } ]

    expect(mcp_tool(name: "edit_game", id: game.public_id, controls: controls)).to eq("code" => "invalid_input")
    expect(game.reload.controls).to eq([])
  end

  it "replaces and clears the preferred release for only the selected game and system" do
    original = create(:release, preferred: true)
    game = original.game
    other_system = create(:release, game: game, system: "snes", preferred: true)
    other_game = create(:release, preferred: true)
    path = "/v1/games/#{game.public_id}.json"
    get path
    etag = response.headers.fetch("ETag")

    result = mcp_tool(name: "create_release", game_id: game.public_id, system: original.system, dat_name: "Another edition",
      preferred: true, sha1: "a" * 40, status: "unverified")
    id = result.fetch("id")
    expect(result).to include("preferred" => true)
    get path, headers: { "If-None-Match" => etag }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch("releases").pluck("preferred")).to eq([ false, true, true ])
    expect(mcp_tool(name: "edit_release", id: id, year: 1990)).to include("preferred" => true)
    expect(mcp_tool(name: "edit_release", id: original.id, preferred: true)).to include("preferred" => true)
    expect(mcp_tool(name: "get_release", id: id)).to include("preferred" => false)
    expect(mcp_tool(name: "edit_release", id: original.id, preferred: false)).to include("preferred" => false)
    expect(Release.where(preferred: true)).to contain_exactly(other_system, other_game)
  end

  it "publishes a preferred system the game has a release on and clears it with the last release on that system" do
    nes = create(:release)
    game = nes.game
    atari = create(:release, game: game, system: "atari2600")
    path = "/v1/games/#{game.public_id}.json"
    get path
    etag = response.headers.fetch("ETag")
    expect(response.parsed_body).to include("preferred_system" => nil)

    expect(mcp_tool(name: "edit_game", id: game.public_id, preferred_system: "snes")).to eq("code" => "invalid_input")
    expect(mcp_tool(name: "edit_game", id: game.public_id, preferred_system: "atari2600")).to include("preferred_system" => "atari2600")
    get path, headers: { "If-None-Match" => etag }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include("preferred_system" => "atari2600")

    expect(mcp_tool(name: "remove_release", release_id: nes.id)).to include("id" => nes.id)
    expect(game.reload.preferred_system).to eq("atari2600")
    expect(mcp_tool(name: "remove_release", release_id: atari.id)).to include("id" => atari.id)
    expect(mcp_tool(name: "get_game", id: game.public_id)).to include("preferred_system" => nil)
  end

  it "keeps the previous preference when the proposed replacement cannot be saved" do
    original = create(:release, preferred: true)
    replacement = create(:release, game: original.game)
    expect(mcp_tool(name: "edit_release", id: replacement.id, preferred: true, dat_name: original.dat_name)).to eq("code" => "invalid_input")
    expect(Release.where(preferred: true)).to contain_exactly(original)
  end

  it "publishes the Mario Kart profile only on linked releases and describes actions by native N64 control" do
    game = create(:game, title: "Mario Kart 64")
    usa = create(:release, game: game, system: "n64", region: "USA")
    create(:release, game: game, system: "n64", region: "Japan")
    controls = [
      { "button" => "z", "action" => "Use item", "detail" => "When the roulette stops, press to use the item shown." },
      { "button" => "stick", "action" => "Steer" }, { "button" => "c-buttons", "action" => "Camera / HUD" }
    ]
    expect(mcp_tool(name: "edit_game", id: game.public_id, controls: controls)).to include("controls" => controls)
    path = "/v1/games/#{game.public_id}.json"
    get path
    etag = response.headers.fetch("ETag")

    args = { name: "set_controller_profile", game_id: game.public_id, system: "n64", profile_name: "Gamepad" }
    bindings = { "pad_east" => "b", "pad_north" => "z", "pad_lt" => "b", "pad_rt" => "a" }
    expect(mcp_tool(**args, bindings: bindings, release_ids: [ usa.id ])).to include("bindings" => bindings, "release_ids" => [ usa.id ])
    expect(mcp_tool(name: "get_release", id: usa.id)).to include("input_overrides" => bindings)
    get path, headers: { "If-None-Match" => etag }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch("controls")).to eq(controls)
    expect(response.parsed_body.fetch("releases").pluck("region", "input_overrides")).to contain_exactly([ "USA", bindings ], [ "Japan", {} ])

    expect(mcp_tool(**args, bindings: { pad_south: "z" })).to eq("code" => "invalid_input")
    expect(mcp_tool(**args, bindings: { pad_east: "x" })).to eq("code" => "invalid_input")
    expect(mcp_tool(**args.merge(system: "snes"), bindings: { pad_north: "z" })).to eq("code" => "invalid_input")
    expect(mcp_tool(name: "get_release", id: usa.id)).to include("input_overrides" => bindings)
  end

  it "refuses multiline stick bindings and blank action labels through MCP" do
    game = create(:game)
    args = { name: "set_controller_profile", game_id: game.public_id, system: "n64", profile_name: "Gamepad" }
    expect(mcp_tool(**args, bindings: { pad_swap_x: "always\nxx" })).to eq("code" => "invalid_input")
    expect(mcp_tool(**args, bindings: { pad_left_stick_action: "Move\nLook" })).to eq("code" => "invalid_input")
    expect(mcp_tool(**args, bindings: { pad_right_stick_action: " " })).to eq("code" => "invalid_input")
    expect(game.controller_profiles).to be_empty
  end

  it "shares one controller profile across four SNES releases and refreshes their public bindings together" do
    game = create(:game)
    releases = %w[Europe Japan USA USA-Rev1].map { |region| create(:release, game: game, system: "snes", dat_name: "Lemmings (#{region})") }
    ids = releases.map(&:id)
    args = { name: "set_controller_profile", game_id: game.public_id, system: "snes" }
    save = ->(profile, bindings, **options) { mcp_tool(**args, profile_name: profile, bindings: bindings, **options) }
    bindings = { "pad_south" => "a", "pad_east" => "b", "pad_lt" => "l", "pad_rt" => "r" }

    expect(save.call("Standard", bindings, release_ids: ids)).to include("release_ids" => ids)
    expect(game.controller_profiles.count).to eq(1)
    expect(releases.map { |r| r.reload.input_overrides }).to all(eq({}))
    get "/v1/games/#{game.public_id}.json"
    tag = response.headers.fetch("ETag")
    expect(response.parsed_body.fetch("releases").pluck("input_overrides")).to all(eq(bindings))

    updated = bindings.except("pad_lt")
    expect(save.call("Standard", updated)).to include("release_ids" => ids)
    get "/v1/games/#{game.public_id}.json", headers: { "If-None-Match" => tag }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch("releases").pluck("input_overrides")).to eq([ updated ] * 4)

    other = { "pad_rt" => "a" }
    expect(save.call("Alternate", other, release_ids: [ ids.last ])).to include("release_ids" => [ ids.last ])
    expect(save.call("Standard", updated, release_ids: ids.take(2))).to include("release_ids" => ids.take(2))
    expect(mcp_tool(name: "get_game", id: game.public_id).fetch("controller_profiles").pluck("name")).to eq(%w[Alternate Standard])
    get "/v1/games/#{game.public_id}.json"
    expect(response.parsed_body.fetch("releases").pluck("input_overrides")).to eq([ updated, updated, {}, other ])

    wrong_game = create(:release, system: "snes")
    wrong_system = create(:release, game: game, system: "nes")
    [ wrong_game, wrong_system ].each do |wrong|
      expect(save.call("Standard", other, release_ids: [ ids.first, wrong.id ])).to eq("code" => "not_found")
    end
    expect(game.controller_profiles.find_by!(name: "Standard").bindings).to eq(updated)
    expect(save.call("Standard", { "pad_lt" => "typo" })).to eq("code" => "invalid_input")
  end

  it "publishes the NES Zapper only for the selected release and can restore the default" do
    release = create(:release, dat_name: "Duck Hunt (World)")
    override = { "controller_port_2" => "zapper" }
    expect(mcp_tool(name: "edit_release", id: release.id, input_overrides: override)).to include("input_overrides" => override)
    get "/v1/games/#{release.game.public_id}.json"
    expect(response.parsed_body.fetch("releases").first.fetch("input_overrides")).to eq(override)
    expect(mcp_tool(name: "edit_release", id: release.id, input_overrides: { controller_port_2: nil })).to include("input_overrides" => {})
  end

  it "publishes the sprite limit override for NES only and can restore the default" do
    release = create(:release, system: "nes")
    snes = create(:release, game: release.game, system: "snes")
    override = { "remove_sprite_limit" => "enabled" }

    expect(mcp_tool(name: "edit_release", id: release.id, input_overrides: override)).to include("input_overrides" => override)
    expect(mcp_tool(name: "edit_release", id: snes.id, input_overrides: override)).to eq("code" => "invalid_input")
    get "/v1/games/#{release.game.public_id}.json"
    expect(response.parsed_body.fetch("releases").pluck("input_overrides")).to eq([ override, {} ])
    expect(mcp_tool(name: "edit_release", id: release.id, input_overrides: { remove_sprite_limit: nil })).to include("input_overrides" => {})
  end

  it "publishes exact C64 file identity and release-specific launch overrides" do
    game = create(:game)
    sha1 = "27db868c61eba1ff7d8ffc646a42c54141bae78c"
    overrides = { "joystick_port" => "port_1", "start_key" => "f7", "select_key" => "f8", "video_standard" => "ntsc", "true_drive_emulation" => "enabled" }
    release = mcp_tool(name: "create_release", game_id: game.public_id, system: "c64",
      dat_name: "Bruce Lee (Datasoft)", sha1: sha1, status: "unverified", input_overrides: overrides)
    expect(release).to include("system" => "c64", "input_overrides" => overrides)
    expect(mcp_tool(name: "get_release", sha1: sha1)).to include("id" => release.fetch("id"))
    get "/v1/files/#{sha1}.json"
    expect(response.parsed_body).to include("system" => "c64")
    get "/v1/games/#{game.public_id}.json"
    expect(response.parsed_body.fetch("releases").first).to include("input_overrides" => overrides)
    expect(mcp_tool(name: "edit_release", id: release.fetch("id"), input_overrides: { start_key: nil }))
      .to include("input_overrides" => overrides.except("start_key"))
    expect(mcp_tool(name: "edit_release", id: release.fetch("id"), input_overrides: { true_drive_emulation: "disabled" }))
      .to include("input_overrides" => overrides.except("start_key").merge("true_drive_emulation" => "disabled"))
    nes = create(:release, game: game, system: "nes")
    expect(mcp_tool(name: "edit_release", id: nes.id, input_overrides: { true_drive_emulation: "enabled" })).to eq("code" => "invalid_input")
  end

  it "publishes C64 button actions beside the existing Start and Select keys and refuses both for one button" do
    release = create(:release, system: "c64", input_overrides: { "joystick_port" => "port_1", "start_key" => "f7", "select_key" => "return" })
    actions = { "y_action" => "run_stop", "l_action" => "f2", "r3_action" => "commodore", "select_action" => "restore", "x_action" => "swap_joystick_port" }
    expect(mcp_tool(name: "edit_release", id: release.id, input_overrides: { select_key: nil, **actions }))
      .to include("input_overrides" => { "joystick_port" => "port_1", "start_key" => "f7", **actions })
    expect(mcp_tool(name: "edit_release", id: release.id, input_overrides: { start_action: "space" })).to eq("code" => "invalid_input")
    expect(mcp_tool(name: "edit_release", id: release.id, input_overrides: { a_action: "mouse_left" })).to eq("code" => "invalid_input")
    expect(release.reload.input_overrides).to eq("joystick_port" => "port_1", "start_key" => "f7", **actions)
  end

  it "publishes the required Kickstart on Amiga releases and preserves it when editing other metadata" do
    game = create(:game)
    create(:release, game: game, system: "nes")
    release = mcp_tool(name: "create_release", game_id: game.public_id, system: "amiga", dat_name: "Disk revision",
      sha1: "d" * 40, status: "unverified")
    expect(release).to include("kickstart" => "a500-1.3")
    expect(mcp_tool(name: "get_release", sha1: "d" * 40)).to include("kickstart" => "a500-1.3")
    expect(mcp_tool(name: "edit_release", id: release.fetch("id"), kickstart: "a500-1.3")).to include("kickstart" => "a500-1.3")
    expect(mcp_tool(name: "edit_release", id: release.fetch("id"), kickstart: "a500plus-2.04")).to include("kickstart" => "a500plus-2.04")
    expect(mcp_tool(name: "edit_release", id: release.fetch("id"), kickstart: "a1200-3.1")).to include("kickstart" => "a1200-3.1")
    expect(mcp_tool(name: "edit_release", id: release.fetch("id"), year: 1992)).to include("kickstart" => "a1200-3.1")
    aga = mcp_tool(name: "create_release", game_id: game.public_id, system: "amiga", dat_name: "AGA disk revision",
      sha1: "e" * 40, status: "unverified", kickstart: "a1200-3.1")
    expect(aga).to include("kickstart" => "a1200-3.1")

    get "/v1/games/#{game.public_id}.json"
    releases = response.parsed_body.fetch("releases").group_by { |row| row.fetch("system") }
    expect(releases.fetch("amiga").pluck("kickstart")).to contain_exactly("a1200-3.1", "a1200-3.1")
    expect(releases.fetch("nes").sole).not_to have_key("kickstart")
  end

  it "keeps results valid for clients that listed the tools before a release field was added" do
    game = create(:game)
    mcp_tool(name: "create_release", game_id: game.public_id, system: "amiga", dat_name: "Disk revision", sha1: "d" * 40, status: "unverified")
    published = mcp_rpc(method: "tools/list").dig("result", "tools").find { |tool| tool.fetch("name") == "get_release" }.fetch("outputSchema")
    cached = published.deep_dup.tap { |schema| schema.dig("properties", "data", "properties").delete("kickstart") }
    result = mcp_result(name: "get_release", sha1: "d" * 40).fetch("structuredContent")

    expect(result.dig("data", "kickstart")).to eq("a500-1.3")
    expect(JSONSchemer.schema(published).validate(result).to_a).to be_empty
    expect(JSONSchemer.schema(cached).validate(result).to_a).to be_empty
    expect(published.dig("properties", "error", "additionalProperties")).to be(false)
  end

  it "rejects clearing or setting an unsupported Kickstart and assigning it to another system" do
    amiga = create(:release, system: "amiga", kickstart: "a500-1.3")
    nes = create(:release, system: "nes")

    expect(mcp_tool(name: "create_release", game_id: amiga.game.public_id, system: "amiga", dat_name: "Cleared disk revision",
      sha1: "d" * 40, status: "unverified", kickstart: nil)).to eq("code" => "invalid_input")
    expect(mcp_tool(name: "edit_release", id: amiga.id, kickstart: nil)).to eq("code" => "invalid_input")
    expect(mcp_tool(name: "edit_release", id: amiga.id, kickstart: "a500-3.1")).to eq("code" => "invalid_input")
    expect(mcp_tool(name: "edit_release", id: nes.id, kickstart: "a500-1.3")).to eq("code" => "invalid_input")
    expect(amiga.reload.kickstart).to eq("a500-1.3")
    expect(nes.reload.kickstart).to be_nil
  end

  describe "multi-disk Amiga releases" do
    let(:game) { create(:game, title: "Sensible World of Soccer") }
    let(:disk_one) { "d" * 40 }
    let(:disk_two) { "e" * 40 }
    let(:alternate_one) { "f" * 40 }

    def create_disk_release(**attributes)
      mcp_tool(name: "create_release", game_id: game.public_id, dat_name: "Sensible World of Soccer (Europe)",
        status: "unverified", sha1: disk_one, **attributes)
    end

    it "registers partial disk sets and publishes additional disks and variants with their original SHA-1s" do
      release = create_disk_release(system: "amiga", disk_count: 2, disk_number: 1)
      id = release.fetch("id")
      expect(release).to include("disk_count" => 2)
      expect(release).not_to have_key("amiga_drive_count")
      expect(release.fetch("files").sole).to include("sha1" => disk_one, "disk_number" => 1)
      expect(mcp_tool(name: "add_file", release_id: id, sha1: disk_two, disk_number: 2, status: "unverified", note: "Second disk"))
        .to include("sha1" => disk_two, "disk_number" => 2)
      expect(mcp_tool(name: "add_file", release_id: id, sha1: alternate_one, disk_number: 1, status: "unverified", note: "Equivalent first disk"))
        .to include("sha1" => alternate_one, "disk_number" => 1)
      expect(mcp_tool(name: "edit_release", id: id, amiga_drive_count: 2)).to include("amiga_drive_count" => 2)

      get "/v1/files/#{disk_two}.json"
      expect(response.parsed_body).to include("sha1" => disk_two, "game_id" => game.public_id)
      expect(response.parsed_body).not_to have_key("disk_number")
      get "/v1/games/#{game.public_id}.json"
      published = response.parsed_body.fetch("releases").sole
      expect(published).to include("disk_count" => 2, "amiga_drive_count" => 2)
      expect(published.fetch("files").pluck("sha1", "disk_number")).to contain_exactly([ disk_one, 1 ], [ disk_two, 2 ], [ alternate_one, 1 ])
    end

    it "converts legacy variants to disk one and protects occupied slots when changing the count" do
      release = create_disk_release(system: "amiga")
      id = release.fetch("id")
      expect(release).not_to have_key("disk_count")
      expect(release.fetch("files").sole).not_to have_key("disk_number")
      mcp_tool(name: "add_file", release_id: id, sha1: alternate_one, status: "unverified", note: "Equivalent first disk")

      updated = mcp_tool(name: "edit_release", id: id, disk_count: 3, amiga_drive_count: 3)
      expect(updated.fetch("files").pluck("disk_number")).to eq([ 1, 1 ])
      mcp_tool(name: "add_file", release_id: id, sha1: disk_two, disk_number: 3, status: "unverified", note: "Third disk")
      expect(mcp_tool(name: "edit_release", id: id, disk_count: 2, amiga_drive_count: 2)).to eq("code" => "invalid_input")
      expect(mcp_tool(name: "set_file_disk_number", release_id: id, sha1: disk_two, disk_number: 1)).to include("disk_number" => 1)
      single = mcp_tool(name: "edit_release", id: id, disk_count: nil, amiga_drive_count: nil)
      expect(single).not_to have_key("disk_count")
      expect(single).not_to have_key("amiga_drive_count")
      expect(single.fetch("files").pluck("disk_number")).to eq([ nil, nil, nil ])
    end

    it "rejects unsupported systems, numbers outside the release, and incorrect drive counts" do
      expect(create_disk_release(system: "nes", disk_count: 2, disk_number: 1)).to eq("code" => "invalid_input")
      expect(create_disk_release(system: "amiga", disk_count: 2)).to eq("code" => "invalid_input")
      expect(create_disk_release(system: "amiga", disk_count: 2, disk_number: 3)).to eq("code" => "invalid_input")
      expect(create_disk_release(system: "amiga", disk_count: 3, disk_number: 1, amiga_drive_count: 2)).to eq("code" => "invalid_input")
      expect(Release.where(game: game)).to be_empty
      expect(create_disk_release(system: "amiga", disk_count: 6, disk_number: 1, amiga_drive_count: 4))
        .to include("disk_count" => 6, "amiga_drive_count" => 4)
    end
  end

  describe "shared Amiga secondary disks" do
    let(:game) { create(:game) }
    let(:owner) { create(:release, game: game, system: "amiga", kickstart: "a500-1.3", disk_count: 3, revision: "1") }
    let(:recipient) { create(:release, game: game, system: "amiga", kickstart: "a500-1.3", disk_count: 3, revision: "2") }
    let!(:secondary) { create(:catalog_file, release: owner, disk_number: 3) }
    let!(:boot) { create(:catalog_file, release: owner, disk_number: 1) }
    let!(:target_boot) { create(:catalog_file, release: recipient, disk_number: 1) }
    let(:links) { [ { "sha1" => secondary.sha1, "disk_number" => 3 } ] }

    it "publishes compatible secondary disks separately and keeps the canonical lookup" do
      get "/v1/games/#{game.public_id}.json"
      etag = response.headers.fetch("ETag")
      expect(mcp_tool(name: "edit_release", id: recipient.id, shared_disks: links)).to include("shared_disks" => links)
      expect(mcp_tool(name: "edit_release", id: recipient.id, year: 1992)).to include("shared_disks" => links)
      expect(mcp_tool(name: "get_release", sha1: secondary.sha1)).to include("id" => owner.id)
      get "/v1/files/#{secondary.sha1}.json"
      expect(response.parsed_body).to include("revision" => "1")
      get "/v1/games/#{game.public_id}.json", headers: { "If-None-Match" => etag }
      expect(response).to have_http_status(:ok)
      source, target = response.parsed_body.fetch("releases")
      expect(source).not_to have_key("shared_disks")
      expect(target.fetch("shared_disks")).to eq(links)
      expect(target.fetch("files").pluck("sha1")).to eq([ target_boot.sha1 ])
    end

    it "creates a release with a registered boot disk and shared secondary disk" do
      sha1 = "b" * 40
      created = mcp_tool(name: "create_release", game_id: game.public_id, system: "amiga", dat_name: "Shared disk release",
        sha1: sha1, status: "unverified", disk_count: 3, disk_number: 1, shared_disks: links)
      expect(created).to include("shared_disks" => links)
      expect(created.fetch("files").sole).to include("sha1" => sha1, "disk_number" => 1)
    end

    it "rejects links to a boot disk, the recipient's own file, another game, or a mismatched slot" do
      local_secondary = create(:catalog_file, release: recipient, disk_number: 2)
      other = create(:catalog_file, release: create(:release, system: "amiga", kickstart: "a500-1.3", disk_count: 3), disk_number: 3)
      snes = create(:release, game: game, system: "snes")
      [ [ boot.sha1, 1 ], [ local_secondary.sha1, 2 ], [ other.sha1, 3 ], [ secondary.sha1, 2 ] ].each do |sha1, slot|
        expect(mcp_tool(name: "edit_release", id: recipient.id, shared_disks: [ { sha1: sha1, disk_number: slot } ])).to eq("code" => "invalid_input")
      end
      expect(mcp_tool(name: "edit_release", id: snes.id, shared_disks: links)).to eq("code" => "invalid_input")
      expect(recipient.shared_disks).to be_empty
    end

    it "protects a disk and its slot until the link is cleared" do
      mcp_tool(name: "edit_release", id: recipient.id, shared_disks: links)
      expect(mcp_tool(name: "move_file", sha1: secondary.sha1, release_id: recipient.id, disk_number: 3, note: "Move disk")).to eq("code" => "file_shared")
      expect(mcp_tool(name: "remove_file", sha1: secondary.sha1)).to eq("code" => "file_shared")
      expect(mcp_tool(name: "set_file_disk_number", release_id: owner.id, sha1: secondary.sha1, disk_number: 2)).to eq("code" => "file_shared")
      expect(mcp_tool(name: "edit_release", id: recipient.id, disk_count: 2)).to eq("code" => "invalid_input")

      updated = mcp_tool(name: "edit_release", id: recipient.id, disk_count: 2, shared_disks: [])
      expect(updated).to include("disk_count" => 2)
      expect(updated).not_to have_key("shared_disks")
      expect(mcp_tool(name: "set_file_disk_number", release_id: owner.id, sha1: secondary.sha1, disk_number: 2)).to include("disk_number" => 2)
    end

    it "preserves the link when both releases move in a game merge" do
      mcp_tool(name: "edit_release", id: recipient.id, shared_disks: links)
      destination = create(:game)
      merged = mcp_tool(name: "merge_games", source_id: game.public_id, target_id: destination.public_id)
      expect(merged.fetch("releases").find { |release| release.fetch("id") == recipient.id }).to include("shared_disks" => links)
      expect(owner.reload.game).to eq(destination)
    end
  end

  describe "release-specific controls for Tetris" do
    let(:game_controls) { [ { "button" => "a", "action" => "Rotate right" } ] }
    let(:game) { create(:game, title: "Tetris", controls: game_controls) }
    let!(:europe) { create(:release, game: game, system: "c64", region: "Europe") }
    let!(:usa) { create(:release, game: game, system: "c64", region: "USA") }
    let(:controls) do
      [
        { "button" => "dpad", "action" => "Move / drop", "detail" => "Left or right moves the piece. Down drops it. Up pauses the game." },
        { "button" => "b", "action" => "Select/turn", "detail" => "Select an option or rotate the piece." },
        { "button" => "select", "action" => "Pause" },
        { "button" => "c64-keyboard", "action" => "Resume", "detail" => "Open the keyboard and press any key to resume." }
      ]
    end

    it "updates the public game document for the European C64 release and can clear the guidance" do
      create(:release, game: game, system: "nes")
      create(:release, game: game, system: "gb")
      path = "/v1/games/#{game.public_id}.json"
      get path
      old_etag = response.headers.fetch("ETag")

      expect {
        expect(mcp_tool(name: "edit_release", id: europe.id, controls: controls)).to include("controls" => controls)
      }.to purge_game(game.public_id)
      expect(mcp_tool(name: "get_release", id: europe.id)).to include("controls" => controls)
      expect(mcp_tool(name: "edit_release", id: europe.id, year: 1988)).to include("controls" => controls)

      get path, headers: { "If-None-Match" => old_etag }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.fetch("controls")).to eq(game_controls)
      expect(response.parsed_body.fetch("releases").pluck("controls")).to eq([ controls, nil, nil, nil ])

      expect(mcp_tool(name: "edit_release", id: europe.id, controls: [])).not_to have_key("controls")
      get path
      expect(response.parsed_body.fetch("releases").pluck("controls")).to all(be_nil)
    end

    it "publishes independent Amiga button actions and rejects unknown mappings" do
      amiga = create(:release, game: game, system: "amiga", kickstart: "a500-1.3")
      actions = { "start_action" => "f1", "x_action" => "mouse_right", "l2_action" => "fire", "up_action" => "kp_enter" }
      expect(mcp_tool(name: "edit_release", id: amiga.id, input_overrides: actions)).to include("input_overrides" => actions)
      expect(mcp_tool(name: "edit_release", id: amiga.id, input_overrides: { x_action: nil }))
        .to include("input_overrides" => actions.except("x_action"))
      expect(amiga.reload.controls).to be_blank
      expect(amiga.update(input_overrides: { "start_action" => "reset" })).to be(false)
      expect(amiga.update(input_overrides: { "guide_action" => "space" })).to be(false)
    end

    it "limits a Start click to the chosen Amiga release and allows clearing it" do
      amiga = create(:release, game: game, system: "amiga", kickstart: "a500-1.3")
      click = { "start_action" => "mouse_left" }
      expect(mcp_tool(name: "edit_release", id: amiga.id, input_overrides: click)).to include("input_overrides" => click)
      expect(mcp_tool(name: "edit_release", id: europe.id, input_overrides: click)).to eq("code" => "invalid_input")
      get "/v1/games/#{game.public_id}.json"
      expect(response.parsed_body.fetch("releases").pluck("input_overrides")).to contain_exactly(click, {}, {})
      space = { "start_action" => "space" }
      expect(mcp_tool(name: "edit_release", id: amiga.id, input_overrides: space)).to include("input_overrides" => space)
      expect(mcp_tool(name: "edit_release", id: amiga.id, input_overrides: { start_action: nil }))
        .to include("input_overrides" => {})
    end

    it "publishes the Select key only for the selected Commodore 64 release and can clear it" do
      nes = create(:release, game: game, system: "nes")
      select_key = { "select_key" => "space" }
      expect {
        expect(mcp_tool(name: "edit_release", id: europe.id, input_overrides: select_key, controls: controls))
          .to include("input_overrides" => select_key, "controls" => controls)
      }.to purge_game(game.public_id)
      expect(mcp_tool(name: "edit_release", id: nes.id, input_overrides: select_key)).to eq("code" => "invalid_input")

      get "/v1/games/#{game.public_id}.json"
      expect(response.parsed_body.fetch("releases").pluck("input_overrides")).to eq([ select_key, {}, {} ])
      expect(mcp_tool(name: "edit_release", id: europe.id, input_overrides: { select_key: nil }))
        .to include("input_overrides" => {}, "controls" => controls)
    end

    it "keeps existing guidance when an edit duplicates a button or uses a C64 keyboard on NES" do
      nes = create(:release, game: game, system: "nes")
      expect(mcp_tool(name: "edit_release", id: nes.id, controls: [ controls.last ])).to eq("code" => "invalid_input")
      mcp_tool(name: "edit_release", id: europe.id, controls: controls)
      duplicate = controls.first.merge("action" => "Pause")
      expect(mcp_tool(name: "edit_release", id: europe.id, controls: [ *controls, duplicate ])).to eq("code" => "invalid_input")
      expect(europe.reload.controls).to eq(controls)
    end
  end

  describe "input overrides on Lode Runner (USA)" do
    let(:sha1) { "d456fbffdf41bbba327d16cd1d776a6bdeddb586" }
    let!(:game) { create(:game, public_id: "lode-runner", title: "Lode Runner") }
    let!(:sibling) { create(:catalog_file, release: create(:release, game: game, dat_name: "Lode Runner (Japan)", region: "Japan")).release }
    let(:path) { "/v1/games/lode-runner.json" }

    before do
      create(:catalog_file, sha1: sha1, release: create(:release, game: game, dat_name: "Lode Runner (USA)", year: 1987))
    end

    def document_overrides
      response.parsed_body.fetch("releases").to_h { |release| [ release.fetch("region"), release.fetch("input_overrides") ] }
    end

    it "disconnects the expansion device, publishes it past the cached ETag and restores the emulator default" do
      get path
      old_etag = response.headers.fetch("ETag")
      expect(document_overrides).to eq("USA" => {}, "Japan" => {})
      id = mcp_tool(name: "get_release", sha1: sha1).fetch("id")

      expect {
        expect(mcp_tool(name: "edit_release", id: id, input_overrides: { expansion_port: "none" }))
          .to include("input_overrides" => { "expansion_port" => "none" })
      }.to purge_game("lode-runner")
      expect(mcp_tool(name: "get_release", sha1: sha1)).to include("id" => id, "input_overrides" => { "expansion_port" => "none" })
      get path, headers: { "If-None-Match" => old_etag }
      expect(response).to have_http_status(:ok)
      expect(document_overrides).to eq("USA" => { "expansion_port" => "none" }, "Japan" => {})

      cached_etag = response.headers.fetch("ETag")
      expect(mcp_tool(name: "edit_release", id: id, year: 1984, input_overrides: {})).to include("year" => 1984, "input_overrides" => { "expansion_port" => "none" })
      expect(mcp_tool(name: "edit_release", id: id, label: "Hudson Soft")).to include("input_overrides" => { "expansion_port" => "none" })
      expect(sibling.reload.input_overrides).to eq({})

      expect {
        expect(mcp_tool(name: "edit_release", id: id, input_overrides: { expansion_port: nil })).to include("input_overrides" => {})
      }.to purge_game("lode-runner")
      get path, headers: { "If-None-Match" => cached_etag }
      expect(response).to have_http_status(:ok)
      expect(document_overrides).to eq("USA" => {}, "Japan" => {})
    end

    it "refuses an unsupported device or an unknown setting and keeps the stored override" do
      id = mcp_tool(name: "get_release", sha1: sha1).fetch("id")
      mcp_tool(name: "edit_release", id: id, input_overrides: { expansion_port: "none" })

      [ { expansion_port: "family_basic_keyboard" }, { expansion_port: "zapper" }, { controller_port: "none" } ].each do |overrides|
        expect(mcp_tool(name: "edit_release", id: id, label: "Renamed", input_overrides: overrides)).to eq("code" => "invalid_input")
      end
      expect(Release.find(id)).to have_attributes(label: nil, input_overrides: { "expansion_port" => "none" })
    end

    it "refuses a registered setting on a release of another system" do
      other = create(:release, game: game, system: "c64", dat_name: "Lode Runner (C64)")
      expect(mcp_tool(name: "edit_release", id: other.id, input_overrides: { expansion_port: "none" })).to eq("code" => "invalid_input")
      expect(other.reload.input_overrides).to eq({})
    end
  end

  it "creates a release with its input overrides" do
    game = create(:game)
    result = mcp_tool(name: "create_release", game_id: game.public_id, system: "nes", dat_name: "Orbit Quest (USA)",
      sha1: "b" * 40, status: "verified", input_overrides: { expansion_port: "none" })
    expect(result).to include("input_overrides" => { "expansion_port" => "none" })
    expect(mcp_tool(name: "create_release", game_id: game.public_id, system: "nes", dat_name: "Orbit Quest (Europe)",
      sha1: "c" * 40, status: "verified")).to include("input_overrides" => {})
  end

  it "creates a release and initial checksum together, purging both public URLs" do
    game = create(:game)
    sha1 = "a" * 40
    expect {
      result = mcp_tool(name: "create_release", game_id: game.public_id, system: "atari7800", dat_name: "Orbit Quest (USA)",
        region: "USA", revision: "Rev 1", sha1: sha1, status: "verified")
      expect(result).to include("id" => be_a(Integer), "game_id" => game.public_id, "system" => "atari7800",
        "dat_name" => "Orbit Quest (USA)", "revision" => "Rev 1")
      expect(result.fetch("files").sole).to include("sha1" => sha1, "status" => "verified")
    }.to purge_game(game.public_id).and purge_file(sha1)
  end

  it "refuses duplicate DAT entries or checksums and rolls back the release on a file failure" do
    existing = create(:catalog_file)
    game = create(:game)
    inputs = { game_id: game.public_id, system: "nes", dat_name: "Orbit Quest (USA)", status: "unverified" }
    expect {
      expect(mcp_tool(name: "create_release", **inputs, sha1: existing.sha1)).to eq("code" => "invalid_input")
      expect(mcp_tool(name: "create_release", **inputs.merge(dat_name: existing.release.dat_name), sha1: "a" * 40)).to eq("code" => "invalid_input")
    }.not_to change(Release, :count)
  end

  it "resolves releases by checksum when the game and entry name match across systems" do
    game = create(:game)
    entry = { game_id: game.public_id, dat_name: "Orbit Quest (USA)", status: "verified" }
    { "atari2600" => "2" * 40, "atari7800" => "7" * 40, "snes" => "5" * 40, "n64" => "6" * 40,
      "gb" => "8" * 40, "gbc" => "9" * 40, "ps1" => "a" * 40, "amiga" => "b" * 40 }.each do |system, sha1|
      release = mcp_tool(name: "create_release", **entry, system: system, sha1: sha1)
      expect(release).to include("system" => system)
      expect(mcp_tool(name: "get_release", sha1: sha1)).to include("id" => release.fetch("id"), "system" => system)
      get "/v1/files/#{sha1}.json"
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("system" => system, "game_id" => game.public_id, "sha1" => sha1)
    end
  end

  it "finds a MAME release by shortname or either complete ZIP checksum" do
    game = create(:game)
    sha1 = "2" * 40
    repack = "3" * 40
    release = mcp_tool(name: "create_release", game_id: game.public_id, system: "arcade", dat_name: "Orbit Quest (World)",
      mame_shortname: "orbitq", sha1: sha1, status: "verified")
    release_id = release.fetch("id")
    expect(release).to include("mame_shortname" => "orbitq")
    expect(mcp_tool(name: "search_releases", query: "orbitq").fetch("items").pluck("id")).to eq([ release_id ])
    expect(mcp_tool(name: "add_file", release_id: release_id, sha1: repack,
      status: "verified", note: "The complete ZIP contains the same ROM members.")).to include("sha1" => repack)

    [ sha1, repack ].each do |checksum|
      expect(mcp_tool(name: "get_release", sha1: checksum)).to include("id" => release_id, "mame_shortname" => "orbitq")
      get "/v1/files/#{checksum}.json"
      expect(response.parsed_body).to eq("sha1" => checksum, "system" => "arcade", "status" => "verified",
        "game_id" => game.public_id, "region" => nil, "revision" => nil)
    end

    get "/v1/games/#{game.public_id}.json"
    old_etag = response.headers.fetch("ETag")
    expect(mcp_tool(name: "edit_release", id: release_id, mame_shortname: "orbitq1")).to include("mame_shortname" => "orbitq1")
    get "/v1/games/#{game.public_id}.json", headers: { "If-None-Match" => old_etag }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch("releases").sole).to include("system" => "arcade", "mame_shortname" => "orbitq1",
      "files" => [ { "sha1" => sha1, "status" => "verified" }, { "sha1" => repack, "status" => "verified" } ])
  end

  it "rejects missing or invalid MAME shortnames and shortnames on console releases" do
    game = create(:game)
    entry = { game_id: game.public_id, system: "arcade", dat_name: "Orbit Quest", sha1: "2" * 40, status: "unverified" }
    expect {
      expect(mcp_tool(name: "create_release", **entry)).to eq("code" => "invalid_input")
      expect(mcp_tool(name: "create_release", **entry, mame_shortname: "orbitq.zip")).to eq("code" => "invalid_input")
      expect(mcp_tool(name: "create_release", **entry, mame_shortname: "a" * 17)).to eq("code" => "invalid_input")
      expect(mcp_tool(name: "create_release", **entry.merge(system: "nes"), mame_shortname: "orbitq")).to eq("code" => "invalid_input")
    }.not_to change(Release, :count)
  end

  it "edits release identity metadata and refreshes the game and checksum lookup" do
    file = create(:catalog_file)
    release = file.release
    expect {
      expect(mcp_tool(name: "edit_release", id: release.id, dat_name: "Orbit Quest (Japan)", region: "Japan", revision: nil))
        .to include("dat_name" => "Orbit Quest (Japan)", "region" => "Japan", "revision" => nil)
    }.to purge_game(release.game.public_id).and purge_file(file.sha1)
    expect(mcp_tool(name: "edit_release", id: release.id, dat_name: create(:release).dat_name)).to eq("code" => "invalid_input")
  end

  it "updates one file's known-copy status and refreshes public reads while preserving play-test results" do
    release = create(:release, emulator_status: "works", machine_status: "works", deck_status: "does_not_work")
    file = create(:catalog_file, release: release, status: "unverified", source: "admin", note: "Equivalent copy", size: 32_768)
    other_file = create(:catalog_file, release: release, status: "unverified")
    game_path = "/v1/games/#{release.game.public_id}.json"
    get game_path
    etag = response.headers.fetch("ETag")
    args = { name: "set_file_status", release_id: release.id, sha1: file.sha1 }
    original = file.attributes.except("updated_at")

    expect {
      expect(mcp_tool(**args, status: "verified")).to eq(
        "sha1" => file.sha1, "status" => "verified", "source" => "admin", "note" => "Equivalent copy", "size" => 32_768)
    }.to purge_game(release.game.public_id).and purge_file(file.sha1)
    expect(file.reload.attributes.except("updated_at")).to eq(original.merge("status" => "verified"))
    expect(other_file.reload.status).to eq("unverified")
    expect(release.reload).to have_attributes(emulator_status: "works", machine_status: "works", deck_status: "does_not_work")

    get game_path, headers: { "If-None-Match" => etag }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.fetch("releases").sole.fetch("files")).to include("sha1" => file.sha1, "status" => "verified")
    get "/v1/files/#{file.sha1}.json"
    expect(response.parsed_body).to include("status" => "verified")

    expect {
      expect(mcp_tool(**args, status: "verified")).to include("status" => "verified")
    }.not_to have_enqueued_job(CdnPurgeJob)
    expect(mcp_tool(**args, status: "unverified")).to include("status" => "unverified")
  end

  it "rejects a missing SHA-1, a release mismatch or a status outside the known-copy vocabulary" do
    file = create(:catalog_file)
    args = { name: "set_file_status", release_id: file.release_id, sha1: file.sha1, status: "unverified" }
    expect(mcp_tool(**args, sha1: "f" * 40)).to eq("code" => "not_found")
    expect(mcp_tool(**args, release_id: create(:release).id)).to eq("code" => "invalid_input")
    expect(mcp_tool(**args, status: "works")).to eq("code" => "invalid_input")
    expect(file.reload.status).to eq("verified")
  end

  it "moves a checksum with its note and purges both game pages and the lookup" do
    file = create(:catalog_file)
    target = create(:release)
    expect {
      expect(mcp_tool(name: "move_file", sha1: file.sha1, release_id: target.id, note: "Equivalent copy"))
        .to include("sha1" => file.sha1, "note" => "Equivalent copy")
    }.to purge_game(file.release.game.public_id).and purge_game(target.game.public_id).and purge_file(file.sha1)
    expect(file.reload.release).to eq(target)
    expect(mcp_tool(name: "move_file", sha1: file.sha1, release_id: target.id, note: "Same release"))
      .to eq("code" => "invalid_input")
  end

  it "keeps recorded SHA-1s on their game and system and prevents their removal" do
    file = create(:catalog_file)
    release = file.release
    create(:catalog_file, release: release)
    upload = UploadService.create(kind: "video", uploader: "Ben")
    release.game.videos.create!(file: file, upload: upload, kind: "playthrough", system: release.system, position: 0,
      title: "Playthrough", duration: 6, chapters: [], storage_key: "videos/example/chapters.vtt")
    [ create(:release), create(:release, game: release.game, system: "snes") ].each do |target|
      expect(mcp_tool(name: "move_file", sha1: file.sha1, release_id: target.id, note: "Equivalent copy"))
        .to eq("code" => "target_mismatch")
    end
    expect(mcp_tool(name: "remove_file", sha1: file.sha1)).to eq("code" => "file_has_videos")
    same_game = create(:release, game: release.game)
    expect(mcp_tool(name: "move_file", sha1: file.sha1, release_id: same_game.id, note: "Corrected region"))
      .to include("sha1" => file.sha1)
  end

  it "keeps a SHA-1 on its release while a recording was checked with it, until the video is removed" do
    recorded = create(:catalog_file)
    game = recorded.release.game
    checked = create(:catalog_file, release: create(:release, game: game))
    video = published_video(file: recorded)
    published_recording(file: checked, video: video)
    move = { name: "move_file", sha1: checked.sha1, release_id: recorded.release_id, note: "Corrected region" }

    expect(mcp_tool(**move)).to eq("code" => "file_has_recordings")
    expect(mcp_tool(name: "remove_file", sha1: checked.sha1)).to eq("code" => "file_has_recordings")
    mcp_tool(name: "remove_video", video_id: video.public_id)
    expect(Recording.count).to eq(0)
    expect(mcp_tool(**move)).to include("sha1" => checked.sha1)
  end

  it "removes an extra SHA-1 and purges both URLs while guarding the last file" do
    file = create(:catalog_file)
    expect(mcp_tool(name: "remove_file", sha1: file.sha1)).to eq("code" => "last_file")
    extra = create(:catalog_file, release: file.release)
    expect {
      expect(mcp_tool(name: "remove_file", sha1: extra.sha1)).to include("sha1" => extra.sha1)
    }.to purge_game(file.release.game.public_id).and purge_file(extra.sha1)
    expect(mcp_tool(name: "get_release", sha1: extra.sha1)).to eq("code" => "not_found")
  end

  it "removes a release emptied by a move and purges the game page" do
    file = create(:catalog_file)
    release = file.release
    mcp_tool(name: "move_file", sha1: file.sha1, release_id: create(:release).id, note: "Equivalent copy")
    expect {
      expect(mcp_tool(name: "remove_release", release_id: release.id)).to include("id" => release.id)
    }.to purge_game(release.game.public_id)
    expect(mcp_tool(name: "get_release", id: release.id)).to eq("code" => "not_found")
  end

  it "refuses to remove releases with files, pictures or a recorded verification result" do
    with_file = create(:catalog_file).release
    with_result = create(:release, deck_status: "works")
    with_picture = create(:release)
    upload = UploadService.create(kind: "screenshot", uploader: "Ben")
    with_picture.game.pictures.create!(release: with_picture, upload: upload, kind: "title", system: "nes", position: 0,
      width: 256, height: 240, licence: "CC BY 4.0", sha256: "a" * 64, storage_key: "screenshots/example.png")
    [ with_file, with_result, with_picture ].each do |release|
      expect(mcp_tool(name: "remove_release", release_id: release.id)).to eq("code" => "release_in_use")
    end
  end
end
