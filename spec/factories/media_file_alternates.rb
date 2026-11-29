FactoryBot.define do
  factory :media_file_alternate do
    media_file
    sequence(:sha1) { |n| Kernel.format("%040x", n + 2_000_000) }
    size { 34399 }
    format { "t64" }
    reason { "Same program as the main file; adds a picture entry." }
    added_by { "Admin" }
  end
end
