class ScreenshotReviewService
  def self.reject(picture_id:)
    pictures = Picture.where(id: picture_id)
    pictures.where(review_status: "pending").update_all(review_status: "rejected")
    pictures.find_by(review_status: "rejected") || raise(Picture::NotFound)
  end

  def self.list(status:, page:)
    pictures = Picture.where(review_status: status).includes(:game).order(id: :desc)
    PageService.paginate(relation: pictures, page: page)
  end

  def self.approve(picture_id:)
    pictures = Picture.where(id: picture_id)
    pictures.where(review_status: "pending").update_all(review_status: "approved")
    pictures.find_by(review_status: "approved") || raise(Picture::NotFound)
  end
end
