namespace :catalog do
  desc "Check coverage of the pinned C64 DAT, or add its missing checksums with APPLY=1"
  task :c64_reference, %i[dat_path map_path] => :environment do |_, args|
    result = C64ReferenceImportService.call(dat_path: args.fetch(:dat_path), map_path: args.fetch(:map_path), apply: ENV["APPLY"] == "1")
    puts JSON.pretty_generate(result)
    abort "Resolve the reported catalog conflicts and rerun." if result.fetch(:conflicts).any?
  end
end
