FactoryBot.define do
  factory :game do
    sequence(:public_id) { |n| "game-#{n}" }
    title { "A Game" }
  end

  factory :release do
    game
    system { "nes" }
    sequence(:dat_name) { |n| "A Game #{n} (USA)" }
    region { "USA" }
  end

  factory :catalog_file do
    release
    sequence(:sha1) { |n| Digest::SHA1.hexdigest("synthetic-#{n}") }
    status { "verified" }
    source { "dat" }
  end
end
