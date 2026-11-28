class UploadFileDecorator
  def self.decorate(file)
    new(file)
  end

  def initialize(file)
    @file = file
  end

  def as_json(*)
    { "name" => @file.name, "size" => @file.byte_size, "received" => @file.received_bytes, "complete" => @file.complete?, "sha256" => @file.sha256 }
  end
end
