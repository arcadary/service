require "rails_helper"
require_relative "../support/log_helpers"

RSpec.describe "Public homepage", type: :request do
  include LogHelpers

  it "serves the same page anonymously without setting a cookie" do
    log = captured_log do
      get root_path, headers: { "REMOTE_ADDR" => "198.51.100.19" }
    end
    expect(log).to be_empty
    expect(response).to have_http_status(:ok)
    expect(response.headers["Set-Cookie"]).to be_nil
    page = response.body
    expect(Nokogiri::HTML(page).at_css("button[disabled]").text).to eq("Coming to Steam")
    expect(page).to include("takedown@arcadary.org", "/api-docs")

    get root_path, headers: { "Authorization" => "Basic unused", "User-Agent" => "Chrome/40.0.0.0" }
    expect(response.body).to eq(page)
    expect(response.headers["Set-Cookie"]).to be_nil
  end
end
