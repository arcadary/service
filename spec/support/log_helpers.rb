module LogHelpers
  def captured_log
    output = StringIO.new
    capture = ActiveSupport::Logger.new(output)
    Rails.logger.broadcast_to(capture)
    yield
    output.string
  ensure
    Rails.logger.stop_broadcasting_to(capture)
  end
end
