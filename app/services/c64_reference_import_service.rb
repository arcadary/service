require "digest"
require "json"

class C64ReferenceImportService
  class InvalidReference < StandardError; end

  SYSTEM = "c64"
  DAT_DIGEST = "eefb66d899ef83431d655a8ee45981bfd19ed7393f603d24489f5773db136204"
  MAP_DIGEST = "f06a14e39117d6b43cd20b0cac8758b9e0c93fe42a7c15f9ef63d1ccfdafb747"
  CHECKSUMS = 3512
  ENTRY = /^game \(\n(.*?)^\)/m
  NAME = /^\tname "(.+)"$/
  MEDIA = /^\trom \( name "(.+)" size ([1-9][0-9]*) crc [\da-f]+ md5 [\da-f]+ sha1 ([\da-f]{40}) \)$/i
  Entry = Data.define(:name, :file_name, :region, :size, :sha1)

  def self.call(dat_path:, map_path:, apply: false)
    entries = parse(checked_read(path: dat_path, digest: DAT_DIGEST))
    mapping = JSON.parse(checked_read(path: map_path, digest: MAP_DIGEST)).fetch("matched")
    new(entries: entries, mapping: mapping).run(apply: apply)
  end

  def self.checked_read(path:, digest:)
    content = File.binread(path)
    raise InvalidReference, "Checksum differs from the pinned reference: #{File.basename(path)}" unless Digest::SHA256.hexdigest(content) == digest

    content.force_encoding(Encoding::UTF_8)
  end
  private_class_method :checked_read

  def self.parse(content)
    entries = content.scan(ENTRY).map do |(source)|
      name = source[NAME, 1]
      media = source.scan(MEDIA)
      raise InvalidReference, "Invalid Commodore 64 DAT entry" unless name.present? && media.one?

      file_name, size, sha1 = media.first
      Entry.new(name: name, file_name: file_name, region: source[/^\tregion "(.+)"$/, 1], size: Integer(size), sha1: sha1.downcase)
    end
    raise InvalidReference, "Expected #{CHECKSUMS} distinct checksums" unless entries.map(&:sha1).uniq.size == CHECKSUMS && entries.size == CHECKSUMS

    entries
  end
  private_class_method :parse

  def initialize(entries:, mapping:)
    @entries = entries
    @titles = mapping.select { |row| row.fetch("systems").include?(SYSTEM) }.group_by { |row| game_title(row.fetch("title")).downcase }
    @file_names = entries.map(&:file_name).tally
    @names = entries.map(&:name).tally
  end

  def run(apply:)
    result = { existing: 0, missing: 0, created: 0, conflicts: [] }
    @entries.each_slice(100) do |batch|
      if apply
        Release.transaction { process(batch: batch, result: result, apply: true) }
      else
        process(batch: batch, result: result, apply: false)
      end
    end
    result
  end

  private
    def process(batch:, result:, apply:)
      files = CatalogFile.where(sha1: batch.map(&:sha1)).includes(:release).index_by(&:sha1)
      names = Release.where(system: SYSTEM, dat_name: batch.flat_map { |entry| [ entry.name, release_name(entry) ] }).pluck(:dat_name).to_set
      batch.each do |entry|
        file = files[entry.sha1]
        dat_name = release_name(entry)
        if file&.release&.system == SYSTEM
          result[:existing] += 1
        elsif file || names.include?(dat_name) || names.include?(entry.name)
          result[:conflicts] << { sha1: entry.sha1, dat_name: dat_name, reason: file ? "different_system" : "release_name_in_use" }
        elsif apply
          create(entry: entry, dat_name: dat_name)
          result[:created] += 1
        else
          result[:missing] += 1
        end
      end
    end

    def release_name(entry)
      return "#{entry.file_name} [#{entry.sha1}]" if @file_names.fetch(entry.file_name) > 1

      @names.fetch(entry.name) == 1 && File.basename(entry.file_name, ".*") == entry.name ? entry.name : entry.file_name
    end

    def create(entry:, dat_name:)
      title = game_title(entry.name)
      mapped = @titles[title.downcase]
      slug = title.parameterize.presence || Digest::SHA256.hexdigest(title)
      id = mapped&.one? ? mapped.first.fetch("game") : "c64-#{slug}"
      game = Game.find_or_create_by!(public_id: id) { |row| row.title = mapped&.one? ? mapped.first.fetch("title") : title }
      release = game.releases.create!(system: SYSTEM, dat_name: dat_name, region: entry.region)
      release.files.create!(sha1: entry.sha1, size: entry.size, status: "verified", source: "dat")
    end

    def game_title(name)
      title = name.sub(/ \(.*\)\z/, "")
      title.sub(/, (The|A|An)\z/) { "#{$1} #{title.delete_suffix($&)}" }
    end
end
