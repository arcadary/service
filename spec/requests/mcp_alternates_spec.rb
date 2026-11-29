require "rails_helper"
require_relative "../support/mcp_helpers"

RSpec.describe "Alternate SHA-1s through MCP", type: :request do
  include McpHelpers

  let!(:release) { create(:release, system: "c64", sha1: "36ab083a5643c365c10b5e16074aecad7b4eed0c") }
  let(:alternate) { "dd8eb04d88476f46b7ca0ec02f7a323e4360a7ae" }
  let(:arguments) do
    { reason: "Its first program is byte-identical; the copy adds a picture entry.", idempotency_key: "alternate-1",
      release_id: release.public_id, medium: "main", sha1: alternate, size: 34_399, format: "t64" }
  end

  before do
    host! "localhost"
    stub_admin_credentials
    allow(ENV).to receive(:[]).with("CATALOG_ADMIN_NAME").and_return("Admin")
  end

  it "adds an alternate that a lookup resolves, shows it in get_release and the history, and replays only an identical retry" do
    result = mcp_tool(name: "add_alternate_sha1", **arguments)
    expect(result.fetch("alternates").fetch("items").sole).to include("medium" => "main", "sha1" => alternate, "size" => 34_399, "format" => "t64", "added_by" => "Admin")
    expect(result.fetch("authoring_revision")).to eq(release.authoring_revision + 1)
    expect(mcp_tool(name: "add_alternate_sha1", **arguments)).to eq(result)
    expect(mcp_tool(name: "add_alternate_sha1", **arguments, size: 1).fetch("code")).to eq("conflict")
    expect(mcp_tool(name: "get_release", sha1: alternate).fetch("id")).to eq(release.public_id)

    get "/v1/lookup/#{alternate}.json"
    expect(response).to redirect_to("/v1/releases/#{alternate}.json")
    history = mcp_tool(name: "get_catalog_history").fetch("items").first
    expect(history).to include("operation" => "add_alternate_sha1", "admin_name" => "Admin")
    expect(history.dig("record_changes", "items").sole.dig("after", "alternates", "items", 0, "sha1")).to eq(alternate)
  end

  it "refuses a SHA-1 the catalog already has, and an unknown release or medium" do
    expect(mcp_tool(name: "add_alternate_sha1", **arguments, sha1: release.sha1).fetch("code")).to eq("conflict")
    other = create(:release)
    expect(mcp_tool(name: "add_alternate_sha1", **arguments, sha1: other.sha1).fetch("code")).to eq("conflict")
    expect(mcp_tool(name: "add_alternate_sha1", **arguments, release_id: "unknown").fetch("code")).to eq("not_found")
    expect(mcp_tool(name: "add_alternate_sha1", **arguments, medium: "disk-9").fetch("code")).to eq("not_found")
    expect(mcp_tool(name: "add_alternate_sha1", **arguments, sha1: "XYZ").fetch("code")).to eq("invalid_input")
    expect(MediaFileAlternate.count).to eq(0)
  end

  it "keeps a registered release from claiming an alternate, and an alternate from claiming a registered SHA-1" do
    mcp_tool(name: "add_alternate_sha1", **arguments)
    result = mcp_tool(name: "register_release", reason: "Another", idempotency_key: "register-1", new_game: { id: "another", title: "Another" },
      system: "c64", media: [ { sha1: alternate } ])
    expect(result.fetch("code")).to eq("conflict")
  end

  it "removes an alternate so a lookup by it is unknown again, and answers not_found for one the release does not have" do
    mcp_tool(name: "add_alternate_sha1", **arguments)
    removal = { reason: "Not equivalent after all.", idempotency_key: "remove-1", release_id: release.public_id, sha1: alternate }
    expect(mcp_tool(name: "remove_alternate_sha1", **removal).fetch("alternates").fetch("items")).to eq([])
    expect(mcp_tool(name: "remove_alternate_sha1", **removal, idempotency_key: "remove-2").fetch("code")).to eq("not_found")
    get "/v1/lookup/#{alternate}.json"
    expect(response).to have_http_status(:not_found)
  end
end
