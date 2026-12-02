module ConditionalGet
  extend ActiveSupport::Concern

  private
    def answer_not_modified(record:, version:, shared_max_age:)
      expires_in 0, public: true, "s-maxage": shared_max_age.to_i
      fresh_when(strong_etag: [ version, record.id, record.updated_at.utc.iso8601(6) ], last_modified: record.updated_at, public: true, template: false)
    end
end
