class ScreenshotReviewService
  def self.list(status:, page:)
    pictures = Picture.where(review_status: status).includes(:game).order(id: :desc)
    PageService.paginate(relation: pictures, page: page)
  end

  def self.approve(picture_id:)
    picture = Picture.find_by(id: picture_id, review_status: Picture::REVIEW_STATUSES)
    raise Picture::NotFound unless picture

    Picture.transaction do
      updated = Picture.where(id: picture.id, review_status: "pending").update_all(review_status: "approved")
      GameCachePurgeService.mark(game_id: picture.game.public_id) if updated == 1
    end
  end
end
