class ReleaseMediumDecorator
  VERSION = 2

  def self.version
    [ VERSION ]
  end

  def self.decorate(medium)
    new(medium)
  end

  def initialize(medium)
    @medium = medium
  end

  def as_json(*)
    alternates = @medium.media_file.alternates.map(&:sha1)
    @medium.slice(:key, :position, :label, :role).merge(@medium.media_file.slice(:sha1, :size, :format))
      .merge(alternates.any? ? { "alternate_sha1s" => alternates } : {})
  end
end
