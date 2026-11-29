if Rails.env.local?
  [
    [ "super-mario-bros", "Super Mario Bros.", "Nintendo", "Platformer", 2, 1985,
      "Cross the Mushroom Kingdom, running and jumping through eight worlds.", "A model for side-scrolling platform games.",
      "Its stages teach movement and momentum through the placement of obstacles, enemies and rewards." ],
    [ "the-legend-of-zelda", "The Legend of Zelda", "Nintendo", "Action adventure", 1, 1987,
      "Explore Hyrule, find dungeons and recover the eight fragments of the Triforce." ],
    [ "metroid", "Metroid", "Nintendo", "Action adventure", 1, 1987 ],
    [ "contra", "Contra", "Konami", "Run and gun", 2, 1988 ],
    [ "mega-man-2", "Mega Man 2", "Capcom", "Platformer", 1, 1989 ]
  ].each do |slug, title, developer, genre, players, year, about, impact, significance|
    game = Game.find_or_create_by!(public_id: "sample-#{slug}") do |record|
      record.assign_attributes(title: title, developer: developer, genre: genre, players: players,
        about: about, impact: impact, significance: significance)
    end
    release = game.releases.find_or_create_by!(system: "nes", dat_name: "Sample: #{title} (USA)") do |record|
      record.assign_attributes(region: "USA", year: year, publisher: developer)
    end
    release.files.find_or_create_by!(sha1: Digest::SHA1.hexdigest("arcadary-local-sample:#{slug}")) do |record|
      record.assign_attributes(status: "unverified", source: "admin", note: "Invented sample checksum.")
    end
  end
end
