require "rails_helper"
require_relative "../support/log_helpers"

RSpec.describe "Admin authentication", type: :request do
  include LogHelpers

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("VALIDATION_REVIEWER_USERNAME").and_return("test-admin")
    allow(ENV).to receive(:[]).with("VALIDATION_REVIEWER_PASSWORD").and_return("test-password")
  end

  it "challenges the entire admin area before routing" do
    get "/admin//unknown"
    expect(response).to have_http_status(:unauthorized)
    expect(response.headers["WWW-Authenticate"]).to start_with("Basic ")
    expect(response.headers["Cache-Control"]).to eq("no-store")
  end

  it "serves authenticated HTML and routing errors without caching or logging" do
    headers = { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials("test-admin", "test-password") }
    log = captured_log do
      get "/admin", headers: headers
      expect(response).to have_http_status(:ok)
      expect(response.headers["Cache-Control"]).to eq("no-store")

      get "/admin/unknown", headers: headers
      expect(response).to have_http_status(:not_found)
      expect(response.headers["Cache-Control"]).to eq("no-store")
    end
    expect(log).to be_empty
  end
end
