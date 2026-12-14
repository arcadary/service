require "swagger_helper"
require_relative "../support/log_helpers"
require_relative "../support/mcp_helpers"

RSpec.describe "Authenticated catalog MCP", type: :request do
  include LogHelpers
  include McpHelpers

  let(:Authorization) { admin_authorization }

  before do
    host! "localhost"
    stub_admin_credentials
  end

  path "/mcp" do
    post "Authenticated stateless MCP Streamable HTTP" do
      consumes "application/json"
      produces "application/json"
      security [ private_service_basic: [] ]
      description "Search and edit the catalog, record one current verification layer, and manage media through MCP. The authenticated endpoint is stateless, returns no-store, and never accepts image or video bytes over JSON-RPC."
      parameter name: :Authorization, in: :header, required: true, schema: { type: :string }
      parameter name: :request_body, in: :body, schema: {
        type: :object, additionalProperties: false, required: %w[jsonrpc id method],
        properties: { jsonrpc: { type: :string, enum: [ "2.0" ] }, id: { type: :integer }, method: { type: :string }, params: { type: :object } }
      }
      let(:request_body) { { jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2025-11-25", capabilities: {}, clientInfo: { name: "synthetic-spec", version: "1" } } } }

      response "200", "JSON-RPC result or protocol error" do
        schema type: :object, additionalProperties: false, required: %w[jsonrpc id], properties: {
          jsonrpc: { type: :string, enum: [ "2.0" ] }, id: { type: :integer, nullable: true },
          result: { type: :object }, error: { type: :object }
        }
        header "Cache-Control", schema: { type: :string, enum: [ "no-store" ] }
        run_test! do
          expect(response.parsed_body.dig("result", "protocolVersion")).to eq("2025-11-25")
          expect(response.headers["Mcp-Session-Id"]).to be_nil
        end
      end

      response "401", "missing or invalid credentials" do
        let(:Authorization) { "Basic invalid!" }
        schema type: :object, additionalProperties: false, required: [ "error" ], properties: { error: { type: :string, enum: [ "unauthorized" ] } }
        header "Cache-Control", schema: { type: :string, enum: [ "no-store" ] }
        header "WWW-Authenticate", schema: { type: :string }
        run_test!
      end

      response "503", "configured credentials absent or blank" do
        before { allow(ENV).to receive(:[]).with("VALIDATION_REVIEWER_PASSWORD").and_return(" ") }
        schema type: :object, additionalProperties: false, required: [ "error" ], properties: { error: { type: :string, enum: [ "authentication_unavailable" ] } }
        header "Cache-Control", schema: { type: :string, enum: [ "no-store" ] }
        run_test!
      end

      response "413", "complete HTTP request exceeds 2 MiB" do
        let(:request_body) { "x" * 2_097_153 }
        schema type: :object, additionalProperties: false, required: %w[jsonrpc error], properties: {
          jsonrpc: { type: :string, enum: [ "2.0" ] }, id: { type: :integer, nullable: true },
          error: { type: :object, additionalProperties: false, required: %w[code message], properties: {
            code: { type: :integer, enum: [ -32600 ] }, message: { type: :string }
          } }
        }
        header "Cache-Control", schema: { type: :string, enum: [ "no-store" ] }
        run_test! { expect(response.headers["Cache-Control"]).to eq("no-store") }
      end
    end
  end

  it "authenticates discovery, malformed bodies, unsupported methods and subtree misses before catalog access" do
    expect(McpTransportService).not_to receive(:call)
    [ [ :post, "/mcp" ], [ :get, "/mcp/discovery" ], [ :patch, "/mcp" ], [ :post, "/mcp//unknown" ], [ :get, "/m%63p/discovery" ], [ :get, "/mcp/%ff" ] ].each do |method, path|
      public_send(method, path, params: "malformed", headers: { "CONTENT_TYPE" => "application/json" })
      expect(response).to have_http_status(:unauthorized)
      expect(response.headers["Cache-Control"]).to eq("no-store")
      expect(response.headers["WWW-Authenticate"]).to include("Basic")
    end
  end

  it "requires the current configured pair on every reconnect" do
    expect(mcp_rpc(method: "tools/list").dig("result", "tools")).not_to be_empty
    allow(ENV).to receive(:[]).with("VALIDATION_REVIEWER_PASSWORD").and_return("rotated-synthetic")
    mcp_rpc(method: "tools/list")
    expect(response).to have_http_status(:unauthorized)
    mcp_rpc(method: "tools/list", headers: { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("synthetic-admin", "rotated-synthetic") })
    expect(response).to have_http_status(:ok)
  end

  it "advertises read tools, upload tools and compatibility recording with schemas and preserves SDK version negotiation" do
    discovered = mcp_rpc(method: "tools/list").dig("result", "tools")
    expect(discovered.map { |entry| entry.fetch("name") }).to eq(%w[search_games search_releases get_game get_release create_game edit_game merge_games create_release
      set_controller_profile edit_release add_file set_file_status set_file_disk_number move_file remove_file remove_release set_verification request_upload confirm_upload upload_screenshot upload_video
      upload_recording list_screenshots approve_screenshot update_screenshot remove_screenshot list_videos update_video remove_video
      remove_recording])
    removals = discovered.select { |entry| %w[remove_file remove_release].include?(entry.fetch("name")) }
    expect(removals.map { |entry| entry.dig("annotations", "destructiveHint") }).to eq([ true, true ])
    inputs = discovered.map { |entry| entry.fetch("inputSchema").fetch("properties") }
    expect(inputs.flat_map(&:keys)).not_to include("editor", "uploader")
    expect(discovered.first.fetch("inputSchema")).to include("additionalProperties" => false)
    negotiated = mcp_rpc(method: "initialize", params: { protocolVersion: "2099-01-01", capabilities: {}, clientInfo: { name: "synthetic-spec", version: "1" } })
    expect(negotiated.dig("result", "protocolVersion")).to eq("2025-11-25")
    mcp_rpc(method: "tools/list", headers: { "MCP-Protocol-Version" => "2099-01-01", "Accept" => "application/json, text/event-stream" })
    expect(response).to have_http_status(:bad_request)
    discovered = mcp_rpc(method: "server/discover", params: { _meta: {
      "io.modelcontextprotocol/protocolVersion" => "2026-07-28",
      "io.modelcontextprotocol/clientInfo" => { name: "synthetic-spec", version: "1" },
      "io.modelcontextprotocol/clientCapabilities" => {}
    } }, headers: { "MCP-Protocol-Version" => "2026-07-28", "Mcp-Method" => "server/discover", "Accept" => "application/json, text/event-stream" })
    expect(discovered.dig("result", "supportedVersions")).to include("2026-07-28")
    expect(discovered.dig("result", "capabilities", "tools")).to eq({})
    expect(response).to have_http_status(:ok)
  end

  it "distinguishes malformed protocol from domain failures" do
    post "/mcp", params: "{broken", headers: mcp_headers
    expect(response).to have_http_status(:bad_request)
    expect(response.parsed_body.dig("error", "code")).to eq(-32700)
    expect(response.headers["Cache-Control"]).to eq("no-store")
    expect(mcp_result(name: "get_release", sha1: "bad")).to include("isError" => true, "structuredContent" => { "error" => { "code" => "invalid_input" } })
    expect(mcp_result(name: "get_game", id: "unknown").dig("structuredContent", "error", "code")).to eq("not_found")
    expect(mcp_result(name: "search_games", limit: 51).dig("structuredContent", "error", "code")).to eq("invalid_input")
  end

  it "bounds request bytes and nesting before catalog calls" do
    expect(CatalogService).not_to receive(:game)
    request = { jsonrpc: "2.0", id: 1, method: "ping" }.to_json
    post "/mcp", params: request.ljust(2_097_152), headers: mcp_headers.merge("CONTENT_LENGTH" => "")
    expect(response).to have_http_status(:ok)
    post "/mcp", params: request.ljust(2_097_153), headers: mcp_headers.merge("CONTENT_LENGTH" => "1")
    expect(response).to have_http_status(:content_too_large)
    expect(response.headers["Cache-Control"]).to eq("no-store")
    post "/mcp", params: "[" * 65 + "0" + "]" * 65, headers: mcp_headers
    expect(response).to have_http_status(:bad_request)
    expect(response.headers["Cache-Control"]).to eq("no-store")
  end

  it "rejects hostile Host and Origin headers even with credentials and permits configured-header clients without Origin" do
    mcp_rpc(method: "tools/list", headers: { "Origin" => "https://hostile.invalid" })
    expect(response).to have_http_status(:forbidden)
    mcp_rpc(method: "tools/list", headers: { "Host" => "hostile.invalid" })
    expect(response).to have_http_status(:forbidden)
    mcp_rpc(method: "tools/list", headers: { "Origin" => "null" })
    expect(response).to have_http_status(:forbidden)
    mcp_rpc(method: "tools/list", headers: { "Host" => "api.arcadary.org", "Origin" => "https://api.arcadary.org" })
    expect(response).to have_http_status(:ok)
    expect(mcp_rpc(method: "tools/list").dig("result", "tools")).not_to be_empty
  end

  it "keeps unsupported methods, missing subpaths and application failures private" do
    get "/mcp", headers: mcp_headers
    expect(response).to have_http_status(:method_not_allowed)
    expect(response.headers["Cache-Control"]).to eq("no-store")
    patch "/mcp", headers: mcp_headers
    expect(response).to have_http_status(:method_not_allowed)
    expect(response.headers["Cache-Control"]).to eq("no-store")
    post "/mcp/missing", headers: mcp_headers
    expect(response).to have_http_status(:not_found)
    expect(response.headers["Cache-Control"]).to eq("no-store")
    allow(McpCatalogToolsService).to receive(:tools).and_raise("sensitive failure")
    mcp_rpc(method: "tools/list")
    expect(response).to have_http_status(:internal_server_error)
    expect(response.body).not_to include("sensitive failure")
  end

  it "returns a domain failure rather than partial data when a catalog result exceeds the byte bound" do
    game = create(:game, title: "x" * McpToolService::MAX_RESULT_BYTES)
    result = mcp_result(name: "get_game", id: game.public_id)
    expect(result.dig("structuredContent", "error", "code")).to eq("invalid_input")
    expect(response.body.bytesize).to be < 1000
  end

  it "suppresses private bodies, checksums, audit notes and credentials before Rails request logging" do
    file = create(:catalog_file)
    log = captured_log do
      mcp_result(name: "get_release", sha1: file.sha1)
      expect(mcp_tool(name: "request_upload", type: "screenshot")).to include("uploader" => admin_username)
      post "/mcp", params: '{broken "reason":"private note"', headers: mcp_headers
      mcp_rpc(method: "tools/list", headers: { "Host" => "hostile.invalid" })
      mcp_rpc(method: "tools/list", headers: { "Authorization" => "Basic malformed!" })
      allow(McpCatalogToolsService).to receive(:tools).and_raise("private note")
      mcp_rpc(method: "tools/list")
    end
    expect(log).to eq("")
  end

  it "edits the catalog and replaces one verification layer on the exact release" do
    file = create(:catalog_file)
    release = file.release
    game_id = release.game.public_id
    expect(mcp_tool(name: "get_game", sha1: file.sha1)).to include("id" => game_id)
    expect(mcp_tool(name: "search_releases", query: release.dat_name).fetch("items").sole).to include("id" => release.id)
    expect(mcp_tool(name: "edit_game", id: game_id, editor: "Forged editor", title: "Forged title")).to eq("code" => "invalid_input")
    expect(release.game.reload.title).not_to eq("Forged title")
    expect(mcp_tool(name: "edit_game", id: game_id, about: "A short introduction")).to include("about" => "A short introduction")
    expect(mcp_tool(name: "edit_release", id: release.id, year: 1985)).to include("year" => 1985)
    other = mcp_tool(name: "add_file", release_id: release.id, sha1: "a" * 40, status: "unverified", note: "Equivalent copy")
    expect(other).to include("status" => "unverified", "source" => "admin")
    input = { release_id: release.id, sha1: other.fetch("sha1"), layer: "steam_machine", status: "attention",
      core_version: "1.0", tested_at: "2026-11-29T20:00:00Z" }
    expect(mcp_tool(name: "set_verification", **input)).to include("code" => "invalid_input")
    result = mcp_tool(name: "set_verification", **input, reason: "Slow in one area")
    expect(result.dig("verification", "steam_machine")).to include("status" => "attention", "reason" => "Slow in one area")
    expect(result.dig("verification", "steam_deck", "status")).to eq("unknown")
    from_other_file = mcp_tool(name: "get_release", sha1: file.sha1)
    expect(from_other_file.dig("verification", "steam_machine")).to eq(result.dig("verification", "steam_machine"))
    expect(from_other_file.fetch("files").map { |entry| entry.fetch("status") }).to eq(%w[verified unverified])
    withdrawn = mcp_tool(name: "set_verification", **input.merge(status: "unknown"))
    expect(withdrawn.dig("verification", "steam_machine")).to include("status" => "unknown", "reason" => nil, "tested_at" => nil)
  end
end
