require "rails_helper"
require_relative "../support/screenshot_helpers"

RSpec.describe "Admin screenshot reviews", type: :request do
  include ScreenshotHelpers

  let(:headers) { { "Authorization" => admin_authorization } }

  before { stub_admin_credentials }

  it "reviews one published portrait at a time without changing the cover or other pictures" do
    release = create(:release)
    original = upload_screenshot(release: release, kind: "title", bytes: red_png)
    portrait = upload_screenshot(release: release, bytes: png(width: 4, height: 6))
    release.game.update!(cover_picture: portrait)

    expect(portrait.review_status).to eq("pending")
    get admin_screenshot_reviews_path
    expect(response).to have_http_status(:unauthorized)

    get admin_screenshot_reviews_path, headers: headers
    expect(response).to have_http_status(:ok)
    expect(response.headers["Cache-Control"]).to eq("no-store")
    expect(response.body).to include("picture_#{portrait.id}", "picture_#{original.id}", PictureDecorator.decorate(portrait).fetch("url"))

    approval = approve_admin_screenshot_review_path(portrait)
    post approval
    expect(response).to have_http_status(:unauthorized)
    post approval, headers: headers
    expect(response).to have_http_status(:see_other)
    post approval, headers: headers
    expect(response).to have_http_status(:see_other)
    post reject_admin_screenshot_review_path(portrait), headers: headers
    expect(response).to have_http_status(:not_found)
    expect(portrait.reload.review_status).to eq("approved")
    expect(original.reload.review_status).to eq("pending")
    expect(release.game.reload.cover_picture).to eq(portrait)

    get admin_screenshot_reviews_path, headers: headers
    expect(response.body).not_to include("picture_#{portrait.id}")
    get admin_screenshot_reviews_path, params: { status: "approved" }, headers: headers
    expect(response.body).to include("picture_#{portrait.id}")
    expect(response.body).not_to include("picture_#{original.id}", "Approve screenshot")
  end

  it "moves a rejected cover from Pending to Rejected while keeping its public image" do
    release = create(:release)
    original = upload_screenshot(release: release, kind: "title", bytes: red_png)
    cover = upload_screenshot(release: release, bytes: png(width: 4, height: 6))
    game = release.game
    game.update!(cover_picture: cover)
    rejection = reject_admin_screenshot_review_path(cover)

    get admin_screenshot_reviews_path, headers: headers
    expect(response.body).to include("Reject screenshot", rejection, admin_screenshot_reviews_path(status: "rejected"))
    post rejection
    expect(response).to have_http_status(:unauthorized)
    expect(cover.reload.review_status).to eq("pending")

    post rejection, headers: headers
    expect(response).to have_http_status(:see_other)
    follow_redirect!(headers: headers)
    expect(response.body).to include("Screenshot rejected", "The published image remains in place")
    expect(response.body).not_to include("picture_#{cover.id}")
    expect(response.body).to include("picture_#{original.id}")

    post rejection, headers: headers
    expect(response).to have_http_status(:see_other)
    post approve_admin_screenshot_review_path(cover), headers: headers
    expect(response).to have_http_status(:not_found)
    expect(cover.reload.review_status).to eq("rejected")
    expect(original.reload.review_status).to eq("pending")
    expect(game.reload.cover_picture).to eq(cover)
    expect(StorageConfigurationService.media_service.exist?(cover.storage_key)).to be(true)

    get admin_screenshot_reviews_path(status: "rejected"), headers: headers
    expect(response.body).to include("picture_#{cover.id}")
    expect(response.body).not_to include("picture_#{original.id}", "Approve screenshot", "Reject screenshot")
    get admin_screenshot_reviews_path(status: "approved"), headers: headers
    expect(response.body).not_to include("picture_#{cover.id}")
  end
end
