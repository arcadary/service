class GameDecorator
  DOC_VERSION = 1

  def self.decorate(game)
    cover = game.cover_picture || game.pictures.find { |picture| picture.kind == "title" }
    game.slice(:title, :developer, :genre, :players, :about, :impact, :significance).merge(
      "id" => game.public_id, "year" => game.releases.filter_map(&:year).min,
      "cover_picture" => cover && PictureDecorator.decorate(cover),
      "releases" => game.releases.map { |release| ReleaseDecorator.decorate(release) },
      "pictures" => game.pictures.map { |picture| PictureDecorator.decorate(picture) },
      "videos" => game.videos.map { |video| VideoDecorator.decorate(video) }
    )
  end
end
