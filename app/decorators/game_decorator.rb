class GameDecorator
  DOC_VERSION = 12

  def self.decorate(game)
    cover = game.cover
    game.slice(:title, :titles, :preferred_system, :developer, :genre, :players, :about, :impact, :significance, :controls).merge(
      "id" => game.public_id, "year" => game.year,
      "cover_picture" => cover && PictureDecorator.decorate(cover),
      "releases" => game.releases.map { |release| ReleaseDecorator.decorate(release) },
      "pictures" => game.pictures.map { |picture| PictureDecorator.decorate(picture) },
      "videos" => game.videos.map { |video| VideoDecorator.decorate(video) }
    )
  end
end
