class VideoConnectionDecorator
  VERSION = 1

  def self.version
    [ VERSION ]
  end

  def self.decorate(connection)
    new(connection)
  end

  def initialize(connection)
    @connection = connection
  end

  def as_json(*)
    { "video_id" => @connection.target_video.public_id }.merge(@connection.label ? { "label" => @connection.label } : {})
  end
end
