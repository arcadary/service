class LightProfileRevisionDecorator
  VERSION = 1

  def self.version
    [ VERSION ]
  end

  def self.decorate(revision)
    new(revision)
  end

  def initialize(revision)
    @revision = revision
  end

  def as_json(*)
    @revision.document
  end

  def history_json
    {
      "revision" => @revision.number, "observed" => @revision.observed, "reviewer" => @revision.reviewer, "created_at" => @revision.created_at.utc.iso8601(6),
      "withdrawal" => @revision.withdrawn_at && { "withdrawn_at" => @revision.withdrawn_at.utc.iso8601(6), "reason" => @revision.withdrawal_reason }
    }
  end
end
