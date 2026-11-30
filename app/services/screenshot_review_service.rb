class ScreenshotReviewService
  def self.reject(picture_id:)
    transition(picture_id: picture_id, status: "rejected")
  end

  def self.list(status:, page:)
    pictures = Picture.where(review_status: status).includes(:game).order(id: :desc)
    PageService.paginate(relation: pictures, page: page)
  end

  def self.approve(picture_id:)
    transition(picture_id: picture_id, status: "approved")
  end

  def self.transition(picture_id:, status:)
    Picture.transaction do
      pictures = Picture.where(id: picture_id)
      updated = pictures.where(review_status: "pending").update_all(review_status: status)
      picture = pictures.find_by(review_status: status) || raise(Picture::NotFound)
      GameCachePurgeService.mark(game_id: picture.game.public_id) if updated == 1
      picture
    end
  end
  private_class_method :transition
end
