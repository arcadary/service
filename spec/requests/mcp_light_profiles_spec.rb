require "rails_helper"
require_relative "../support/mcp_helpers"

RSpec.describe "MCP light profiles", type: :request do
  include McpHelpers

  let(:zelda) { JSON.parse(file_fixture("light_profiles/alttp-usa.json").read) }
  let!(:release) { create(:release, system: "snes", sha1: zelda.dig("files", 0)) }
  let(:launcher) { { "User-Agent" => "Arcadary/1.0" } }
  let(:observed) { "The strip showed Link's hearts in segments and flashed white on each hit." }

  before do
    host! "localhost"
    stub_admin_credentials
  end

  def record(profile: zelda, **overrides)
    mcp_tool(name: "record_light_profile", profile: profile, observed: observed, reviewer: "Synthetic Reviewer", **overrides)
  end

  def withdraw(**overrides)
    mcp_tool(name: "withdraw_light_profile", profile_id: "alttp", revision: 2, reason: "The hearts read the wrong address.", **overrides)
  end

  def lights(url, etag:)
    get url, headers: launcher.merge("If-None-Match" => etag)
    expect(response).to have_http_status(:ok)
    [ response.headers.fetch("ETag"), response.parsed_body ]
  end

  it "advertises the light profile tools with the closed profile schema" do
    tools = mcp_rpc(method: "tools/list").dig("result", "tools").index_by { |tool| tool.fetch("name") }
    expect(tools.fetch("record_light_profile").dig("inputSchema", "properties", "profile")).to eq(LightProfileDocumentService::SCHEMA.deep_stringify_keys)
    expect(tools.fetch("record_light_profile").dig("inputSchema", "required")).to eq(%w[profile observed reviewer])
    expect(tools.fetch("get_light_profile").dig("inputSchema", "required")).to eq(%w[profile_id])
    expect(tools.fetch("get_light_profile").fetch("annotations")).to include("readOnlyHint" => true, "destructiveHint" => false)
    expect(tools.fetch("withdraw_light_profile").dig("inputSchema", "required")).to eq(%w[profile_id revision reason])
    expect(tools.fetch("withdraw_light_profile").fetch("annotations")).to include("readOnlyHint" => false, "destructiveHint" => false, "idempotentHint" => true)
  end

  it "publishes a recorded profile at once on every release and media response holding its file" do
    sibling = create(:release, system: "snes")
    create(:release_medium, release: sibling, media_file: release.media_files.sole)
    urls = [ "/v1/releases/#{sibling.sha1}.json", "/v1/media/#{release.sha1}.json" ]
    etags = urls.map do |url|
      get url, headers: launcher
      response.headers.fetch("ETag")
    end
    expect(response.parsed_body.fetch("releases").map { |body| body.dig("release", "lights") }).to eq([ [], [] ])

    expect(record).to eq("profile_id" => "alttp", "revision" => 1, "current" => zelda)

    etag, body = lights(urls.first, etag: etags.first)
    expect(body.dig("release", "lights")).to eq([ zelda ])
    expect(response.body).not_to include("Synthetic Reviewer", observed)
    get urls.first, headers: launcher.merge("If-None-Match" => etag)
    expect(response).to have_http_status(:not_modified)
    _, body = lights(urls.last, etag: etags.last)
    expect(body.fetch("releases").map { |item| item.dig("release", "lights") }).to eq([ [ zelda ] ] * 2)
  end

  it "keeps revisions as history and falls back to the newest one left when a revision is withdrawn" do
    record
    revised = zelda.merge("revision" => 2, "title" => "The Legend of Zelda: A Link to the Past (USA)")
    expect(record(profile: revised).fetch("current")).to eq(revised)
    get "/v1/releases/#{release.sha1}.json", headers: launcher
    etag = response.headers.fetch("ETag")
    expect(response.parsed_body.dig("release", "lights")).to eq([ revised ])

    expect(withdraw).to eq("profile_id" => "alttp", "revision" => 2, "current" => zelda)
    expect(withdraw).to eq("profile_id" => "alttp", "revision" => 2, "current" => zelda)
    _, body = lights("/v1/releases/#{release.sha1}.json", etag: etag)
    expect(body.dig("release", "lights")).to eq([ zelda ])

    read = mcp_tool(name: "get_light_profile", profile_id: "alttp", revision: 2)
    expect(read).to include("profile_id" => "alttp", "system" => "snes", "current" => zelda, "document" => revised)
    expect(read.fetch("history").map { |entry| entry.except("created_at") }).to match([
      { "revision" => 2, "observed" => observed, "reviewer" => "Synthetic Reviewer", "withdrawal" => hash_including("reason" => "The hearts read the wrong address.") },
      { "revision" => 1, "observed" => observed, "reviewer" => "Synthetic Reviewer", "withdrawal" => nil }
    ])
    expect(mcp_tool(name: "get_light_profile", profile_id: "alttp").fetch("document")).to be_nil

    expect(withdraw(revision: 1).fetch("current")).to be_nil
    get "/v1/releases/#{release.sha1}.json", headers: launcher
    expect(response.parsed_body.dig("release", "lights")).to eq([])
  end

  it "answers each refusal with its code" do
    expect(record(profile: zelda.merge("script" => "flash()"))).to eq("code" => "invalid_input")
    expect(record(profile: zelda.merge("files" => [ "0" * 40 ]))).to eq("code" => "not_found")
    expect(record(profile: zelda.merge("files" => [ create(:release, system: "nes").sha1 ]))).to eq("code" => "target_mismatch")
    expect(record(profile: zelda.merge("revision" => 2))).to eq("code" => "revision_conflict")
    expect(LightProfileRevision.count).to eq(0)
    LightProfile::RELEASE_LIMIT.times { |index| record(profile: zelda.merge("id" => "alttp-#{index}")) }
    expect(record).to eq("code" => "light_profile_limit_reached")
  end
end
