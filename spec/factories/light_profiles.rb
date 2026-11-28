FactoryBot.define do
  factory :light_profile do
    sequence(:public_id) { |n| "profile-#{n}" }
    system { "snes" }
  end
end
