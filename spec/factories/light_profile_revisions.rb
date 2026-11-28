FactoryBot.define do
  factory :light_profile_revision do
    light_profile
    number { 1 }
    media_files { [ association(:media_file) ] }
    document do
      {
        "schema" => 1, "id" => light_profile.public_id, "revision" => number, "title" => "A game", "system" => light_profile.system,
        "files" => media_files.map(&:sha1), "tested" => { "core" => "bsnes", "core_version" => "115" },
        "values" => { "health" => { "source" => "system_ram", "offset" => "0xF36D" } },
        "layers" => [ { "show" => "bar", "value" => "health", "max" => 160 } ]
      }
    end
    observed { "The bar follows the hearts." }
    reviewer { "Synthetic Reviewer" }
  end
end
