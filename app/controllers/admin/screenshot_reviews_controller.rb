module Admin
  class ScreenshotReviewsController < BaseController
    rescue_from Picture::NotFound, with: -> { head :not_found }

    def index
      @status = params[:status].to_s.presence_in(Picture::REVIEW_STATUSES) || "pending"
      @page = ScreenshotReviewService.list(status: @status, page: params[:page].to_s.to_i)
    end

    def approve
      ScreenshotReviewService.approve(picture_id: params[:id])
      redirect_to admin_screenshot_reviews_path(page: params[:page].presence), status: :see_other, notice: "Screenshot approved"
    end

    def reject
      ScreenshotReviewService.reject(picture_id: params[:id])
      redirect_to admin_screenshot_reviews_path(page: params[:page].presence), status: :see_other, notice: "Screenshot rejected. The published image remains in place."
    end
  end
end
